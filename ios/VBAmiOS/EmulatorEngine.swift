import Foundation
import SwiftUI
import Combine

/// One snapshot shown in the load sheet. Auto is the single rolling slot;
/// manual slots are timestamped so several can coexist.
struct SaveSlot: Identifiable, Hashable {
    enum Kind: String {
        case auto
        case manual
    }

    let id: String          // file name, stable across app launches
    let kind: Kind
    let title: String
    let detail: String
    let date: Date
    let url: URL
}

/// Owns the emulation thread and the ROM lifecycle.
final class EmulatorEngine: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    private(set) var isRunning = false
    var status = L("请选择 ROM 文件") {
        didSet { notify() }
    }
    var romName = "" {
        didSet { notify() }
    }
    /// Short-lived banner text shown over the game screen ("已存档" etc).
    var toast: String? {
        didSet { notify() }
    }
    /// Host-level pause. The emulated CPU stops, so the game's own clock stops
    /// too — this is a real pause, not just a frozen picture.
    private(set) var isPaused = false {
        didSet { notify() }
    }
    private(set) var isMuted = false {
        didSet { notify() }
    }
    /// 1.0 = real time.
    private(set) var speed: Double = 1.0 {
        didSet { notify() }
    }

    let frameStore = FrameStore()

    /// Owned by the engine (not by ContentView): SwiftUI recreates view structs
    /// on every update, so a view-owned sheet model could be replaced right
    /// after a button set isPresented = true — the load sheet then never
    /// appeared. Engine identity is stable for the app's lifetime.
    let saveSheet = SaveSheetModel()

    private var thread: Thread?
    private let threadGroup = DispatchGroup()
    private let runningLock = NSLock()
    private var shouldStop = false
    private var documentsURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    }
    private var romURL: URL?
    private var batteryURL: URL?
    private var didAttemptResume = false

    /// The one rolling save. Its name never changes; the load sheet shows it
    /// as "自动存档" and manual saves are kept separately with timestamps.
    private let autoStateSuffix = "autostate"
    private let stateLock = NSLock()
    private var lastAutoSave = Date()
    /// Invalidates completion callbacks from an older emulation thread so a
    /// quick stop→load sequence cannot mark the new session as stopped.
    private var sessionGeneration: UInt64 = 0

    /// A session is "active" from the moment a ROM is loaded until the user
    /// explicitly stops it. iOS can suspend or kill us at any time while the
    /// screen is off; the flag lets the next launch resume the same ROM instead
    /// of dropping the player back at the ROM picker.
    private let sessionDefaults = UserDefaults.standard
    private let activeSessionKey = "vbam.activeSession"
    private let lastROMKey = "vbam.lastROM"
    private var sessionActive: Bool {
        get { sessionDefaults.bool(forKey: activeSessionKey) }
        set { sessionDefaults.set(newValue, forKey: activeSessionKey) }
    }

    init() {
        // Sheet presentation is driven by ContentView's .sheet modifier, which
        // observes the engine. Forward model changes so tapping 取档 presents
        // the sheet immediately instead of waiting for an unrelated redraw.
        saveSheet.onChanged = { [weak self] in self?.notify() }

        // The archive builder asks us to flush the in-game .sav before it
        // copies files, so the exported save is up to date.
        NotificationCenter.default.addObserver(
            forName: .vbamFlushBattery, object: nil, queue: nil
        ) { [weak self] _ in
            self?.flushBattery()
        }
    }

    private func makeBatteryURL(for name: String) -> URL? {
        guard let documentsURL else { return nil }
        let base = (name as NSString).deletingPathExtension
        return documentsURL.appendingPathComponent("\(base).sav")
    }

    private func notify() {
        DispatchQueue.main.async { self.objectWillChange.send() }
    }

    private var toastGeneration = 0

    /// Shows a transient banner; used for save/load feedback that would
    /// otherwise be invisible.
    func showToast(_ text: String) {
        let show = { [weak self] in
            guard let self else { return }
            self.toast = text
            self.toastGeneration += 1
            let generation = self.toastGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                guard let self, self.toastGeneration == generation else { return }
                self.toast = nil
            }
        }
        if Thread.isMainThread { show() } else { DispatchQueue.main.async(execute: show) }
    }

    func load(data: Data, name: String) -> Bool {
        stop()

        // Point the core at this ROM's .sav before it boots, so a previously
        // saved in-game file is already in place when the game reads it.
        batteryURL = makeBatteryURL(for: name)
        vbam_set_battery_path(batteryURL?.path)

        let loaded = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            return vbam_load_rom(
                base.assumingMemoryBound(to: UInt8.self),
                Int32(data.count),
                (name as NSString).utf8String
            )
        }

        guard loaded else {
            DispatchQueue.main.async { self.status = String(format: L("无法识别或加载 ROM：%@"), name) }
            return false
        }

        sessionDefaults.set(name, forKey: lastROMKey)
        sessionActive = true
        sessionGeneration &+= 1
        let generation = sessionGeneration
        // Set synchronously so a resume attempt in the same run loop cannot
        // start a second emulation thread before this one is visible.
        self.isRunning = true
        lastAutoSave = Date()

        if let documentsURL {
            let url = documentsURL.appendingPathComponent(name)
            try? data.write(to: url)
            romURL = url
        }

        shouldStop = false
        let thread = Thread { [weak self] in
            guard let strongSelf = self else { return }
            defer { strongSelf.threadGroup.leave() }
            strongSelf.emulationLoop(generation: generation)
        }
        thread.name = "VBA-M emulation"
        thread.stackSize = 1 << 20
        self.thread = thread
        threadGroup.enter()
        thread.start()

        let restoredSave = vbam_battery_loaded()
        DispatchQueue.main.async {
            self.isPaused = false
            self.speed = 1.0
            self.romName = name
            self.status = String(format: L("运行中：%@"), name)
            vbam_set_paused(false)
            vbam_set_speed(1.0)
            vbam_set_muted(self.isMuted)
            self.objectWillChange.send()
            if restoredSave { self.showToast(L("已读取游戏内存档")) }
        }
#if DEBUG
        startAudioProbe()
#endif
        return true
    }

#if DEBUG
    private var audioProbe: Timer?

    /// Diagnostic only: samples the audio counters so a silent pipeline can be
    /// told apart from a silent game. Writes to Documents/audio_stats.txt and
    /// the unified log.
    private func startAudioProbe() {
        audioProbe?.invalidate()
        audioProbe = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            var written: Int64 = 0
            var played: Int64 = 0
            var peak: Int32 = 0
            vbam_audio_stats(&written, &played, &peak)
            let line = "active=\(vbam_audio_active()) written=\(written) played=\(played) " +
                "peak=\(peak) gen_peak=\(vbam_audio_gen_peak()) muted=\(vbam_is_muted()) " +
                "paused=\(vbam_is_paused()) speed=\(vbam_get_speed()) " +
                "sav_loaded=\(vbam_battery_loaded()) sav_writes=\(vbam_battery_write_count()) " +
                "frame_timeouts=\(vbam_frame_timeouts()) underruns=\(vbam_audio_underruns())"
            NSLog("[vbam] audio %@", line)
            if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                try? line.write(to: dir.appendingPathComponent("audio_stats.txt"),
                                atomically: true, encoding: .utf8)
            }
        }
    }
#endif

    private func emulationLoop(generation: UInt64) {
        while true {
            runningLock.lock()
            let stop = shouldStop
            runningLock.unlock()
            if stop { break }

            if vbam_is_paused() {
                // The core is frozen, so there is no new frame to fetch. Keep
                // the last one on screen and idle this thread.
                Thread.sleep(forTimeInterval: 0.02)
                continue
            }

            guard vbam_run_frame() else { break }

            if let pixels = vbam_framebuffer() {
                frameStore.update(
                    from: pixels,
                    width: Int(vbam_frame_width()),
                    height: Int(vbam_frame_height()),
                    stride: Int(vbam_frame_stride())
                )
            }

            // Rolling auto save. Called on the emulation thread between
            // frames and throttled to once every few seconds, so it never
            // races a frame and never writes a snapshot on every CSS update.
            if Date().timeIntervalSince(lastAutoSave) >= 3.0 {
                lastAutoSave = Date()
                saveAutoState()
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.sessionGeneration == generation else { return }
            self.isRunning = false
            self.isPaused = false
            if self.status.hasPrefix(L("运行中")) { self.status = L("模拟已停止") }
            self.objectWillChange.send()
        }
    }

    func stop() {
#if DEBUG
        audioProbe?.invalidate()
        audioProbe = nil
#endif
        sessionGeneration &+= 1
        runningLock.lock()
        shouldStop = true
        runningLock.unlock()
        isRunning = false

        // Ask the emulation thread to unwind before freeing core state.
        vbam_request_stop()
        if thread != nil {
            _ = threadGroup.wait(timeout: .now() + 2.0)
        }
        thread = nil
        // Commit any pending in-game save before the core frees its state.
        _ = vbam_battery_save()
        vbam_shutdown()
        sessionActive = false
        isPaused = false
        // No async state write here: load() may start a new session before a
        // queued main-thread block runs, which used to leave the UI stuck on
        // "选择 ROM" even though the new ROM was already running.
        objectWillChange.send()
    }

    func setKey(_ mask: UInt32, pressed: Bool) {
        vbam_set_key(mask, pressed)
    }

    // MARK: - Emulator-level controls

    func togglePause() {
        guard isRunning else { return }
        let willPause = !isPaused
        setPaused(willPause)
        showToast(willPause ? L("已暂停") : L("继续游戏"))
    }

    /// Force-pause when the app leaves the foreground. Unlike togglePause
    /// this is idempotent and silent — the user cannot see a toast in the
    /// background, and repeated lifecycle events must not resume the game.
    func pause() {
        setPaused(true)
    }

    /// Resume from a pause. Used by tapping the paused screen and by the
    /// toolbar button.
    func resume() {
        setPaused(false)
    }

    private func setPaused(_ paused: Bool) {
        guard isRunning, isPaused != paused else { return }
        isPaused = paused
        vbam_set_paused(paused)
    }

    func toggleMute() {
        isMuted.toggle()
        vbam_set_muted(isMuted)
        showToast(isMuted ? L("已静音") : L("声音已开启"))
    }

    func setSpeed(_ value: Double) {
        guard isRunning, value != speed else { return }
        speed = value
        vbam_set_speed(Float(value))
        showToast(value == 1 ? L("正常速度") : String(format: L("%@× 倍速"), speedLabel(value)))
    }

    private func speedLabel(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    // MARK: - Snapshot storage

    /// Manual, timestamped snapshot. It never overwrites an earlier one.
    func saveState() {
        guard let base = stateBaseName else {
            showToast(L("存档失败：没有正在运行的游戏"))
            return
        }
        let now = Date()
        let stamp = manualStampFormatter.string(from: now)
        var name = "\(base).save-\(stamp).state"
        var attempt = 1
        while stateURL(named: name).map({ FileManager.default.fileExists(atPath: $0.path) }) == true {
            name = "\(base).save-\(stamp)-\(attempt).state"
            attempt += 1
        }
        guard let path = stateURL(named: name)?.path else {
            showToast(L("存档失败：无法写入存档目录"))
            return
        }
        let ok = writeState(path: path)
        showToast(ok ? String(format: L("已存档 · %@"), timeLabel(now)) : L("存档失败"))
        if ok { _ = vbam_battery_save() }
        notify()
    }

    /// All snapshots belonging to the current ROM, newest first. Auto is
    /// pinned to the top because it is the default rolling save.
    func availableStates() -> [SaveSlot] {
        guard let base = stateBaseName, let documentsURL else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: documentsURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles])) ?? []

        let autoName = "\(base).\(autoStateSuffix)"
        let manualPrefix = "\(base).save-"
        var slots: [SaveSlot] = []

        for url in files {
            let name = url.lastPathComponent
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? Date()

            if name == autoName {
                slots.append(SaveSlot(id: name, kind: .auto,
                                      title: L("自动存档"),
                                      detail: String(format: L("实时更新 · %@"), timeLabel(modified)),
                                      date: modified, url: url))
            } else if name.hasPrefix(manualPrefix) && name.hasSuffix(".state") {
                let raw = String(name.dropFirst(manualPrefix.count).dropLast(".state".count))
                let date = manualStampFormatter.date(from: String(raw.prefix(15))) ?? modified
                slots.append(SaveSlot(id: name, kind: .manual,
                                      title: dateLabel(date),
                                      detail: L("手动存档"),
                                      date: date, url: url))
            }
        }

        return slots.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .auto }
            return lhs.date > rhs.date
        }
    }

    func loadState(from slot: SaveSlot) {
        guard isRunning else {
            showToast(L("没有正在运行的游戏"))
            return
        }
        let ok = readState(path: slot.url.path)
        if ok {
            // emuReadState restores g_pix from the snapshot, but a paused
            // emulation loop never runs another frame to copy it into the
            // view. Without this, loading while paused looks like the tap did
            // nothing — the picture stays on the old frame. Refresh it now.
            refreshFrameFromCore()
        }
        showToast(ok
            ? String(format: L("已读取%@"), slot.kind == .auto ? L("自动存档") : L("手动存档"))
            : L("读档失败"))
    }

    /// Copies the core's current framebuffer into the view immediately, even
    /// when the emulation thread is paused (or between frames). Used after a
    /// savestate load, which rewrites g_pix without advancing a frame.
    private func refreshFrameFromCore() {
        guard let pixels = vbam_framebuffer() else { return }
        frameStore.update(
            from: pixels,
            width: Int(vbam_frame_width()),
            height: Int(vbam_frame_height()),
            stride: Int(vbam_frame_stride())
        )
    }

    /// Manual snapshots are disposable; the single rolling auto save is not.
    func deleteState(_ slot: SaveSlot) {
        guard slot.kind == .manual else { return }
        try? FileManager.default.removeItem(at: slot.url)
        showToast(L("已删除存档"))
        notify()
    }

    /// Writes the in-game save out now. Called when the app goes to the
    /// background, where a later write may never happen.
    func flushBattery() {
        guard isRunning else { return }
        _ = vbam_battery_save()
    }

    /// The single rolling snapshot. Called periodically from the emulation
    /// thread and once more when leaving for the background.
    func saveAutoState() {
        guard isRunning, let path = statePath(autoStateSuffix) else { return }
        _ = writeState(path: path)
    }

    /// Reopens the ROM that was running before iOS killed the process. Only
    /// called on a cold launch or after an unexpected stop, never after the
    /// user pressed Stop.
    func resumeLastROM() -> Bool {
        guard !didAttemptResume, !isRunning, sessionActive,
              let name = sessionDefaults.string(forKey: lastROMKey),
              let documentsURL,
              let data = try? Data(contentsOf: documentsURL.appendingPathComponent(name)) else {
            return false
        }
        didAttemptResume = true
        let ok = load(data: data, name: name)
        if ok, let path = statePath(autoStateSuffix) {
            _ = readState(path: path)
        }
        return ok
    }

    /// Whether the previous ROM session should be brought back.
    var hasResumableSession: Bool { sessionActive && !isRunning }

    // MARK: snapshot helpers

    private var stateBaseName: String? {
        romURL?.deletingPathExtension().lastPathComponent
    }

    private lazy var manualStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private func timeLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private func dateLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = L("MM月dd日 HH:mm:ss")
        return formatter.string(from: date)
    }

    private func stateURL(named name: String) -> URL? {
        documentsURL?.appendingPathComponent(name)
    }

    private func statePath(_ suffix: String) -> String? {
        guard let base = stateBaseName else { return nil }
        return stateURL(named: "\(base).\(suffix)")?.path
    }

    /// All core snapshot calls are serialised: the emulation thread writes
    /// the rolling save while UI actions may save/load at the same time.
    private func writeState(path: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (path as NSString).utf8String.map { vbam_save_state($0) } ?? false
    }

    private func readState(path: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (path as NSString).utf8String.map { vbam_load_state($0) } ?? false
    }

    deinit {
        vbam_shutdown()
    }
}
