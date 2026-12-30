import SwiftUI
import UIKit

/// Something to hand to the iOS share sheet.
struct ShareRequest: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Opens the iPhone's own "choose where to save" screen (Files: On My iPhone, iCloud Drive, folders)
/// for a copy of a file. Presented by UIKit from the screen on top, so one tap is enough.
@MainActor
final class SaveToFiles: NSObject, UIDocumentPickerDelegate {
    static let shared = SaveToFiles()
    private var onDone: ((Bool) -> Void)?

    /// False when there is no screen to present from.
    @discardableResult
    func present(_ file: URL, onDone: @escaping (Bool) -> Void) -> Bool {
        guard let top = SaveToFiles.topController() else { return false }
        self.onDone = onDone
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = self
        picker.shouldShowFileExtensions = true
        top.present(picker, animated: true)
        return true
    }

    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first { $0.isKeyWindow } ?? windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in self.finish(true) }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in self.finish(false) }
    }

    private func finish(_ saved: Bool) {
        let done = onDone
        onDone = nil
        done?(saved)
    }
}

enum ShareUtils {
    static func pdfRequest(_ file: URL) -> ShareRequest {
        ShareRequest(items: [file])
    }

    static func imagesRequest(_ files: [URL]) -> ShareRequest? {
        files.isEmpty ? nil : ShareRequest(items: files)
    }

    static func textRequest(_ text: String) -> ShareRequest {
        ShareRequest(items: [text])
    }

    static func copy(_ text: String, to pasteboard: UIPasteboard = .general) {
        pasteboard.string = text
    }

    /// The link when the whole text is one web address (with or without "http://"), else nil.
    static func webURL(_ text: String) -> URL? {
        if text.isEmpty { return nil }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        let matches = detector.matches(in: text, options: [], range: whole)
        guard matches.count == 1, let match = matches.first, NSEqualRanges(match.range, whole), let url = match.url else { return nil }
        let scheme = (url.scheme ?? "").lowercased()
        return scheme == "http" || scheme == "https" ? url : nil
    }

    static func isWebURL(_ text: String) -> Bool {
        webURL(text) != nil
    }
}
