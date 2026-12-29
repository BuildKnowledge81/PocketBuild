import SwiftUI
import UniformTypeIdentifiers

/// The Files picker. SwiftUI's own `fileImporter` opens files in place, which can fail in apps signed by someone
/// other than their developer, so this asks for a copy of the file instead.
struct DocumentPicker: UIViewControllerRepresentable {
    enum Kind: String, Identifiable {
        case zip, folder
        var id: String { rawValue }
    }

    let kind: Kind
    let onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // Any file can be chosen, because some apps save zips without saying what they are. Folders can't be copied.
        let picker = kind == .zip
            ? UIDocumentPickerViewController(forOpeningContentTypes: [.zip, .archive, .data], asCopy: true)
            : UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if !urls.isEmpty { onPick(urls) }
        }
    }
}
