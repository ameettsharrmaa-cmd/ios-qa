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
