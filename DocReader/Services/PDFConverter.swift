import Foundation
import PDFKit
import UIKit
import WebKit

enum ConvertError: LocalizedError {
    case unreadable
    case emptyOutput
    case timedOut

    var errorDescription: String? {
        switch self {
        case .unreadable: return "The file couldn't be read."
        case .emptyOutput: return "There was nothing to put in the PDF."
        case .timedOut: return "The file took too long to convert."
        }
    }
}

/// Turns any supported document into a PDF, on-device.
/// - Text, Markdown, CSV and RTF: laid out with TextKit on Letter pages, off the main thread (TextPDFWriter).
/// - HTML: loaded in a WKWebView and paginated with its print formatter.
/// - Office and iWork files: loaded in a WKWebView, then `createPDF` captures the rendered document, cut into pages.
/// - Images: placed on a page, aspect-fit.
@MainActor
enum PDFConverter {
    static let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
    static let margin: CGFloat = 54

    static func convert(url: URL, kind: DocKind) async throws -> Data {
        let data: Data
        switch kind {
        case .pdf:
            data = try Data(contentsOf: url)
        case .image:
            guard let image = UIImage(contentsOfFile: url.path) else { throw ConvertError.unreadable }
            data = imagePDF(image)
        case .text, .csv:
            let text = try TextLoader.load(url)
            try requireText(text)
            data = await textPDF(NSAttributedString(string: text, attributes: bodyAttributes))
        case .markdown:
            let text = try TextLoader.load(url)
            try requireText(text)
            data = await textPDF(markdownAttributed(ReaderParser.paragraphs(from: text, markdown: true)))
        case .rtf:
            let attributed = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                    documentAttributes: nil)
            try requireText(attributed.string)
            data = await textPDF(attributed)
        case .html:
            data = try await WebPDFRenderer().render(url: url, paginated: true)
        case .word, .spreadsheet, .presentation, .pages, .numbers, .keynote, .unknown:
            data = try await WebPDFRenderer().render(url: url, paginated: false)
        }
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { throw ConvertError.emptyOutput }
        return data
    }

    private static func requireText(_ text: String) throws {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ConvertError.emptyOutput }
    }

    static var bodyAttributes: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 8
        return [.font: UIFont(name: "Georgia", size: 12) ?? UIFont.systemFont(ofSize: 12), .paragraphStyle: style]
    }

    static func markdownAttributed(_ paragraphs: [ReaderParagraph]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        // Built once: `bodyAttributes` makes a new paragraph style and font lookup, and a long Markdown file
        // has 100,000+ paragraphs.
        let base = bodyAttributes
        for p in paragraphs {
            var attrs = base
            var text = p.text
            switch p.style {
            case .heading(let level):
                let size: CGFloat = level == 1 ? 20 : (level == 2 ? 16 : 14)
                attrs[.font] = UIFont(name: "Georgia-Bold", size: size) ?? UIFont.boldSystemFont(ofSize: size)
            case .bullet(let marker):
                text = "\(marker) \(text)"
            case .quote:
                attrs[.font] = UIFont(name: "Georgia-Italic", size: 12) ?? UIFont.italicSystemFont(ofSize: 12)
            case .code:
                attrs[.font] = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            case .body:
                break
            }
            out.append(NSAttributedString(string: text + "\n", attributes: attrs))
        }
        return out
    }

    /// Lays text out on Letter pages on a background thread, so the UI stays responsive.
    /// UISimpleTextPrintFormatter is not used for this: it re-lays the text out from the start for every page it
    /// draws, so the work grows with pages × length and a 100,000-row CSV (~3,900 pages) never finished.
    static func textPDF(_ text: NSAttributedString) async -> Data {
        let box = UncheckedBox(text)
        let rect = pageRect, inset = margin
        return await Task.detached(priority: .userInitiated) {
            TextPDFWriter.pdf(box.value, pageRect: rect, margin: inset)
        }.value
    }

    /// Lays a print formatter out on Letter pages with 0.75" margins. Used for web pages (HTML); text goes through
    /// TextPDFWriter instead.
    static func paginate(_ formatter: UIPrintFormatter) -> Data {
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
        renderer.setValue(NSValue(cgRect: pageRect), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: pageRect.insetBy(dx: margin, dy: margin)), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, pageRect, nil)
        let count = renderer.numberOfPages
        if count > 0 {
            renderer.prepare(forDrawingPages: NSRange(location: 0, length: count))
            for i in 0..<count {
                // A long web page can be hundreds of pages; drain each page's drawing objects right away
                // instead of keeping them all until the conversion ends.
                autoreleasepool {
                    UIGraphicsBeginPDFPage()
                    renderer.drawPage(at: i, in: UIGraphicsGetPDFContextBounds())
                }
            }
        }
        UIGraphicsEndPDFContext()
        return data as Data
    }

    /// How many pages of `sliceHeight` are needed for `contentHeight` (ignoring a sliver under 2%). Pure, tested.
    static func sliceCount(contentHeight: CGFloat, sliceHeight: CGFloat) -> Int {
        guard sliceHeight > 0, contentHeight > 0 else { return 1 }
        return max(1, Int(((contentHeight - sliceHeight * 0.02) / sliceHeight).rounded(.up)))
    }

    /// WKWebView's `createPDF` gives one very tall page; cut each page into pages with height = width × aspect.
    static func cutIntoPages(_ data: Data, aspect: CGFloat) -> Data {
        guard aspect > 0, let doc = PDFDocument(data: data), doc.pageCount > 0 else { return data }
        let out = PDFDocument()
        var sources: [PDFDocument] = [] // keep source documents alive while their pages are copied
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let rect = CGRect(x: 0, y: 0, width: box.width, height: box.width * aspect)
            let count = sliceCount(contentHeight: box.height, sliceHeight: rect.height)
            let part = UIGraphicsPDFRenderer(bounds: rect).pdfData { ctx in
                for s in 0..<count {
                    autoreleasepool {
                        ctx.beginPage()
                        let cg = ctx.cgContext
                        cg.saveGState()
                        UIColor.white.setFill()
                        cg.fill(rect)
                        cg.clip(to: rect)
                        // Flip to PDF space, then show the s-th slice counted from the top.
                        cg.translateBy(x: 0, y: rect.height)
                        cg.scaleBy(x: 1, y: -1)
                        cg.translateBy(x: -box.minX, y: -(box.maxY - CGFloat(s + 1) * rect.height))
                        page.draw(with: .mediaBox, to: cg)
                        cg.restoreGState()
                    }
                }
            }
            if doc.pageCount == 1 { return part }
            guard let cut = PDFDocument(data: part) else { continue }
            sources.append(cut)
            for s in 0..<cut.pageCount {
                if let copy = cut.page(at: s)?.copy() as? PDFPage { out.insert(copy, at: out.pageCount) }
            }
        }
        let result = out.dataRepresentation() ?? data
        sources.removeAll()
        return result
    }

    static func imagePDF(_ image: UIImage) -> Data {
        UIGraphicsPDFRenderer(bounds: pageRect).pdfData { ctx in
            ctx.beginPage()
            let box = pageRect.insetBy(dx: margin / 2, dy: margin / 2)
            let size = image.size
            guard size.width > 0, size.height > 0 else { return }
            let scale = min(box.width / size.width, box.height / size.height)
            let w = size.width * scale, h = size.height * scale
            image.draw(in: CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h))
        }
    }
}

/// Loads a local file in an off-screen WKWebView and turns the rendered result into a PDF.
@MainActor
final class WebPDFRenderer: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var loadWaiter: ResumeOnce<Void>?

    /// Longest wait for the page to load, and for WebKit to produce the PDF, before failing with `.timedOut`.
    static let timeoutSeconds: Double = 90

    func render(url: URL, paginated: Bool) async throws -> Data {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: PDFConverter.pageRect, configuration: config)
        web.navigationDelegate = self
        webView = web
        // Rendering is more reliable when the web view is in a window; keep it off-screen.
        if let window = Self.keyWindow() {
            web.frame = CGRect(x: -10_000, y: 0, width: PDFConverter.pageRect.width, height: PDFConverter.pageRect.height)
            window.addSubview(web)
        }
        defer {
            web.removeFromSuperview()
            webView = nil
        }

        do {
            try await ResumeOnce<Void>.wait(timeout: Self.timeoutSeconds) { waiter in
                loadWaiter = waiter
                web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            }
        } catch {
            loadWaiter = nil
            web.stopLoading()
            throw error
        }
        // Give QuickLook-backed formats (docx, pages, xlsx…) a moment to lay out.
        try? await Task.sleep(nanoseconds: 700_000_000)

        if paginated {
            let data = PDFConverter.paginate(web.viewPrintFormatter())
            if let document = PDFDocument(data: data), document.pageCount > 0 { return data }
        }
        let tall = try await ResumeOnce<Data>.wait(timeout: Self.timeoutSeconds) { waiter in
            web.createPDF(configuration: WKPDFConfiguration()) { result in
                waiter.resume(result)
            }
        }
        return PDFConverter.cutIntoPages(tall, aspect: PDFConverter.pageRect.height / PDFConverter.pageRect.width)
    }

    private func finishLoad(_ error: Error?) {
        guard let waiter = loadWaiter else { return }
        loadWaiter = nil
        if let error { waiter.resume(.failure(error)) } else { waiter.resume(.success(())) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoad(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishLoad(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishLoad(error)
    }

    static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }
}

/// Paginates an attributed string into a Letter PDF with TextKit. The text is laid out in parts of about 100 pages:
/// a layout manager gets slower with every page it holds, so a whole 100,000-row CSV in one of them took many minutes.
/// Not tied to the main actor: run it in a background task.
enum TextPDFWriter {
    static func pdf(_ text: NSAttributedString, pageRect: CGRect, margin: CGFloat, partLength: Int = 120_000) -> Data {
        let body = pageRect.insetBy(dx: margin, dy: margin)
        let whole = text.string as NSString
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, pageRect, nil)
        var start = 0
        repeat {
            autoreleasepool {
                var end = min(whole.length, start + max(1, partLength))
                if end < whole.length { end = NSMaxRange(whole.paragraphRange(for: NSRange(location: end, length: 0))) }
                let part = text.attributedSubstring(from: NSRange(location: start, length: end - start))
                start += drawPart(part, isLast: end >= whole.length, body: body)
            }
        } while start < whole.length
        UIGraphicsEndPDFContext()
        return data as Data
    }

    /// Draws the pages of one part and returns how many characters are done. The last page of a part is usually not
    /// full, so unless the text ends there it is left for the next part.
    private static func drawPart(_ part: NSAttributedString, isLast: Bool, body: CGRect) -> Int {
        let storage = NSTextStorage(attributedString: part)
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = false
        storage.addLayoutManager(layout)
        let total = layout.numberOfGlyphs
        var done = 0
        while true {
            let container = NSTextContainer(size: body.size)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let range = layout.glyphRange(for: container)
            // Nothing fits on a page (e.g. one glyph taller than the page): stop instead of looping forever.
            guard range.length > 0 else {
                if done == 0 { UIGraphicsBeginPDFPage() }
                return part.length
            }
            let reachedEnd = NSMaxRange(range) >= total
            if reachedEnd && !isLast && done > 0 { return done }
            UIGraphicsBeginPDFPage()
            layout.drawBackground(forGlyphRange: range, at: body.origin)
            layout.drawGlyphs(forGlyphRange: range, at: body.origin)
            if reachedEnd { return part.length }
            done = NSMaxRange(layout.characterRange(forGlyphRange: range, actualGlyphRange: nil))
        }
    }
}

/// Hands a value that is only read, never mutated, to a background task.
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// A continuation resumed at most once, by whichever comes first: the callback or the timeout.
final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    private init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

    func resume(_ result: Result<T, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }

    /// Runs `start` on the main actor; `start` must arrange for `resume` to be called.
    /// Throws `ConvertError.timedOut` if that has not happened after `timeout` seconds, so a stuck callback fails
    /// instead of hanging forever.
    @MainActor
    static func wait(timeout: Double, _ start: (ResumeOnce<T>) -> Void) async throws -> T {
        var timer: Task<Void, Never>?
        defer { timer?.cancel() }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            let once = ResumeOnce(continuation)
            timer = Task {
                do { try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000)) } catch { return }
                once.resume(.failure(ConvertError.timedOut))
            }
            start(once)
        }
    }
}
