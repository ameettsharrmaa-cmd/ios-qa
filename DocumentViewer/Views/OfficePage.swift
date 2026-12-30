import SwiftUI
import UIKit
import WebKit

/// Shows a Word or PowerPoint file (new or old format) as it was made, with its tables, pictures and slides.
/// iOS itself draws these files in a web view. Nothing leaves the phone.
@MainActor
final class OfficePage: NSObject, ObservableObject {
    enum State: Equatable { case loading, shown, failed }

    /// What the finished page says about itself.
    private struct Report: Decodable {
        let text: String
        let pictures: Int
        let width: Double
        let height: Double
        /// Where the text and pictures end; the page itself is at least as high as the screen.
        let bottom: Double
        let boxes: [[Double]]
    }

    @Published private(set) var state = State.loading
    @Published private(set) var pages = 1
    @Published private(set) var page = 1
    @Published private(set) var zoom = 100
    /// The text the page shows.
    @Published private(set) var text = ""

    let web: WKWebView
    /// One store for all files, kept in memory only: a new one for every file makes iOS start its web parts again.
    private static let store = WKWebsiteDataStore.nonPersistent()
    private let url: URL
    /// The number of slides; 0 for a Word file or when it is not known.
    private let slideCount: Int
    private let isPresentation: Bool
    /// The reader of this app found text in the file, so an empty page means that iOS could not draw it.
    private let expectsText: Bool

    /// Where every page starts, as a part of the whole height.
    private var starts: [CGFloat] = [0]
    private var fitScale: CGFloat = 1
    private var isStarted = false
    private var tries = 0
    private var timer: Task<Void, Never>?

    init(url: URL, isPresentation: Bool, slideCount: Int, expectsText: Bool) {
        self.url = url
        self.isPresentation = isPresentation
        self.slideCount = slideCount
        self.expectsText = expectsText
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = OfficePage.store
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        web.navigationDelegate = self
        web.scrollView.delegate = self
        web.accessibilityIdentifier = "officePage"
    }

    /// Called when the page has its size on screen.
    func start() {
        if isStarted { return }
        isStarted = true
        load()
    }

    func stop() {
        timer?.cancel()
        web.stopLoading()
    }

    private func load() {
        tries += 1
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            if !Task.isCancelled { self?.tryAgainOrFail() }
        }
        web.loadFileURL(url, allowingReadAccessTo: url)
    }

    /// The system's web process can stop under memory pressure: one more try, then the plain viewer takes over.
    private func tryAgainOrFail() {
        guard state != .failed else { return }
        if tries < 2 {
            state = .loading
            load()
        } else {
            timer?.cancel()
            state = .failed
        }
    }

    private static let question = """
    (function () {
      var boxes = [], bottom = 0, all = document.body ? document.body.getElementsByTagName('*') : [];
      for (var i = 0; i < all.length; i++) {
        var r = all[i].getBoundingClientRect(), shape = r.height / r.width;
        var holds = /^(img|svg|canvas|object|embed|iframe|td)$/i.test(all[i].tagName);
        for (var n = all[i].firstChild; n && !holds; n = n.nextSibling) {
          holds = n.nodeType === 3 && n.nodeValue.trim() !== '';
        }
        if (holds && r.width > 0) {
          bottom = Math.max(bottom, r.bottom + window.pageYOffset);
        }
        if (r.width >= 50 && shape > 0.3 && shape < 2) {
          boxes.push([r.left + window.pageXOffset, r.top + window.pageYOffset, r.width, r.height]);
        }
      }
      var d = document.documentElement;
      return JSON.stringify({
        text: document.body ? document.body.innerText : '',
        pictures: document.querySelectorAll('img, svg, canvas, object, embed').length,
        width: d.scrollWidth, height: d.scrollHeight, bottom: bottom, boxes: boxes.slice(0, 20000)
      });
    })()
    """

    /// The Office reader can still be laying out when the page says it is loaded, so an empty answer is asked again.
    private func ask() async {
        let attempt: Int = tries
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if attempt != tries || state == .failed { return }
            guard let answer = await report() else { continue }
            let found: String = OfficePage.clean(answer.text)
            if found.isEmpty && (expectsText || answer.pictures == 0) { continue }
            timer?.cancel()
            text = found
            starts = isPresentation
                ? OfficePage.slideStarts(boxes: answer.boxes, height: answer.height, count: slideCount)
                : OfficePage.pageStarts(width: answer.width, height: answer.height, bottom: answer.bottom)
            pages = starts.count
            page = 1
            fitScale = web.scrollView.zoomScale
            state = .shown
            return
        }
        if attempt == tries { timer?.cancel(); state = .failed }
    }

    private func report() async -> Report? {
        let answer: String? = await withCheckedContinuation { continuation in
            web.evaluateJavaScript(OfficePage.question) { value, _ in continuation.resume(returning: value as? String) }
        }
        guard let answer else { return nil }
        return try? JSONDecoder().decode(Report.self, from: Data(answer.utf8))
    }

    nonisolated static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Pages

    /// The slides are the widest boxes of the page. When they cannot be told apart, the height is shared out equally.
    nonisolated static func slideStarts(boxes: [[Double]], height: Double, count: Int) -> [CGFloat] {
        guard height > 0 else { return [0] }
        // The body holds all slides: it is higher than a slide can be.
        let limit: Double = count > 1 ? height / Double(count) * 1.2 : height
        let usable: [[Double]] = boxes.filter { $0.count == 4 && $0[3] <= limit }
        let widest: Double = usable.map { $0[2] }.max() ?? 0
        var found: [(top: Double, height: Double)] = []
        for box in usable.filter({ $0[2] >= widest * 0.98 && $0[3] >= widest * 0.4 }).sorted(by: { $0[1] < $1[1] }) {
            // A slide and its background are two boxes in the same place.
            if let last = found.last, box[1] - last.top < last.height / 2 { continue }
            found.append((top: box[1], height: box[3]))
        }
        if count == 0 || found.count == count {
            return found.isEmpty ? [0] : found.map { CGFloat($0.top / height) }
        }
        return (0..<count).map { CGFloat($0) / CGFloat(count) }
    }

    /// A Word file is one long page here; it is counted in sheets of paper shape.
    nonisolated static func pageStarts(width: Double, height: Double, bottom: Double) -> [CGFloat] {
        guard width > 0, height > 0 else { return [0] }
        let sheet: Double = width * 1.4142
        let count: Int = max(1, Int((min(bottom, height) / sheet - 0.05).rounded(.up)))
        return (0..<count).map { CGFloat(Double($0) * sheet / height) }
    }

    func go(to wanted: Int) {
        guard state == .shown, wanted >= 1, wanted <= starts.count else { return }
        page = wanted
        let scroll: UIScrollView = web.scrollView
        let inset: UIEdgeInsets = scroll.adjustedContentInset
        let top: CGFloat = -inset.top
        let bottom: CGFloat = max(top, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        let y: CGFloat = min(max(starts[wanted - 1] * scroll.contentSize.height + top, top), bottom)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: true)
    }

    func setZoom(_ percent: Int) {
        guard state == .shown else { return }
        zoom = min(max(percent, 50), 300)
        let scroll: UIScrollView = web.scrollView
        let scale: CGFloat = fitScale * CGFloat(zoom) / 100
        scroll.minimumZoomScale = min(scroll.minimumZoomScale, fitScale * 0.5)
        scroll.maximumZoomScale = max(scroll.maximumZoomScale, fitScale * 3)
        scroll.setZoomScale(scale, animated: false)
    }
}

extension OfficePage: WKNavigationDelegate {
    /// Only the file itself is opened here. A web link in it opens in the browser.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let target = navigationAction.request.url else { return .cancel }
        let scheme: String = target.scheme?.lowercased() ?? ""
        if navigationAction.navigationType == .linkActivated && ["http", "https", "mailto", "tel"].contains(scheme) {
            _ = await UIApplication.shared.open(target)
            return .cancel
        }
        return ["http", "https", "ftp"].contains(scheme) ? .cancel : .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if state == .loading { Task { await ask() } }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if state == .loading { tryAgainOrFail() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if state == .loading { tryAgainOrFail() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        tryAgainOrFail()
    }
}

extension OfficePage: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // The page buttons set the number themselves.
        guard state == .shown, scrollView.isDragging || scrollView.isDecelerating, scrollView.contentSize.height > 0 else { return }
        let end: CGFloat = scrollView.contentOffset.y + scrollView.bounds.height
        let middle: CGFloat = (scrollView.contentOffset.y + scrollView.bounds.height * 0.4) / scrollView.contentSize.height
        var now: Int = max(starts.filter { $0 <= middle }.count, 1)
        if end >= scrollView.contentSize.height - 1 { now = starts.count }
        if now != page { page = now }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        // Two fingers: the number in the bottom bar follows.
        guard state == .shown, fitScale > 0, scrollView.pinchGestureRecognizer?.state == .changed else { return }
        let percent: Int = min(max(Int((scrollView.zoomScale / fitScale * 100).rounded()), 50), 300)
        if percent != zoom { zoom = percent }
    }
}

/// The page on screen, with a spinner until it is drawn. When iOS cannot draw the file, `fallback` is shown.
struct OfficePageView<Fallback: View>: View {
    @ObservedObject var office: OfficePage
    @ViewBuilder let fallback: () -> Fallback

    var body: some View {
        if office.state == .failed {
            fallback()
        } else {
            OfficeWebHost(office: office)
                .overlay {
                    if office.state == .loading {
                        ZStack {
                            Color.white
                            Spinner()
                        }
                    }
                }
                .overlay(alignment: .topLeading) {
                    if LaunchSetup.showsViewerText && office.state == .shown {
                        Color.clear
                            .frame(width: 1, height: 1)
                            .accessibilityElement()
                            .accessibilityLabel(office.text)
                            .accessibilityIdentifier("viewerText")
                    }
                }
                .onDisappear { office.stop() }
        }
    }
}

private struct OfficeWebHost: UIViewRepresentable {
    let office: OfficePage

    func makeUIView(context: Context) -> Host {
        let host = Host()
        host.office = office
        host.clipsToBounds = true
        host.addSubview(office.web)
        return host
    }

    func updateUIView(_ view: Host, context: Context) {}

    /// Starts to load once it has a size: iOS fits the page to the width it finds then.
    final class Host: UIView {
        weak var office: OfficePage?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let office, bounds.width > 0, bounds.height > 0 else { return }
            if office.web.superview === self { office.web.frame = bounds }
            office.start()
        }
    }
}
