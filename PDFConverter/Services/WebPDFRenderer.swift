import UIKit
import WebKit

/// Loads a local Office/iWork file or a web page in an off-screen WKWebView and returns `createPDF` output
/// (one tall page; `ConvertEngine.paginate` cuts it into paper-sized pages).
@MainActor
final class WebPDFRenderer: NSObject, WKNavigationDelegate {
    enum Source {
        case file(URL)
        case web(URL)
    }

    private var loadContinuation: CheckedContinuation<Void, Error>?

    func render(_ source: Source, width: CGFloat, timeout: TimeInterval = 30) async throws -> Data {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: width * 1.414), configuration: config)
        webView.navigationDelegate = self
        webView.isOpaque = true
        webView.backgroundColor = .white
        attachOffscreen(webView)
        defer { webView.removeFromSuperview() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                loadContinuation = continuation
                let tooSlow: ConvertError
                switch source {
                case .file(let url):
                    tooSlow = .slowFile(url.lastPathComponent)
                    webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
                case .web(let url):
                    tooSlow = .timeout
                    webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout))
                }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    self?.finishLoad(.failure(tooSlow))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finishLoad(.failure(CancellationError())) }
        }

        // Give the page (and WebKit's Office renderer) a moment to finish layout and images.
        try await Task.sleep(nanoseconds: 900_000_000)

        let data: Data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            webView.createPDF(configuration: WKPDFConfiguration()) { result in
                continuation.resume(with: result)
            }
        }
        guard !data.isEmpty else { throw ConvertError.empty }
        return data
    }

    /// A page that forwards to another address reports the first load as cancelled while the real one goes on.
    nonisolated static func isRedirect(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled
    }

    private func finishLoad(_ result: Result<Void, Error>) {
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        continuation.resume(with: result)
    }

    /// WebKit only lays out reliably when the view is in a window; park it outside the visible area.
    private func attachOffscreen(_ webView: WKWebView) {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        webView.frame.origin = CGPoint(x: -webView.frame.width - 200, y: 0)
        window?.addSubview(webView)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoad(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if !Self.isRedirect(error) { finishLoad(.failure(error)) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if !Self.isRedirect(error) { finishLoad(.failure(error)) }
    }
}
