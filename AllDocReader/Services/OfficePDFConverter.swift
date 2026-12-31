import Foundation
import PDFKit
import UIKit
import WebKit

enum OfficeConvertError: LocalizedError {
    case unreadable
    case emptyOutput
    case timedOut
    case rendererStopped

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Could not read file"
        case .emptyOutput: return "Conversion produced an empty file"
        case .timedOut: return "Timed out waiting for conversion"
        case .rendererStopped: return "The converter stopped. Please try again."
        }
    }
}

/// Turns a Word, Excel or PowerPoint file (new or old format) into a PDF on the device.
/// The file is loaded in an off-screen WKWebView, which renders Office files itself; `createPDF` captures the
/// rendered document as one tall page, which is then cut into pages.
@MainActor
enum OfficePDFConverter {
    static let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)

    /// - Parameter slideCount: for a presentation, the number of slides: the PDF then gets one page per slide.
    ///   - slideAspect: height / width of its slides.
    static func convert(url: URL, slideCount: Int? = nil, slideAspect: CGFloat = 0.75) async throws -> Data {
        let renderer = WebPDFRenderer()
        renderer.hasSheets = ["xlsx", "xls"].contains(url.pathExtension.lowercased())
        if slideCount != nil {
            renderer.question = SlideFrames.script(aspect: slideAspect)
        } else if !renderer.hasSheets {
            renderer.question = PageBreaks.script
        }
        let aspect: CGFloat = pageRect.height / pageRect.width
        if slideCount == nil { renderer.paperAspect = aspect }
        let tall = try await renderer.render(url: url)
        if renderer.isPaged { return tall }
        let boxes: String? = renderer.answer
        // Cutting the tall page into pages redraws every page: not on the main thread, the screen stays alive.
        let slides: Int = slideCount ?? 0
        let data: Data = await Task.detached(priority: .userInitiated) { () -> Data in
            if slides > 0 { return SlideFrames.cut(tall, found: boxes, count: slides, aspect: slideAspect) }
            return OfficePDFConverter.cutIntoPages(tall, aspect: aspect)
        }.value
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { throw OfficeConvertError.emptyOutput }
        return data
    }

    /// How many pages of `sliceHeight` are needed for `contentHeight` (ignoring a sliver under 2%).
    nonisolated static func sliceCount(contentHeight: CGFloat, sliceHeight: CGFloat) -> Int {
        guard sliceHeight > 0, contentHeight > 0 else { return 1 }
        return max(1, Int(((contentHeight - sliceHeight * 0.02) / sliceHeight).rounded(.up)))
    }

    /// WKWebView's `createPDF` gives one very tall page; this cuts it into pages with height = width x aspect, wherever
    /// that falls. For documents see `PageCutter`.
    nonisolated static func cutIntoPages(_ data: Data, aspect: CGFloat) -> Data {
        guard aspect > 0, let doc = PDFDocument(data: data), doc.pageCount > 0 else { return data }
        let out = PDFDocument()
        var sources: [PDFDocument] = [] // keep source documents alive while their pages are copied
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let rect = CGRect(x: 0, y: 0, width: box.width, height: box.width * aspect)
            let count = sliceCount(contentHeight: box.height, sliceHeight: rect.height)
            let part = slices(of: page, box: box, rect: rect, count: count)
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

    /// Cuts the tall page into `count` pages of the same height: one per slide of a presentation.
    nonisolated static func cutIntoEqualPages(_ data: Data, count: Int) -> Data {
        guard count > 0, let doc = PDFDocument(data: data), doc.pageCount == 1, let page = doc.page(at: 0) else {
            return cutIntoPages(data, aspect: 0.75)
        }
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return data }
        let rect = CGRect(x: 0, y: 0, width: box.width, height: box.height / CGFloat(count))
        return slices(of: page, box: box, rect: rect, count: count)
    }

    /// `count` pages of size `rect`, showing the page from its top downwards.
    nonisolated private static func slices(of page: PDFPage, box: CGRect, rect: CGRect, count: Int) -> Data {
        UIGraphicsPDFRenderer(bounds: rect).pdfData { ctx in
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
    }
}

/// Loads a local file in an off-screen WKWebView and turns the rendered result into a PDF.
@MainActor
final class WebPDFRenderer: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var loadWaiter: ResumeOnce<Void>?
    /// A script to run on the rendered page, and the text it returned.
    var question: String?
    private(set) var answer: String?
    /// A workbook: when it has several sheets, all of them are printed.
    var hasSheets = false
    /// Height / width of the paper: the tall page is divided into pages of this shape.
    var paperAspect: CGFloat?
    /// The result has its final pages already.
    private(set) var isPaged = false

    /// Longest wait for the page to load, and for WebKit to produce the PDF, before failing with `.timedOut`.
    static let timeoutSeconds: Double = 90
    /// The first try gives up sooner: a page that takes this long is nearly always a web process that never
    /// answered, and the second try gets a fresh one with the full time.
    static let firstTrySeconds: Double = 30

    /// Renders the file. When the system's web process stops in the middle (it does under memory pressure),
    /// or gives no answer, the file is rendered once more in a new one before the user is told.
    func render(url: URL) async throws -> Data {
        do {
            return try await renderOnce(url: url, timeout: Self.firstTrySeconds)
        } catch OfficeConvertError.rendererStopped {
            return try await renderOnce(url: url, timeout: Self.timeoutSeconds)
        } catch OfficeConvertError.timedOut {
            return try await renderOnce(url: url, timeout: Self.timeoutSeconds)
        }
    }

    private func renderOnce(url: URL, timeout: Double) async throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else { throw OfficeConvertError.unreadable }
        let config = WKWebViewConfiguration()
        // The tabs of a workbook are switched by the viewer's own script.
        config.defaultWebpagePreferences.allowsContentJavaScript = hasSheets
        let web = WKWebView(frame: OfficePDFConverter.pageRect, configuration: config)
        web.navigationDelegate = self
        // Off-screen and only a tool: VoiceOver and the UI tests must not walk into it.
        web.isAccessibilityElement = false
        web.accessibilityElementsHidden = true
        web.isUserInteractionEnabled = false
        webView = web
        // Rendering is more reliable when the web view is in a window; keep it off-screen.
        if let window = Self.keyWindow() {
            web.frame = CGRect(x: -10_000, y: 0, width: OfficePDFConverter.pageRect.width, height: OfficePDFConverter.pageRect.height)
            window.addSubview(web)
        }
        defer {
            web.removeFromSuperview()
            webView = nil
        }

        do {
            try await ResumeOnce<Void>.wait(timeout: timeout) { waiter in
                loadWaiter = waiter
                web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            }
        } catch {
            loadWaiter = nil
            web.stopLoading()
            throw error
        }
        // Give the Office renderer a moment to lay out.
        try? await Task.sleep(nanoseconds: 700_000_000)
        if hasSheets, let pages = try await SheetPrinter.pages(in: web, picture: { rect in
            try await self.picture(of: web, rect: rect, timeout: timeout)
        }) {
            isPaged = true
            return pages
        }
        if let question {
            answer = try? await ResumeOnce<String>.wait(timeout: 10) { waiter in
                web.evaluateJavaScript(question) { value, _ in
                    if let text = value as? String {
                        waiter.resume(.success(text))
                    } else {
                        waiter.resume(.failure(OfficeConvertError.emptyOutput))
                    }
                }
            }
        }

        let tall = try await picture(of: web, rect: nil, timeout: timeout)
        guard let paperAspect else { return tall }
        let breaks: [Double] = PageBreaks.places(answer)
        // Looking at and drawing the pages of a long document: not on the main thread, the screen stays alive.
        let plan: PageCutter.Plan? = await Task.detached(priority: .userInitiated) {
            PageCutter.plan(tall, aspect: paperAspect, breaks: breaks)
        }.value
        guard let plan else { return tall }
        // Each page is asked for on its own, so that it holds its own text only and not that of its neighbours.
        var pieces: [Data?] = []
        if plan.parts.count > 1 {
            for part in plan.parts {
                let rect: CGRect = PageCutter.rect(of: part, width: plan.paper.width)
                pieces.append(part.length > 0 ? try await picture(of: web, rect: rect, timeout: timeout) : nil)
            }
        }
        let parts: [Data?] = pieces
        isPaged = true
        return await Task.detached(priority: .userInitiated) { PageCutter.pages(plan, tall: tall, pieces: parts) }.value
    }

    /// The web page as a PDF of one page: all of it, or the part in `rect`.
    private func picture(of web: WKWebView, rect: CGRect?, timeout: Double) async throws -> Data {
        let configuration = WKPDFConfiguration()
        if let rect { configuration.rect = rect }
        return try await ResumeOnce<Data>.wait(timeout: timeout) { waiter in
            web.createPDF(configuration: configuration) { result in
                waiter.resume(result)
            }
        }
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

    /// The web process went away: without this the load would only end at the timeout.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoad(OfficeConvertError.rendererStopped)
    }

    static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }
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
    /// Throws `OfficeConvertError.timedOut` if that has not happened after `timeout` seconds.
    @MainActor
    static func wait(timeout: Double, _ start: (ResumeOnce<T>) -> Void) async throws -> T {
        var timer: Task<Void, Never>?
        defer { timer?.cancel() }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            let once = ResumeOnce(continuation)
            timer = Task {
                do { try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000)) } catch { return }
                once.resume(.failure(OfficeConvertError.timedOut))
            }
            start(once)
        }
    }
}

/// The on-device stand-in for the Android `ConversionApi` (which uploads to a conversion server).
enum ConversionTarget: String, Equatable {
    case pdf
    case docx

    var ext: String { rawValue }

    var mime: String {
        switch self {
        case .pdf: return "application/pdf"
        case .docx: return Docx.mime
        }
    }
}

enum ConversionResult {
    case success(URL)
    case failure(String)
}

@MainActor
enum ConversionEngine {
    /// Converts `url` and returns a file in the exports folder, or the reason it failed.
    static func convert(url: URL, displayName: String, target: ConversionTarget) async -> ConversionResult {
        do {
            let data: Data
            switch target {
            case .pdf: data = try await officeToPDF(url: url, displayName: displayName)
            case .docx: data = try await pdfToWord(url: url)
            }
            if data.isEmpty { return .failure("Conversion produced an empty file") }
            var base = PDFTools.baseName(displayName)
            if base.trimmingCharacters(in: .whitespaces).isEmpty { base = "converted" }
            let out = AppPaths.exportFile("\(base).\(target.ext)")
            try data.write(to: out, options: .atomic)
            return .success(out)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    /// Word, Excel or PowerPoint (new or old format) to PDF. A presentation gets one page per slide.
    static func officeToPDF(url: URL, displayName: String) async throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else { throw OfficeConvertError.unreadable }
        var slides: Int?
        var aspect: CGFloat = 0.75
        if DocFormat.fromName(displayName) == .pptx || DocFormat.fromName(url.lastPathComponent) == .pptx {
            if let data = try? Data(contentsOf: url), let content = try? PptxReader.read(data), !content.slides.isEmpty {
                slides = content.slides.count
                aspect = Pptx.slideAspect(data)
            } else {
                // An old .ppt: the web page is asked where its slides are.
                let renderer = WebPDFRenderer()
                renderer.question = SlideFrames.script(aspects: SlideFrames.usualAspects)
                let tall = try await renderer.render(url: url)
                let boxes: String? = renderer.answer
                return await Task.detached(priority: .userInitiated) { () -> Data in
                    SlideFrames.cutUnknownCount(tall, found: boxes)
                }.value
            }
        }
        return try await OfficePDFConverter.convert(url: url, slideCount: slides, slideAspect: aspect)
    }

    /// PDF to an editable Word file: the text of each page as paragraphs. A page without text is read with
    /// text recognition; if that finds nothing either, the page goes in as a picture.
    static func pdfToWord(url: URL) async throws -> Data {
        // Reading the text of many pages takes a while: off the main thread.
        let texts: [String] = try await Background.run { () throws -> [String] in
            let opened = try PDFOpen.document(url)
            var out: [String] = []
            for index in 0..<opened.pageCount {
                out.append((opened.page(at: index)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return out
        }
        let document = try PDFOpen.document(url)
        var items: [DocxBuilder.Item] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            if index > 0 { items.append(.pageBreak) }
            var text: String = index < texts.count ? texts[index] : ""
            var picture: UIImage?
            if text.isEmpty {
                let image = PDFOpen.image(of: page, width: 1600)
                picture = image
                text = (await ScanEngine.ocr(image)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if text.count >= 2 {
                for paragraph in paragraphs(from: text) { items.append(DocxBuilder.text(paragraph)) }
            } else if let picture, let jpeg = picture.jpegData(compressionQuality: 0.7) {
                let ratio: Double = picture.size.width > 0 ? Double(picture.size.height / picture.size.width) : 1.4
                let widthPt = 400.0
                items.append(.image(jpeg, ext: "jpeg", widthPt: widthPt, heightPt: min(max(widthPt * ratio, 40), 640)))
            }
        }
        return DocxBuilder.build(items)
    }

    /// Turns PDF page text (one line per visual line) into paragraphs:
    /// a blank line or a line ending in . ! ? : ends a paragraph; a trailing hyphen joins words.
    nonisolated static func paragraphs(from text: String) -> [String] {
        var result: [String] = []
        var current = ""
        func flush() {
            let t = current.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { result.append(t) }
            current = ""
        }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if current.isEmpty {
                current = line
            } else if current.hasSuffix("-") {
                current = String(current.dropLast()) + line
            } else {
                current += " " + line
            }
            if let last = line.last, ".!?:".contains(last) { flush() }
        }
        flush()
        return result
    }
}
