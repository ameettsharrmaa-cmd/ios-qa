import SwiftUI
import UIKit

/// The system's save screen: the user picks the folder (iPhone, iCloud Drive, Google Drive…) and the file name.
struct SaveToPicker: UIViewControllerRepresentable {
    let files: [URL]
    /// Where the files were saved. Not called when the user cancels.
    let onSave: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: SaveNames.prepared(files), asCopy: true)
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onSave: onSave) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onSave: ([URL]) -> Void
        init(onSave: @escaping ([URL]) -> Void) { self.onSave = onSave }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            SaveNames.remember(urls)
            onSave(urls)
        }
    }
}
