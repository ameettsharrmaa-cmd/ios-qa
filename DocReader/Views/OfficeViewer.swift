import SwiftUI
import QuickLook
import WebKit

enum DisplayMode: String, CaseIterable, Identifiable {
    case quickLook, web
    var id: String { rawValue }
    var title: String { self == .quickLook ? "Quick Look" : "Web" }
}

/// Office, iWork, CSV, HTML and image files: QuickLook, or WKWebView as an alternative.
struct OfficeViewer: View {
    let url: URL
    let kind: DocKind
    @State private var mode: DisplayMode

    init(url: URL, kind: DocKind) {
        self.url = url
        self.kind = kind
        _mode = State(initialValue: kind.viewer == .web ? .web : .quickLook)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Display", selection: $mode) {
                ForEach(DisplayMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityIdentifier("displayModePicker")

            switch mode {
            case .quickLook:
                QuickLookView(url: url)
                    .accessibilityIdentifier("quickLookView")
            case .web:
                WebDocumentView(url: url)
                    .accessibilityIdentifier("webView")
            }
        }
        .background(Kit.page.ignoresSafeArea())
    }
}

struct QuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            controller.reloadData()
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

/// Local-only web view: JavaScript off, read access limited to the document's own folder.
struct WebDocumentView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: .zero, configuration: config)
        web.allowsBackForwardNavigationGestures = false
        web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        if web.url?.standardizedFileURL != url.standardizedFileURL && !web.isLoading {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }
}
