import Foundation

/// Handles archiving everything that lives in Documents (ROMs + every save
/// slot) into a single portable file, restoring it on import, and mirroring it
/// to iCloud when the container is available.
///
/// The core problem this solves: an iOS app uninstall deletes its entire
/// sandbox, so anything under Documents dies with it. A zip exported to the
/// Files app (iCloud Drive / On My iPhone) lives outside that sandbox and
/// survives reinstall.
final class SaveTransfer {
    static let shared = SaveTransfer()

    /// File name used inside the archive. Kept stable so imports are simple.
    /// The private extension distinguishes our backups from plain zips.
    static let archiveName = "Reco-GBA-saves.rcbg"

    private let fm = FileManager.default
    private var documentsURL: URL? {
        fm.urls(for: .documentDirectory, in: .userDomainMask).first
    }

    // MARK: - What gets archived

    /// True when the sandbox holds no ROMs or saves yet (first launch after
    /// a bundle-ID change).
    var isEmpty: Bool { transferableFiles().isEmpty }

    /// Diagnostics and test leftovers are excluded; everything else in
    /// Documents is a ROM or a save and should travel with the archive.
    private func transferableFiles() -> [URL] {
        guard let documentsURL else { return [] }
        let files = (try? fm.contentsOfDirectory(
            at: documentsURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles])) ?? []
        return files.filter { url in
            let name = url.lastPathComponent
            if name == "audio_stats.txt" || name.hasSuffix("_test.txt") { return false }
            var isDirectory: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
    }

    /// Builds the zip in memory. Callers hand the result to a file exporter.
    func makeArchive() -> Result<Data, Error> {
        guard documentsURL != nil else {
            return .failure(NSError(domain: "SaveTransfer", code: 1,
                                    userInfo: [NSLocalizedDescriptionKey: L("找不到存档目录")]))
        }
        // Flush the in-game (.sav) data first so the archive is current.
        NotificationCenter.default.post(name: .vbamFlushBattery, object: nil)

        var entries: [(name: String, data: Data)] = []
        for url in transferableFiles() {
            guard let data = try? Data(contentsOf: url) else { continue }
            entries.append((name: url.lastPathComponent, data: data))
        }
        guard !entries.isEmpty else {
            return .failure(NSError(domain: "SaveTransfer", code: 2,
                                    userInfo: [NSLocalizedDescriptionKey: L("没有可导出的存档")]))
        }
        return .success(ZipArchive.archive(entries: entries))
    }

    /// Writes an empty placeholder archive so `fileExporter` has a URL to
    /// present; the actual bytes come from `makeArchive()` via `snapshot`.
    func placeholderURL() -> URL? {
        guard let documentsURL else { return nil }
        return documentsURL.appendingPathComponent(Self.archiveName)
    }

    // MARK: - Import

    /// Restores every archived file into Documents, overwriting same-named
    /// files. Only flat, known-good save/ROM files are accepted; the zip reader
    /// already rejects path components.
    @discardableResult
    func restore(from data: Data) -> Result<Int, Error> {
        guard let documentsURL else {
            return .failure(NSError(domain: "SaveTransfer", code: 3,
                                    userInfo: [NSLocalizedDescriptionKey: L("找不到存档目录")]))
        }
        let entries: [ZipArchive.Entry]
        do {
            entries = try ZipArchive.extract(data)
        } catch {
            return .failure(error)
        }
        var restored = 0
        for entry in entries {
            let name = entry.name
            // Only ROMs and save files belong in Documents. Ignore stray files
            // (README, __MACOSX, etc.) that other zip tools may inject.
            let ext = (name as NSString).pathExtension.lowercased()
            let isROM = ["gba", "gbc", "gb"].contains(ext)
            let isSave = name.contains(".sav") || name.hasSuffix(".state")
            guard isROM || isSave else { continue }
            let dest = documentsURL.appendingPathComponent(name)
            do {
                try entry.data.write(to: dest, options: .atomic)
                restored += 1
            } catch {
                return .failure(error)
            }
        }
        guard restored > 0 else {
            return .failure(NSError(domain: "SaveTransfer", code: 4,
                                    userInfo: [NSLocalizedDescriptionKey: L("存档包里没有可恢复的文件")]))
        }
        return .success(restored)
    }

    // MARK: - iCloud mirror

    /// The ubiquity container is only available with a paid developer account
    /// and the iCloud capability enabled. On a Personal Team it returns nil,
    /// in which case sync is disabled and the manual export remains the way to
    /// keep saves across a reinstall.
    var iCloudAvailable: Bool { iCloudURL != nil }

    private var iCloudURL: URL? {
        fm.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents")
    }

    private var mirrorURL: URL? {
        iCloudURL?.appendingPathComponent("SaveMirror.zip")
    }

    /// Copies the current archive into the iCloud container. Best-effort: a
    /// failed write simply leaves the previous mirror in place.
    func mirrorToiCloud() {
        guard let mirrorURL, let documentsURL else { return }
        let result = makeArchive()  // also flushes .sav
        guard case .success(let data) = result else { return }
        try? fm.createDirectory(at: documentsURL, withIntermediateDirectories: true)
        // Ensure the iCloud Documents dir exists before writing.
        if let iCloudURL { try? fm.createDirectory(at: iCloudURL, withIntermediateDirectories: true) }
        try? data.write(to: mirrorURL, options: .atomic)
    }

    /// Restores from the iCloud mirror if it is newer than the local
    /// auto-save. Called on cold launch / foreground. Returns the number of
    /// files restored, or nil when iCloud is unavailable / nothing to do.
    func restoreFromiCloudIfNewer() -> Int? {
        guard iCloudAvailable, let mirrorURL else { return nil }
        guard fm.fileExists(atPath: mirrorURL.path) else { return nil }

        // Ask iCloud to download the mirror if it is still a placeholder.
        if fm.fileExists(atPath: mirrorURL.path) {
            try? fm.startDownloadingUbiquitousItem(at: mirrorURL)
        }
        guard let data = try? Data(contentsOf: mirrorURL) else { return nil }

        // Compare the mirror's own archive timestamp with the newest local
        // save. Only overwrite when the cloud copy is clearly newer, so a
        // fresh local session is not rolled back by a stale mirror.
        let mirrorDate = (try? mirrorURL.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate) ?? Date.distantPast
        let newestLocal = transferableFiles().compactMap { url in
            try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }.max() ?? Date.distantPast
        guard mirrorDate > newestLocal.addingTimeInterval(2) else { return nil }

        let result = restore(from: data)
        if case .success(let count) = result { return count }
        return nil
    }
}

extension Notification.Name {
    static let vbamFlushBattery = Notification.Name("vbam.flushBattery")
}
