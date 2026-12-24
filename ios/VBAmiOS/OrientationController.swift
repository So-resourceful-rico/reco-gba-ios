import Combine
import SwiftUI
import UIKit

/// UIKit asks the app delegate which orientations are allowed; that answer is
/// the single source of truth for the whole window, so the lock lives here and
/// the controller below keeps it in sync before requesting a rotation.
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var supportedOrientations: UIInterfaceOrientationMask = .allButUpsideDown

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.supportedOrientations
    }
}

/// App-level display mode: portrait / landscape / fullscreen. Fullscreen is a
/// landscape-locked layout that gives the whole height to the 3:2 GBA image
/// and tucks the controls into the side letterbox.
final class OrientationController: ObservableObject {
    enum Mode {
        case portrait
        case landscape
        case fullscreen

        var shortLabel: String {
            switch self {
            case .portrait: return L("竖屏")
            case .landscape: return L("横屏")
            case .fullscreen: return L("全屏")
            }
        }

        var mask: UIInterfaceOrientationMask {
            switch self {
            case .portrait: return .portrait
            case .landscape, .fullscreen: return .landscape
            }
        }

        /// Tap order: portrait -> landscape -> fullscreen -> portrait.
        var next: Mode {
            switch self {
            case .portrait: return .landscape
            case .landscape: return .fullscreen
            case .fullscreen: return .portrait
            }
        }
    }

    let objectWillChange = ObservableObjectPublisher()

    private(set) var mode: Mode = .portrait {
        didSet {
            AppDelegate.supportedOrientations = mode.mask
            objectWillChange.send()
        }
    }

    /// Fullscreen chrome (floating toolbar / SELECT-START) visibility.
    var chromeHidden = false {
        didSet { objectWillChange.send() }
    }

    /// Fullscreen action row starts collapsed into a single downward chevron.
    var fullscreenToolbarExpanded = false {
        didSet { objectWillChange.send() }
    }

    init() {
#if DEBUG
        // Lets the simulator screenshot any mode without a touch:
        // `simctl launch ... SIMCTL_CHILD_VBAM_START_ORIENTATION=fullscreen`.
        if let value = ProcessInfo.processInfo.environment["VBAM_START_ORIENTATION"] {
            switch value {
            case "landscape": mode = .landscape
            case "fullscreen": mode = .fullscreen
            case "portrait": mode = .portrait
            default: break
            }
        }
#endif
        AppDelegate.supportedOrientations = mode.mask
    }

    func cycle() {
        set(mode.next)
    }

    func set(_ newMode: Mode) {
        mode = newMode
        chromeHidden = false
        fullscreenToolbarExpanded = false
        applyGeometry(for: newMode)
    }

    func toggleChrome() {
        chromeHidden.toggle()
        if chromeHidden { fullscreenToolbarExpanded = false }
    }

    func toggleFullscreenToolbar() {
        fullscreenToolbarExpanded.toggle()
    }

    /// Rotate immediately if the app was launched straight into a locked mode.
    func syncOnLaunch() {
        applyGeometry(for: mode)
    }

    private func applyGeometry(for mode: Mode) {
        guard let scene = activeWindowScene() else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mode.mask)) { error in
            NSLog("VBAM orientation request failed: %@", String(describing: error))
        }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    private func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
}
