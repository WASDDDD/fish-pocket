import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The system's document picker in "copy into the app first" mode.
///
/// SwiftUI's `.fileImporter` hands over security-scoped URLs and asks the app to read them
/// itself, on whatever thread the callback runs. For a file that still lives in iCloud or in
/// another app's container that read waits on the provider — and if the app is busy the
/// picker just sits there, which is what happens when a 120 MB archive is opened. With
/// `asCopy: true` the system copies the file into the app's own container before the picker
/// closes, so what comes back is a plain local file that reads instantly.
struct DocumentPicker: UIViewControllerRepresentable {
    var contentTypes: [UTType] = [.item]
    var allowsMultiple = true
    let picked: ([URL]) -> Void

    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = allowsMultiple
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: DocumentPicker

        init(_ parent: DocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.picked(urls)
            parent.dismiss()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}
