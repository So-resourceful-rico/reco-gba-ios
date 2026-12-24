import UIKit
import UniformTypeIdentifiers

private var pickerDelegateKey: UInt8 = 0

private final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
    let onLoad: (URL) -> Void

    init(onLoad: @escaping (URL) -> Void) {
        self.onLoad = onLoad
    }

    func documentPicker(_ controller: UIDocumentPickerViewController,
                        didPickDocumentsAt urls: [URL]) {
        if let url = urls.first { onLoad(url) }
        controller.dismiss(animated: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        controller.dismiss(animated: true)
    }
}

/// Presents the system file picker without requiring SwiftUI @State/@Binding.
enum RomPicker {
    static func present(onLoad: @escaping (URL) -> Void) {
        guard let scene = UIApplication.shared.connectedScenes
                .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            return
        }

        var types: [UTType] = []
        for ext in ["gba", "agb", "gb", "gbc", "cgb", "sgb"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false

        let delegate = PickerDelegate(onLoad: onLoad)
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &pickerDelegateKey, delegate, .OBJC_ASSOCIATION_RETAIN)

        root.present(picker, animated: true)
    }
}
