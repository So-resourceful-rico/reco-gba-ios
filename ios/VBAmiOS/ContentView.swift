import SwiftUI
import UniformTypeIdentifiers

/// Sheet state kept in a plain ObservableObject: this build environment blocks
/// the SwiftUI @State macro plugin, but property wrappers work fine.
final class SaveSheetModel: ObservableObject {
    /// The engine forwards this to its own objectWillChange so ContentView —
    /// which owns the .sheet/.fileExporter modifiers — re-renders the moment a
    /// button flips isPresented. Without it, the flag changed silently and
    /// the sheet only appeared on the next unrelated engine update.
    var onChanged: (() -> Void)?
    private func changed() {
        objectWillChange.send()
        onChanged?()
    }
    var isPresented = false { didSet { changed() } }
    var slots: [SaveSlot] = [] { didSet { changed() } }
    var pendingDelete: SaveSlot? { didSet { changed() } }
    var isExporting = false { didSet { changed() } }
    var isImporting = false { didSet { changed() } }
    var exportData: Data? { didSet { changed() } }
    /// Shown while a backup is packed or restored so the button never looks
    /// dead during the (potentially multi-megabyte) filesystem work.
    var isBusy = false { didSet { changed() } }
    var busyLabel = "" { didSet { changed() } }
    var isLegalPresented = false { didSet { changed() } }
    var isLicensePresented = false { didSet { changed() } }
    var isMigrationPresented = false { didSet { changed() } }
    var isMigrationImporting = false { didSet { changed() } }
    var isFirstLaunch = false { didSet { changed() } }
}

/// Custom file type for Reco GBA save backups. Declared in Info.plist so the
/// Files picker greys out anything that is not one of these archives.
/// Both the new .rcbg and legacy .vbamsave extensions map to this type.
extension UTType {
    static let recoboxGBAArchive = UTType(exportedAs: "com.recobox.gba.archive")
}

/// A single file the exporter writes: ZIP bytes under a private extension so
/// backups are unmistakable in the Files app (and differ from bsnes backups).
struct SaveArchiveFile: FileDocument {
    static var readableContentTypes: [UTType] { [.recoboxGBAArchive] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ContentView: View {
    @ObservedObject var engine: EmulatorEngine
    @ObservedObject var orientation: OrientationController
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let isFullscreen = orientation.mode == .fullscreen
                let isLandscape = isFullscreen || geo.size.width > geo.size.height
                Group {
                    if isFullscreen {
                        fullscreenLayout(size: geo.size)
                    } else if isLandscape {
                        landscapeLayout(size: geo.size)
                    } else {
                        portraitLayout(size: geo.size)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        HStack(spacing: 12) {
                            rotateButton
                            legalBarButton
                        }
                    }
                }
                .statusBarHidden(isLandscape)
                .persistentSystemOverlays(isLandscape ? .hidden : .automatic)
            }
            .navigationTitle("Reco GBA")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                orientation.syncOnLaunch()
                // Pull any newer mirror down BEFORE loading a ROM so the game
                // boots from the restored save. No-op when iCloud is off.
                _ = SaveTransfer.shared.restoreFromiCloudIfNewer()
                handleLaunchROM()
                _ = engine.resumeLastROM()
                if !offerMigrationIfNeeded() {
                    presentLegalOnFirstLaunch()
                }
            }
            .onChange(of: scenePhase) { phase in
                switch phase {
                case .background:
                    // Last chance before iOS may freeze or kill the process.
                    engine.flushBattery()
                    engine.saveAutoState()
                    // Mirror to iCloud outside the main thread — zipping a
                    // 16 MB ROM must not block the lifecycle transition.
                    DispatchQueue.global(qos: .utility).async {
                        SaveTransfer.shared.mirrorToiCloud()
                    }
                    // Freeze the game as it leaves the foreground. We stay
                    // paused on return; the user taps the screen to resume.
                    engine.pause()
                case .inactive:
                    engine.flushBattery()
                    // Covers screen lock / control center, which can stop at
                    // inactive without ever delivering .background.
                    engine.pause()
                case .active:
                    // Covers the case where iOS killed us while the screen was
                    // off and relaunched straight into the foreground.
                    if engine.hasResumableSession {
                        _ = engine.resumeLastROM()
                    }
                @unknown default:
                    break
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { self.engine.saveSheet.isPresented },
            set: { self.engine.saveSheet.isPresented = $0 }
        )) {
            LoadStateSheet(engine: engine, model: engine.saveSheet)
        }
        .sheet(isPresented: Binding(
            get: { self.engine.saveSheet.isLegalPresented },
            set: { self.engine.saveSheet.isLegalPresented = $0 }
        )) {
            LegalView(model: engine.saveSheet)
        }
        .sheet(isPresented: Binding(
            get: { self.engine.saveSheet.isMigrationPresented },
            set: { self.engine.saveSheet.isMigrationPresented = $0 }
        ), onDismiss: presentLegalOnFirstLaunch) {
            MigrationView(model: engine.saveSheet, engine: engine)
        }
    }

    // MARK: - Portrait

    private func portraitLayout(size: CGSize) -> some View {
        // Keep the 3:2 GBA aspect and never let the deck push the screen off
        // the layout: every child below gets an explicit height budget.
        let maxScreenWidth = size.width
        let screenHeight = min(maxScreenWidth * 2.0 / 3.0, size.height * 0.46)
        let screenWidth = min(maxScreenWidth, screenHeight * 1.5)

        return VStack(spacing: 12) {
            screen(width: screenWidth, height: screenHeight)

            Spacer(minLength: 4)

            ControlsView(engine: engine, width: size.width)
                .padding(.horizontal, 16)

            Spacer(minLength: 4)

            bottomBar

            Text(engine.isRunning ? engine.romName : engine.status)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 2)
        }
        .padding(.bottom, 8)
    }

    /// Emulator chrome in portrait. Icons only, matching the landscape header.
    private var bottomBar: some View {
        HStack(spacing: 13) {
            IconActionButton(symbol: "square.and.arrow.down",
                             enabled: engine.isRunning) {
                engine.saveState()
            }
            .accessibilityLabel(L("存档"))

            IconActionButton(symbol: "square.and.arrow.up",
                             enabled: engine.isRunning) {
                engine.saveSheet.isPresented = true
            }
            .accessibilityLabel(L("读档"))

            IconActionButton(symbol: engine.isPaused ? "play.fill" : "pause.fill",
                             active: engine.isPaused, enabled: engine.isRunning) {
                engine.togglePause()
            }
            .accessibilityLabel(engine.isPaused ? L("继续") : L("暂停"))

            IconActionButton(symbol: engine.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             active: engine.isMuted, enabled: engine.isRunning) {
                engine.toggleMute()
            }
            .accessibilityLabel(engine.isMuted ? L("取消静音") : L("静音"))

            speedButton(size: 34, tone: .system)

            IconActionButton(symbol: engine.isRunning ? "stop.fill" : "folder") {
                if engine.isRunning { engine.stop() } else { pickROM() }
            }
            .accessibilityLabel(engine.isRunning ? L("停止") : L("选择 ROM"))
        }
    }

    /// Speed is a menu so the multiplier is pickable, but the control itself is
    /// the same icon circle as everything else; the current value rides along
    /// as a small badge.
    private func speedButton(size: CGFloat, tone: IconButtonTone) -> some View {
        Menu {
            Picker(L("速度"), selection: Binding(get: { engine.speed },
                                             set: { engine.setSpeed($0) })) {
                Text("0.5×").tag(0.5)
                Text(L("1× 正常")).tag(1.0)
                Text("2×").tag(2.0)
                Text("4×").tag(4.0)
            }
        } label: {
            IconChrome(symbol: "speedometer", size: size, tone: tone,
                       active: engine.speed != 1, enabled: engine.isRunning,
                       badge: engine.speed == 1 ? nil : speedBadge)
        }
        .disabled(!engine.isRunning)
        .accessibilityLabel(L("播放速度"))
    }

    private var speedBadge: String {
        engine.speed == engine.speed.rounded()
            ? String(Int(engine.speed))
            : String(format: "%.1f", engine.speed)
    }

    private var rotateButton: some View {
        Button {
            orientation.cycle()
            engine.showToast(orientation.mode.shortLabel)
        } label: {
            Image(systemName: "rotate.right")
        }
        .accessibilityLabel(String(format: L("切换屏幕方向，当前%@"), orientation.mode.shortLabel))
    }

    private var legalBarButton: some View {
        Button { engine.saveSheet.isLegalPresented = true } label: {
            Image(systemName: "info.circle")
        }
        .accessibilityLabel(L("关于与声明"))
    }

    private var legalIconButton: some View {
        IconActionButton(symbol: "info.circle", size: 24, tone: .dark) {
            engine.saveSheet.isLegalPresented = true
        }
        .accessibilityLabel(L("关于与声明"))
    }

    private func offerMigrationIfNeeded() -> Bool {
        let key = "recobox.migrationOffered.v1"
        guard !UserDefaults.standard.bool(forKey: key),
              SaveTransfer.shared.isEmpty else { return false }
        UserDefaults.standard.set(true, forKey: key)
        engine.saveSheet.isMigrationPresented = true
        return true
    }

    private func presentLegalOnFirstLaunch() {
        let key = "recobox.legal.acknowledged.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        engine.saveSheet.isFirstLaunch = true
        engine.saveSheet.isLegalPresented = true
    }

    // MARK: - Fullscreen

    /// Fullscreen gives the 3:2 image the entire available height and centres
    /// it; the letterbox on both sides holds the joystick and AB cluster.
    /// Toolbar and SELECT/START float over the image and collapse on a tap.
    private func fullscreenLayout(size: CGSize) -> some View {
        let aspect: CGFloat = 1.5
        let minSide: CGFloat = 96
        let screenHeight = min(size.height, (size.width - minSide * 2) / aspect)
        let screenWidth = screenHeight * aspect
        let side = max(minSide, (size.width - screenWidth) / 2)
        let shoulderHeight: CGFloat = 32
        let dpad = min(side * 0.78, size.height * 0.36)
        let key = min(side * 0.40, size.height * 0.15)
        let pillHeight: CGFloat = 26
        let pillWidth = min(62, screenWidth * 0.18)
        let chromeHidden = orientation.chromeHidden

        return ZStack {
            Color.black.ignoresSafeArea()

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    KeyButton(title: "L", mask: GBAKey.l, engine: engine,
                              width: side * 0.72, height: shoulderHeight,
                              cornerRadius: shoulderHeight / 2, fontSize: 14,
                              style: .shoulder)
                    Spacer(minLength: 4)
                    DPadView(engine: engine, size: dpad)
                        .frame(width: dpad, height: dpad)
                    Spacer(minLength: 10)
                }
                .padding(.top, 8)
                .frame(width: side)
                .frame(maxHeight: .infinity)
                .disabled(!engine.isRunning)
                .opacity(engine.isRunning ? 1 : 0.45)

                ZStack {
                    screen(width: screenWidth, height: screenHeight, toastTopPadding: 56)
                    if engine.isRunning && !engine.isPaused {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { orientation.toggleChrome() }
                    }
                }
                .frame(width: screenWidth, height: screenHeight)

                VStack(spacing: 0) {
                    KeyButton(title: "R", mask: GBAKey.r, engine: engine,
                              width: side * 0.72, height: shoulderHeight,
                              cornerRadius: shoulderHeight / 2, fontSize: 14,
                              style: .shoulder)
                    Spacer(minLength: 4)
                    ZStack {
                        KeyButton(title: "B", mask: GBAKey.b, engine: engine,
                                  width: key * 1.12, height: key * 1.12,
                                  cornerRadius: key * 0.56, fontSize: key * 0.42,
                                  style: .faceB)
                            .offset(x: -key * 0.55, y: key * 0.32)
                        KeyButton(title: "A", mask: GBAKey.a, engine: engine,
                                  width: key * 1.12, height: key * 1.12,
                                  cornerRadius: key * 0.56, fontSize: key * 0.42,
                                  style: .faceA)
                            .offset(x: key * 0.55, y: -key * 0.32)
                    }
                    .frame(width: key * 2.22, height: key * 1.76)
                    Spacer(minLength: 10)
                }
                .padding(.top, 8)
                .frame(width: side)
                .frame(maxHeight: .infinity)
                .disabled(!engine.isRunning)
                .opacity(engine.isRunning ? 1 : 0.45)
            }
            .frame(width: size.width, height: size.height)

            if !chromeHidden {
                FullscreenChevronButton(expanded: orientation.fullscreenToolbarExpanded) {
                    orientation.toggleFullscreenToolbar()
                }
                .position(x: size.width / 2, y: 20)

                if orientation.fullscreenToolbarExpanded {
                    fullscreenToolbar
                        .position(x: size.width / 2, y: 56)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                HStack(spacing: 12) {
                    KeyButton(title: "SELECT", mask: GBAKey.select, engine: engine,
                              width: pillWidth, height: pillHeight,
                              cornerRadius: pillHeight / 2, fontSize: 11,
                              style: .glass)
                    KeyButton(title: "START", mask: GBAKey.start, engine: engine,
                              width: pillWidth, height: pillHeight,
                              cornerRadius: pillHeight / 2, fontSize: 11,
                              style: .glass)
                }
                .position(x: size.width / 2, y: size.height - 24)
                .disabled(!engine.isRunning)
                .opacity(engine.isRunning ? 1 : 0.45)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: chromeHidden)
        .animation(.easeInOut(duration: 0.18), value: orientation.fullscreenToolbarExpanded)
    }

    // MARK: - Landscape

    /// Landscape is built around two thumbs: the screen owns the middle, the
    /// shoulders sit at the top of each side pad and the D-pad / AB cluster sit
    /// under them where the thumbs naturally rest. Everything else (save,
    /// load, stop, rotation) collapses into the thin header above the screen so
    /// no control competes with the game image.
    private func landscapeLayout(size: CGSize) -> some View {
        let sideWidth = max(132, min(size.width * 0.19, 196))
        let headerHeight: CGFloat = 30
        let pillHeight = max(26, min(32, size.height * 0.080))
        let centerWidth = max(120, size.width - sideWidth * 2 - 4)
        let screenHeight = min(size.height - headerHeight - pillHeight - 36, centerWidth / 1.5)
        let screenWidth = screenHeight * 1.5
        let pillWidth = min(112, centerWidth * 0.24)

        return ZStack {
            Color.black.ignoresSafeArea()

            // Pads own the outer columns and fill the full safe height; the
            // middle column takes the rest so nothing can overflow off screen.
            HStack(spacing: 0) {
                leftPad(sideWidth: sideWidth, height: size.height)

                VStack(spacing: 10) {
                    landscapeHeader
                        .frame(height: headerHeight)

                    screen(width: screenWidth, height: screenHeight)

                    HStack(spacing: 12) {
                        KeyButton(title: "SELECT", mask: GBAKey.select, engine: engine,
                                  width: pillWidth, height: pillHeight,
                                  cornerRadius: pillHeight / 2, fontSize: 11,
                                  style: .standard)
                        KeyButton(title: "START", mask: GBAKey.start, engine: engine,
                                  width: pillWidth, height: pillHeight,
                                  cornerRadius: pillHeight / 2, fontSize: 11,
                                  style: .standard)
                    }
                    .frame(height: pillHeight)
                    .disabled(!engine.isRunning)
                    .opacity(engine.isRunning ? 1 : 0.45)
                }
                .frame(maxWidth: .infinity)

                rightPad(sideWidth: sideWidth, height: size.height)
            }
            .padding(.horizontal, 2)
        }
    }

    private func leftPad(sideWidth: CGFloat, height: CGFloat) -> some View {
        let dpad = min(sideWidth * 0.92, height * 0.46)
        let shoulderHeight = max(28, min(34, height * 0.082))

        return VStack(spacing: 0) {
            KeyButton(title: "L", mask: GBAKey.l, engine: engine,
                      width: sideWidth * 0.72, height: shoulderHeight,
                      cornerRadius: shoulderHeight / 2, fontSize: 14,
                      style: .shoulder)
            Spacer(minLength: 4)
            DPadView(engine: engine, size: dpad)
                .frame(width: dpad, height: dpad)
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
        .frame(width: sideWidth)
        .frame(maxHeight: .infinity)
        .disabled(!engine.isRunning)
        .opacity(engine.isRunning ? 1 : 0.45)
    }

    private func rightPad(sideWidth: CGFloat, height: CGFloat) -> some View {
        let key = max(42, min(sideWidth * 0.34, height * 0.160))
        let shoulderHeight = max(28, min(34, height * 0.082))
        let clusterWidth = key * 2.22
        let clusterHeight = key * 1.76
        // The cluster used to sit flush on the bottom edge, which is below the
        // arc the right thumb naturally sweeps; lift it off the edge.
        let lift = max(10, min(44, height * 0.082))

        return VStack(spacing: 0) {
            KeyButton(title: "R", mask: GBAKey.r, engine: engine,
                      width: sideWidth * 0.72, height: shoulderHeight,
                      cornerRadius: shoulderHeight / 2, fontSize: 14,
                      style: .shoulder)
            Spacer(minLength: 4)
            ZStack {
                KeyButton(title: "B", mask: GBAKey.b, engine: engine,
                          width: key * 1.12, height: key * 1.12,
                          cornerRadius: key * 0.56, fontSize: key * 0.42,
                          style: .faceB)
                    .offset(x: -key * 0.55, y: key * 0.32)
                KeyButton(title: "A", mask: GBAKey.a, engine: engine,
                          width: key * 1.12, height: key * 1.12,
                          cornerRadius: key * 0.56, fontSize: key * 0.42,
                          style: .faceA)
                    .offset(x: key * 0.55, y: -key * 0.32)
            }
            .frame(width: clusterWidth, height: clusterHeight)
        }
        .padding(.top, 10)
        .padding(.bottom, 6 + lift)
        .frame(width: sideWidth)
        .frame(maxHeight: .infinity)
        .disabled(!engine.isRunning)
        .opacity(engine.isRunning ? 1 : 0.45)
    }

    private var landscapeHeader: some View {
        HStack(spacing: 6) {
            Text(engine.isRunning ? engine.romName : engine.status)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 6)

            headerActions
        }
    }

    /// Shallow (~130° included angle), low, round-capped chevron that stands in
    /// for the whole action row in fullscreen mode until tapped.
    private struct FullscreenChevronButton: View {
        let expanded: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                chevron
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .animation(.easeInOut(duration: 0.18), value: expanded)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                    .frame(width: 58, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? L("收起工具按钮") : L("展开存取档按钮"))
        }

        private var chevron: some View {
            Path { p in
                let left = CGPoint(x: 3, y: 3)
                let right = CGPoint(x: 35, y: 3)
                let vertex = CGPoint(x: 19, y: 10.5)
                let corner: CGFloat = 3.4
                let half: CGFloat = 16
                let drop: CGFloat = 7.5
                let len = hypot(half, drop)
                let ux = half / len
                let uy = drop / len
                let before = CGPoint(x: vertex.x - corner * ux, y: vertex.y - corner * uy)
                let after = CGPoint(x: vertex.x + corner * ux, y: vertex.y - corner * uy)
                p.move(to: left)
                p.addLine(to: before)
                p.addQuadCurve(to: after,
                               control: CGPoint(x: vertex.x, y: vertex.y + corner * 0.4))
                p.addLine(to: right)
            }
            .stroke(Color.white.opacity(0.94),
                    style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round))
            .frame(width: 38, height: 14)
        }
    }

    /// Floating chrome for fullscreen mode: same actions, no row budget.
    private var fullscreenToolbar: some View {
        HStack(spacing: 6) {
            headerActions
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
    }

    private var headerActions: some View {
        HStack(spacing: 6) {
            IconActionButton(symbol: "square.and.arrow.down", size: 24, tone: .dark,
                             enabled: engine.isRunning) {
                engine.saveState()
            }
            .accessibilityLabel(L("存档"))

            IconActionButton(symbol: "square.and.arrow.up", size: 24, tone: .dark,
                             enabled: engine.isRunning) {
                engine.saveSheet.isPresented = true
            }
            .accessibilityLabel(L("读档"))

            IconActionButton(symbol: engine.isPaused ? "play.fill" : "pause.fill",
                             size: 24, tone: .dark, active: engine.isPaused,
                             enabled: engine.isRunning) {
                engine.togglePause()
            }
            .accessibilityLabel(engine.isPaused ? L("继续") : L("暂停"))

            IconActionButton(symbol: engine.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             size: 24, tone: .dark, active: engine.isMuted,
                             enabled: engine.isRunning) {
                engine.toggleMute()
            }
            .accessibilityLabel(engine.isMuted ? L("取消静音") : L("静音"))

            speedButton(size: 24, tone: .dark)

            IconActionButton(symbol: engine.isRunning ? "stop.fill" : "folder",
                             size: 24, tone: .dark) {
                if engine.isRunning { engine.stop() } else { pickROM() }
            }
            .accessibilityLabel(engine.isRunning ? L("停止") : L("选择 ROM"))

            IconActionButton(symbol: "rotate.right", size: 24, tone: .dark) {
                orientation.cycle()
                engine.showToast(orientation.mode.shortLabel)
            }
            .accessibilityLabel(String(format: L("切换屏幕方向，当前%@"), orientation.mode.shortLabel))

            legalIconButton
        }
    }

    // MARK: - Screen

    @ViewBuilder
    private func screen(width: CGFloat?, height: CGFloat,
                        toastTopPadding: CGFloat = 12) -> some View {
        EmulatorScreen(engine: engine)
            .frame(width: width, height: height)
            .background(Color.black)
            .overlay(Rectangle().stroke(Color.white.opacity(0.12), lineWidth: 1))
            .clipped()
            .overlay {
                if !engine.isRunning {
                    VStack(spacing: 10) {
                        Image(systemName: "gamecontroller")
                            .font(.system(size: 42))
                            .foregroundStyle(.white.opacity(0.5))
                        Text(engine.status)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.65))
                        Button(L("选择 ROM")) { pickROM() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                // A frozen frame with no cue looks like a crash, so pausing
                // dims the picture and tells the user how to continue. The
                // overlay is the tap target that resumes the game.
                if engine.isRunning && engine.isPaused {
                    ZStack {
                        Color.black.opacity(0.45)
                        VStack(spacing: 10) {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 30, weight: .bold))
                            Text(L("已暂停"))
                                .font(.subheadline.weight(.semibold))
                            Text(L("点击屏幕继续"))
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.62))
                        }
                        .foregroundStyle(.white.opacity(0.92))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { engine.resume() }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: engine.isPaused)
            .overlay(alignment: .top) {
                if let toast = engine.toast {
                    Text(toast)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.72), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 1))
                        .padding(.top, toastTopPadding)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: engine.toast)
    }

    // MARK: - ROM loading

    private func pickROM() {
        RomPicker.present { url in
            loadROM(at: url)
        }
    }

    private func loadROM(at url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            _ = engine.load(data: data, name: url.lastPathComponent)
        } catch {
            engine.status = String(format: L("读取 ROM 失败：%@"), error.localizedDescription)
        }
    }

    private func handleLaunchROM() {
#if DEBUG
        if !VBAmApp.debugROMConsumed, let path = VBAmApp.debugROMPath {
            VBAmApp.debugROMConsumed = true
            // Accept either an absolute path or a bare file name that already
            // lives in the app's Documents folder, which is what `devicectl`
            // can address without knowing the container UUID.
            var url = URL(fileURLWithPath: path)
            if !FileManager.default.fileExists(atPath: url.path),
               let documents = FileManager.default.urls(for: .documentDirectory,
                                                        in: .userDomainMask).first {
                url = documents.appendingPathComponent(url.lastPathComponent)
            }
            loadROM(at: url)
        }
#endif
    }
}

/// Load sheet: the rolling auto save is pinned at the top, manual snapshots
/// are listed by time and can be removed individually.
struct LoadStateSheet: View {
    @ObservedObject var engine: EmulatorEngine
    @ObservedObject var model: SaveSheetModel
    @Environment(\.dismiss) private var dismiss

    private var slots: [SaveSlot] { model.slots }
    private var autoSlot: SaveSlot? { slots.first { $0.kind == .auto } }
    private var manualSlots: [SaveSlot] { slots.filter { $0.kind == .manual } }

    private var icloudStatus: String {
        SaveTransfer.shared.iCloudAvailable
            ? L("iCloud 自动同步已开启：切到后台会自动备份，重装后可自动恢复。")
            : L("iCloud 未启用。请用「导出备份」把存档存到文件 App，重装后用「导入备份」恢复。")
    }

    /// Timestamped base name so exports never overwrite each other and the
    /// date is visible at a glance in the Files app.
    private func exportBaseName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return "Reco-GBA-saves-\(formatter.string(from: Date()))"
    }

    private func prepareExport() {
        guard !model.isBusy else { return }
        model.isBusy = true
        model.busyLabel = L("正在打包备份…")
        // Packing a 16 MB ROM plus snapshots is slow enough to freeze the UI;
        // do it off the main thread, then present the exporter once ready.
        DispatchQueue.global(qos: .userInitiated).async {
            let result = SaveTransfer.shared.makeArchive()
            DispatchQueue.main.async {
                model.isBusy = false
                switch result {
                case .success(let data):
                    model.exportData = data
                    model.isExporting = true
                case .failure(let error):
                    engine.showToast(String(format: L("导出失败：%@"), error.localizedDescription))
                }
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard let url = try? result.get().first else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            engine.showToast(L("读取存档包失败"))
            return
        }
        model.isBusy = true
        model.busyLabel = L("正在恢复备份…")
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = SaveTransfer.shared.restore(from: data)
            DispatchQueue.main.async {
                model.isBusy = false
                switch outcome {
                case .success(let count):
                    engine.showToast(String(format: L("已恢复 %lld 个文件，请重新打开游戏"), count))
                    refresh()
                case .failure(let error):
                    engine.showToast(String(format: L("导入失败：%@"), error.localizedDescription))
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if slots.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "square.stack.3d.up.slash")
                            .font(.system(size: 38))
                            .foregroundStyle(.secondary)
                        Text(L("还没有存档"))
                            .font(.headline)
                        Text(L("游戏中会自动保存；点击存档按钮可添加带时间的手动存档。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if let autoSlot {
                            Section(L("默认存档")) { row(for: autoSlot) }
                        }
                        if !manualSlots.isEmpty {
                            Section(L("手动存档")) {
                                ForEach(manualSlots) { slot in row(for: slot) }
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        Button {
                            prepareExport()
                        } label: {
                            Label(L("导出备份"), systemImage: "square.and.arrow.up.on.square")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isBusy)

                        Button {
                            model.isImporting = true
                        } label: {
                            Label(L("导入备份"), systemImage: "square.and.arrow.down.on.square")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isBusy)
                    }

                    Text(icloudStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .navigationTitle(L("存档管理"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("完成")) { dismiss() }
                }
            }
            .onAppear(perform: refresh)
            .confirmationDialog(
                L("删除这个手动存档？"),
                isPresented: Binding(
                    get: { model.pendingDelete != nil },
                    set: { if !$0 { model.pendingDelete = nil } }
                ),
                presenting: model.pendingDelete
            ) { slot in
                Button(L("删除"), role: .destructive) {
                    engine.deleteState(slot)
                    model.pendingDelete = nil
                    refresh()
                }
            } message: { slot in
                Text(slot.title)
            }
            // Export/import must be presented from THIS sheet's hierarchy.
            // Attaching them to the parent ContentView while this sheet is up
            // makes UIKit ignore the presentation (the button looks dead).
            .fileExporter(
                isPresented: Binding(
                    get: { model.isExporting },
                    set: { model.isExporting = $0 }
                ),
                document: SaveArchiveFile(data: model.exportData ?? Data()),
                contentType: .recoboxGBAArchive,
                defaultFilename: exportBaseName()
            ) { result in
                switch result {
                case .success: engine.showToast(L("存档已导出"))
                case .failure: engine.showToast(L("导出已取消"))
                }
            }
            // Only our private archive type is offered; every other file in
            // the picker is greyed out by the system document browser.
            .fileImporter(
                isPresented: Binding(
                    get: { model.isImporting },
                    set: { model.isImporting = $0 }
                ),
                allowedContentTypes: [.recoboxGBAArchive],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .overlay {
                if model.isBusy {
                    ZStack {
                        Color.black.opacity(0.32).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                                .progressViewStyle(.circular)
                            Text(model.busyLabel)
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(22)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func row(for slot: SaveSlot) -> some View {
        HStack(spacing: 12) {
            Image(systemName: slot.kind == .auto ? "clock.arrow.circlepath" : "bookmark.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(slot.kind == .auto ? Color.purple : Color.blue)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text(slot.title)
                    .font(.system(size: 15, weight: .semibold))
                Text(slot.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            engine.loadState(from: slot)
            dismiss()
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if slot.kind == .manual {
                Button(role: .destructive) { model.pendingDelete = slot } label: {
                    Label(L("删除"), systemImage: "trash")
                }
            }
        }
    }

    private func refresh() {
        model.slots = engine.availableStates()
    }
}
