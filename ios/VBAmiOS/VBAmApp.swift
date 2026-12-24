import SwiftUI

@main
struct VBAmApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private let engine = EmulatorEngine()
    private let orientation = OrientationController()

#if DEBUG
    /// Set via `simctl launch ... SIMCTL_CHILD_VBAM_ROM_PATH=/path/rom.gba`.
    static var debugROMPath: String? {
        ProcessInfo.processInfo.environment["VBAM_ROM_PATH"]
    }
    static var debugROMConsumed = false
#endif

    var body: some Scene {
        WindowGroup {
            ContentView(engine: engine, orientation: orientation)
        }
    }
}
