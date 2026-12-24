import XCTest
import PDFKit
import SwiftUI
import UIKit
@testable import DocReader

/// Big-file stress tests: every operation the app runs on a document (import, kind detection, size, open, thumbnail,
/// search, reader-mode parsing, highlighting, read aloud, convert to PDF and back into the library) on large inputs:
/// a 300-page PDF, 20 MB of text and Markdown, a 100,000-row CSV, a long HTML table, a large RTF, a 6 MP photo and
/// a 2,000-item library. Each run prints a "LARGE:" line with time and peak memory, and fails if memory grows past
/// `limitMB` (an iPhone kills apps at roughly 1.5–3 GB, so this leaves a wide safety margin).
final class LargeFileTests: XCTestCase {

    private let limitMB = 700
    private static var bigPDF: URL?
    static let pages = 300

    // MARK: Memory sampling

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    private final class Sampler {
        private let lock = NSLock()
        private var running = true
        private var peakMB = 0
        let baseMB = LargeFileTests.footprintMB()

        init() {
            Thread.detachNewThread { [self] in
                while true {
                    let now = LargeFileTests.footprintMB()
                    lock.lock()
                    peakMB = max(peakMB, now)
                    let go = running
                    lock.unlock()
                    if !go { return }
                    usleep(15_000)
                }
            }
        }

        func stop() -> Int {
            let now = LargeFileTests.footprintMB()
            lock.lock(); running = false; peakMB = max(peakMB, now); let p = peakMB; lock.unlock()
            return max(0, p - baseMB)
        }
    }

    private func check(_ name: String, _ sampler: Sampler, _ start: Date, _ detail: String) {
        let grew = sampler.stop()
        let secs = Date().timeIntervalSince(start)
        print(String(format: "LARGE: %@ | %.1fs | +%d MB peak | %@", name, secs, grew, detail))
        XCTAssertLessThan(grew, limitMB, "\(name) used +\(grew) MB")
    }

    private func track<T>(_ name: String, _ body: () throws -> T, detail: (T) -> String) rethrows -> T {
        let s = Sampler(), t = Date()
        let r = try autoreleasepool { try body() }
        check(name, s, t, detail(r))
        return r
    }

    private func trackAsync<T>(_ name: String, _ body: () async throws -> T, detail: (T) -> String) async rethrows -> T {
        let s = Sampler(), t = Date()
        let r = try await body()
        check(name, s, t, detail(r))
        return r
    }

    override func setUp() {
        super.setUp()
        // Used when the run enables test timeouts (xcodebuild -test-timeouts-enabled YES): a stuck test fails
        // after 10 minutes instead of eating the whole CI job.
        executionTimeAllowance = 600
    }

    /// PDFConverter.convert that fails after `timeout` seconds instead of hanging the run (the 100k-row CSV once
    /// ran for 55 minutes until the CI job was killed, and none of the tests after it ran).
    @MainActor
    private func convert(_ url: URL, _ kind: DocKind, timeout: Double = 240) async throws -> Data {
        try await ResumeOnce<Data>.wait(timeout: timeout) { once in
            Task { @MainActor in
                do { once.resume(.success(try await PDFConverter.convert(url: url, kind: kind))) } catch { once.resume(.failure(error)) }
            }
        }
    }

    // MARK: Inputs

    private static func noisyImage(_ w: Int, _ h: Int) -> UIImage {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        var seed: UInt32 = 12345
        for i in stride(from: 0, to: bytes.count, by: 4) {
            seed = seed &* 1_103_515_245 &+ 12345
            let v = UInt8(truncatingIfNeeded: seed >> 16)
            bytes[i] = v; bytes[i + 1] = v &+ 40; bytes[i + 2] = v &+ 90; bytes[i + 3] = 255
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: cg)
    }

    static let paragraph = "The quarterly report covers revenue, costs and the plan for next year. Each section lists the numbers, "
        + "the reasons behind them and what the team will change. Customers asked for faster delivery and clearer invoices. "

    /// A unique word put only in the last paragraph of each generated text, to prove nothing at the end was lost.
    static let marker = "zebracrossing"

    /// A 300-page Letter PDF: real selectable text plus a photo on every page (~what a scanned report with text looks like).
    private static func largePDF() throws -> URL {
        if let u = bigPDF, FileManager.default.fileExists(atPath: u.path) { return u }
        let photo = UIImage(data: noisyImage(900, 600).jpegData(compressionQuality: 0.8)!)!
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.black]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("docreader-large-\(pages).pdf")
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { ctx in
            for i in 0..<pages {
                autoreleasepool {
                    ctx.beginPage()
                    ("Page \(i + 1)" as NSString).draw(at: CGPoint(x: 54, y: 40), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20)])
                    (String(repeating: paragraph, count: 6) as NSString)
                        .draw(in: CGRect(x: 54, y: 80, width: 504, height: 330), withAttributes: attrs)
                    photo.draw(in: CGRect(x: 54, y: 420, width: 504, height: 336))
                }
            }
        }
        bigPDF = url
        return url
    }

    /// `count` plain paragraphs separated by blank lines, then one last paragraph with `marker`.
    private static func plainText(paragraphs count: Int) -> String {
        var s = ""
        s.reserveCapacity(count * (paragraph.utf8.count + 20))
        for i in 0..<count {
            s += "Paragraph \(i + 1). "
            s += paragraph
            s += "\n\n"
        }
        s += "The last paragraph mentions a \(marker)."
        return s
    }

    /// One Markdown chapter: heading, body with inline syntax, two bullets, a quote and a code block (6 paragraphs).
    private static func markdownSection(_ i: Int) -> String {
        "## Chapter \(i)\n\n"
            + "The **quarterly** report for chapter \(i) covers *revenue* and [the plan](https://example.com/\(i)). "
            + paragraph + paragraph + "\n\n"
            + "- first point of \(i)\n- second point with `code`\n\n"
            + "> A quoted line from chapter \(i)\n\n"
            + "```\nlet chapter = \(i)\n```\n\n"
    }

    /// Markdown of at least `bytes` bytes; returns the text and the number of chapters.
    private static func markdown(bytes: Int) -> (text: String, sections: Int) {
        var s = ""
        s.reserveCapacity(bytes + 1_000)
        var n = 0
        while s.utf8.count < bytes {
            n += 1
            s += markdownSection(n)
        }
        s += "Closing words with a \(marker)."
        return (s, n)
    }

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("docreader-large-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    private func write(_ text: String, _ name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func fileSize(_ url: URL) -> Int64 {
        Int64((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
    }

    private func fileMB(_ url: URL) -> String {
        String(format: "%.1f MB", Double(fileSize(url)) / 1_048_576)
    }

    private func mb(_ data: Data) -> String {
        String(format: "%.1f MB", Double(data.count) / 1_048_576)
    }

    private func pageCount(_ data: Data) -> Int { PDFDocument(data: data)?.pageCount ?? 0 }

    // MARK: Large PDF

    func testLargePDFIsBuilt() throws {
        let url = try Self.largePDF()
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, Self.pages)
        print("LARGE: input PDF | \(Self.pages) pages | \(fileMB(url))")
    }

    @MainActor
    func testLargePDFImportOpenThumbnailSearchAndReadAloud() throws {
        let src = try Self.largePDF()
        let dir = try tempDir()
        let store = LibraryStore(directory: dir, arguments: [])

        let item = try XCTUnwrap(track("import 300-page PDF", { store.importFile(at: src) }, detail: { _ in fileMB(src) }))
        XCTAssertEqual(item.kind, .pdf)
        XCTAssertEqual(item.size, fileSize(src))
        XCTAssertEqual(store.totalBytes, item.size)
        XCTAssertEqual(LibraryStore.byteSize(at: store.url(for: item)), item.size)
        let url = store.url(for: item)

        let doc = try XCTUnwrap(track("open PDF", { PDFDocument(url: url) }, detail: { "\($0?.pageCount ?? 0) pages" }))
        XCTAssertEqual(doc.pageCount, Self.pages)

        // The library and convert sheet only ever render page 1 as a thumbnail.
        let thumb = track("first-page thumbnail", {
            PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox)
        }, detail: { "\(Int($0?.size.width ?? 0))×\(Int($0?.size.height ?? 0))" })
        XCTAssertNotNil(thumb)

        let last = track("search \"Page 300\"", { doc.findString("Page 300", withOptions: [.caseInsensitive, .diacriticInsensitive]) },
                         detail: { "\($0.count) hits" })
        XCTAssertEqual(last.count, 1)
        XCTAssertEqual(last.first?.pages.first.map { doc.index(for: $0) }, Self.pages - 1)

        let common = track("search \"revenue\" (every page)", {
            doc.findString("revenue", withOptions: [.caseInsensitive, .diacriticInsensitive])
        }, detail: { "\($0.count) hits" })
        XCTAssertGreaterThanOrEqual(common.count, Self.pages)

        // Read aloud from page 270, like PDFReaderView.startSpeech: at most 40 pages, sentence by sentence.
        let start = 270
        let segments = track("read aloud segments (pages 271–300)", {
            SpeechSettings.segments(units: (start..<min(doc.pageCount, start + 40)).map { (unit: $0, text: doc.page(at: $0)?.string ?? "") })
        }, detail: { "\($0.count) sentences" })
        XCTAssertGreaterThan(segments.count, 30 * 6)
        XCTAssertTrue(segments.allSatisfy { (start..<Self.pages).contains($0.unit) })
        let sentence = try XCTUnwrap(segments.last)
        XCTAssertNotNil(doc.page(at: sentence.unit)?.selection(for: sentence.range), "speech highlight maps back onto the page")

        // Position, bookmark and "last read" survive a relaunch; storage counts the big file.
        let state = try XCTUnwrap(store.item(item.id))
        XCTAssertEqual(state.kind.viewer, .pdf)
        store.savePosition(item.id, ReadingPosition(index: 299, total: Self.pages))
        store.addBookmark(item.id, label: "End", at: ReadingPosition(index: 299, total: Self.pages))
        store.markOpened(item.id)
        let reopened = LibraryStore(directory: dir, arguments: [])
        XCTAssertEqual(reopened.item(item.id)?.position?.index, 299)
        XCTAssertEqual(reopened.item(item.id)?.bookmarks.first?.label, "End")
        XCTAssertEqual(LibraryLogic.breakdown(reopened.items).first?.bytes, item.size)

        reopened.delete(item.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testLargePDFConvertPassesThrough() async throws {
        let url = try Self.largePDF()
        let data = try await trackAsync("PDF→PDF (300 pages)", { try await self.convert(url, .pdf) },
                                        detail: { mb($0) })
        XCTAssertEqual(pageCount(data), Self.pages)
    }

    // MARK: 20 MB text and Markdown (reader mode)

    @MainActor
    func testTwentyMBTextInReaderMode() throws {
        let dir = try tempDir()
        let count = 90_000 // ~20 MB
        let src = try write(Self.plainText(paragraphs: count), "Big log.txt", in: dir)
        XCTAssertGreaterThan(fileSize(src), 19_000_000)
        XCTAssertEqual(DocKind.detect(url: src), .text)

        let store = LibraryStore(directory: dir.appendingPathComponent("lib"), arguments: [])
        let item = try XCTUnwrap(track("import 20 MB .txt", { store.importFile(at: src) }, detail: { _ in fileMB(src) }))
        XCTAssertEqual(item.kind, .text)
        XCTAssertEqual(item.size, fileSize(src))
        XCTAssertEqual(item.kind.viewer, .reader)
        let url = store.url(for: item)

        // TextReaderView.load: decode, then split into paragraphs.
        let paragraphs = try track("20 MB .txt → reader paragraphs", {
            ReaderParser.paragraphs(from: try TextLoader.load(url), markdown: false)
        }, detail: { "\($0.count) paragraphs" })
        XCTAssertEqual(paragraphs.count, count + 1)
        XCTAssertEqual(paragraphs.first?.text, "Paragraph 1. " + Self.paragraph.trimmingCharacters(in: .whitespaces))
        XCTAssertEqual(paragraphs.last?.text, "The last paragraph mentions a \(Self.marker).")
        XCTAssertEqual(paragraphs.last?.id, count)
        XCTAssertTrue(paragraphs.allSatisfy { $0.style == .body })

        searchHighlightAndSpeak(paragraphs, label: "20 MB .txt")
    }

    @MainActor
    func testTwentyMBMarkdownInReaderMode() throws {
        let dir = try tempDir()
        let md = Self.markdown(bytes: 20_000_000)
        let src = try write(md.text, "Big notes.md", in: dir)
        XCTAssertEqual(DocKind.detect(url: src), .markdown)

        let store = LibraryStore(directory: dir.appendingPathComponent("lib"), arguments: [])
        let item = try XCTUnwrap(track("import 20 MB .md", { store.importFile(at: src) }, detail: { _ in fileMB(src) }))
        XCTAssertEqual(item.kind, .markdown)
        let url = store.url(for: item)

        let paragraphs = try track("20 MB .md → reader paragraphs", {
            ReaderParser.paragraphs(from: try TextLoader.load(url), markdown: true)
        }, detail: { "\($0.count) paragraphs from \(md.sections) chapters" })
        XCTAssertEqual(paragraphs.count, md.sections * 6 + 1)
        XCTAssertEqual(paragraphs[0].text, "Chapter 1")
        XCTAssertEqual(paragraphs[0].style, .heading(2))
        XCTAssertTrue(paragraphs[1].text.hasPrefix("The quarterly report for chapter 1 covers revenue and the plan."))
        XCTAssertEqual(paragraphs[2].style, .bullet("•"))
        XCTAssertEqual(paragraphs[3].text, "second point with code")
        XCTAssertEqual(paragraphs[4].style, .quote)
        XCTAssertEqual(paragraphs[5].style, .code)
        XCTAssertEqual(paragraphs[5].text, "let chapter = 1")
        XCTAssertEqual(paragraphs.last?.text, "Closing words with a \(Self.marker).")
        XCTAssertFalse(paragraphs.contains { $0.text.contains("**") || $0.text.contains("https://") }, "Markdown syntax is stripped")

        // Convert to PDF builds the styled attributed string from these paragraphs.
        let attributed = track("20 MB .md → styled attributed string", { PDFConverter.markdownAttributed(paragraphs) },
                               detail: { "\($0.length) chars" })
        XCTAssertTrue(attributed.string.hasSuffix("\(Self.marker).\n"))

        searchHighlightAndSpeak(paragraphs, label: "20 MB .md")
    }

    /// Search, highlight and read aloud exactly as TextReaderView does.
    private func searchHighlightAndSpeak(_ paragraphs: [ReaderParagraph], label: String) {
        let texts = paragraphs.map(\.text)
        let rare = track("\(label): search rare word", { TextSearch.hits(for: Self.marker, in: texts) }, detail: { "\($0.count) hits" })
        XCTAssertEqual(rare.map(\.paragraph), [paragraphs.count - 1])
        XCTAssertTrue(rare.first?.snippet.contains(Self.marker) == true)

        let common = track("\(label): search common word", { TextSearch.hits(for: "revenue", in: texts) }, detail: { "\($0.count) hits" })
        XCTAssertEqual(common.count, 500, "hits stop at the 500 limit")
        XCTAssertEqual(common.map(\.id), Array(0..<500))

        let missing = track("\(label): search with no match", { TextSearch.hits(for: "nowhere-to-be-found", in: texts) },
                            detail: { "\($0.count) hits" })
        XCTAssertTrue(missing.isEmpty)

        // The visible paragraph with search and speech marks.
        let p = paragraphs[1]
        let ranges = TextSearch.ranges(of: "the", in: p.text)
        XCTAssertFalse(ranges.isEmpty)
        let highlighted = Highlighter.attributed(p.text, ranges.map { ($0, Theme.searchHighlight) })
        XCTAssertEqual(String(highlighted.characters), p.text)

        // Read aloud from the middle, capped like TextReaderView.startSpeech (300 paragraphs).
        let from = paragraphs.count / 2
        let segments = track("\(label): read aloud segments", {
            SpeechSettings.segments(units: paragraphs.dropFirst(from).prefix(300).map { (unit: $0.id, text: $0.text) })
        }, detail: { "\($0.count) sentences" })
        XCTAssertGreaterThan(segments.count, 300)
        XCTAssertTrue(segments.allSatisfy { (from..<(from + 300)).contains($0.unit) })
    }

    // MARK: Text, Markdown, CSV, RTF, HTML, image → PDF, and the PDF back into the library

    @MainActor
    func testLargeTextToPDFAndBackIntoLibrary() async throws {
        let dir = try tempDir()
        let src = try write(Self.plainText(paragraphs: 9_000), "Long notes.txt", in: dir) // ~2 MB
        let data = try await trackAsync("2 MB .txt→PDF", { try await self.convert(src, .text) },
                                        detail: { "\(pageCount($0)) pages, \(mb($0))" })
        try verifyConvertedPDF(data, minPages: 300, label: ".txt", dir: dir)
    }

    @MainActor
    func testLargeMarkdownToPDF() async throws {
        let dir = try tempDir()
        let md = Self.markdown(bytes: 2_000_000)
        let src = try write(md.text, "Long notes.md", in: dir)
        let data = try await trackAsync("2 MB .md→PDF", { try await self.convert(src, .markdown) },
                                        detail: { "\(pageCount($0)) pages, \(mb($0))" })
        try verifyConvertedPDF(data, minPages: 300, label: ".md", dir: dir)
        let doc = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertFalse(doc.page(at: 0)?.string?.contains("**") ?? true, "Markdown syntax does not reach the PDF")
    }

    @MainActor
    func testHundredThousandRowCSV() async throws {
        let dir = try tempDir()
        var csv = "id,item,qty\n"
        csv.reserveCapacity(2_400_000)
        for i in 1...100_000 { csv += "\(i),Item \(i),\(i % 97)\n" }
        csv += "100001,\(Self.marker),1\n"
        let src = try write(csv, "Inventory.csv", in: dir)
        XCTAssertEqual(DocKind.detect(url: src), .csv)

        let store = LibraryStore(directory: dir.appendingPathComponent("lib"), arguments: [])
        let item = try XCTUnwrap(track("import 100k-row .csv", { store.importFile(at: src) }, detail: { _ in fileMB(src) }))
        XCTAssertEqual(item.kind, .csv)
        XCTAssertEqual(item.size, fileSize(src))
        let url = store.url(for: item)

        let text = try track("load 100k-row .csv", { try TextLoader.load(url) }, detail: { "\($0.utf8.count) bytes" })
        XCTAssertEqual(text.utf8.count, csv.utf8.count)

        let data = try await trackAsync("100k-row .csv→PDF", { try await self.convert(url, .csv) },
                                        detail: { "\(pageCount($0)) pages, \(mb($0))" })
        try verifyConvertedPDF(data, minPages: 1_000, label: ".csv", dir: dir)
    }

    @MainActor
    func testLargeRTFInReaderModeAndToPDF() async throws {
        let dir = try tempDir()
        let count = 4_000
        let rich = NSMutableAttributedString()
        let bold: [NSAttributedString.Key: Any] = [.font: UIFont(name: "Georgia-Bold", size: 18) ?? UIFont.boldSystemFont(ofSize: 18)]
        let body: [NSAttributedString.Key: Any] = [.font: UIFont(name: "Georgia", size: 13) ?? UIFont.systemFont(ofSize: 13)]
        for i in 1...count {
            if i % 50 == 1 { rich.append(NSAttributedString(string: "Part \(i / 50 + 1)\n\n", attributes: bold)) }
            rich.append(NSAttributedString(string: "Paragraph \(i). " + Self.paragraph + "\n\n", attributes: body))
        }
        rich.append(NSAttributedString(string: "The end, with a \(Self.marker).", attributes: body))
        let rtf = try rich.data(from: NSRange(location: 0, length: rich.length),
                                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let src = dir.appendingPathComponent("Long story.rtf")
        try rtf.write(to: src)
        XCTAssertEqual(DocKind.detect(url: src), .rtf)

        let store = LibraryStore(directory: dir.appendingPathComponent("lib"), arguments: [])
        let item = try XCTUnwrap(track("import large .rtf", { store.importFile(at: src) }, detail: { _ in fileMB(src) }))
        XCTAssertEqual(item.kind.viewer, .reader)
        let url = store.url(for: item)

        // TextReaderView.load for RTF.
        let paragraphs = try track("large .rtf → reader paragraphs", {
            ReaderParser.paragraphs(from: try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                                 documentAttributes: nil).string, markdown: false)
        }, detail: { "\($0.count) paragraphs" })
        XCTAssertEqual(paragraphs.count, count + count / 50 + 1)
        XCTAssertEqual(paragraphs.first?.text, "Part 1")
        XCTAssertEqual(paragraphs.last?.text, "The end, with a \(Self.marker).")
        searchHighlightAndSpeak(paragraphs, label: "large .rtf")

        let data = try await trackAsync("large .rtf→PDF", { try await self.convert(url, .rtf) },
                                        detail: { "\(pageCount($0)) pages, \(mb($0))" })
        try verifyConvertedPDF(data, minPages: 150, label: ".rtf", dir: dir)
    }

    @MainActor
    func testLongHTMLToPDF() async throws {
        let dir = try tempDir()
        var rows = ""
        rows.reserveCapacity(400_000)
        for i in 1...5_000 { rows += "<tr><td>\(i)</td><td>Item \(i)</td><td>\(i * 3).00</td></tr>" }
        rows += "<tr><td>5001</td><td>\(Self.marker)</td><td>0</td></tr>"
        let src = try write("<html><body><h1>Big table</h1><table border=1>\(rows)</table></body></html>", "Table.html", in: dir)
        XCTAssertEqual(DocKind.detect(url: src), .html)
        XCTAssertEqual(DocKind.html.viewer, .web)

        let data = try await trackAsync("5,000-row .html→PDF", { try await self.convert(src, .html) },
                                        detail: { "\(pageCount($0)) pages, \(mb($0))" })
        let doc = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(doc.pageCount, 0)
        XCTAssertTrue(doc.string?.contains("Item 5000") == true, "the last rows of the table are in the PDF")
        XCTAssertTrue(doc.string?.contains(Self.marker) == true)
    }

    @MainActor
    func testLargePhotoToPDF() async throws {
        let dir = try tempDir()
        let src = dir.appendingPathComponent("Photo.jpg")
        try XCTUnwrap(Self.noisyImage(3000, 2000).jpegData(compressionQuality: 0.85)).write(to: src)
        XCTAssertEqual(DocKind.detect(url: src), .image)

        let store = LibraryStore(directory: dir.appendingPathComponent("lib"), arguments: [])
        let item = try XCTUnwrap(store.importFile(at: src))
        XCTAssertEqual(item.kind, .image)
        let data = try await trackAsync("6 MP photo→PDF", { try await self.convert(store.url(for: item), .image) },
                                        detail: { mb($0) })
        XCTAssertEqual(pageCount(data), 1)
        XCTAssertEqual(PDFDocument(data: data)?.page(at: 0)?.bounds(for: .mediaBox).size, PDFConverter.pageRect.size)
    }

    /// Vice versa: the converted PDF is saved into the library like ConvertView.save, opened in the PDF reader,
    /// searched to its last page and read aloud.
    @MainActor
    private func verifyConvertedPDF(_ data: Data, minPages: Int, label: String, dir: URL) throws {
        let pages = pageCount(data)
        XCTAssertGreaterThan(pages, minPages, "\(label): a big file should not collapse to a few pages")
        let store = LibraryStore(directory: dir.appendingPathComponent("converted-\(UUID().uuidString)"), arguments: [])
        let saved = try XCTUnwrap(track("\(label) PDF → library", { store.add(data: data, fileName: "Converted.pdf") },
                                        detail: { _ in mb(data) }))
        XCTAssertEqual(saved.kind, .pdf)
        XCTAssertEqual(saved.size, Int64(data.count))

        let doc = try XCTUnwrap(PDFDocument(url: store.url(for: saved)))
        XCTAssertEqual(doc.pageCount, pages)
        let hits = track("\(label) PDF: search last word", { doc.findString(Self.marker, withOptions: [.caseInsensitive]) },
                         detail: { "\($0.count) hits" })
        XCTAssertEqual(hits.count, 1, "\(label): the end of the file made it into the PDF")
        let lastPage = doc.pageCount - 1
        // A trailing newline can push one empty line onto an extra page.
        XCTAssertGreaterThanOrEqual(hits.first?.pages.first.map { doc.index(for: $0) } ?? -1, lastPage - 1)

        let start = max(0, doc.pageCount - 40)
        let segments = SpeechSettings.segments(units: (start..<doc.pageCount).map { (unit: $0, text: doc.page(at: $0)?.string ?? "") })
        XCTAssertFalse(segments.isEmpty)
        XCTAssertNotNil(PDFDocument(url: store.url(for: saved))?.page(at: 0)?.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox))
    }

    // MARK: 2,000-item library

    private static let kinds: [(DocKind, String)] = [
        (.pdf, "pdf"), (.word, "docx"), (.spreadsheet, "xlsx"), (.text, "txt"),
        (.markdown, "md"), (.csv, "csv"), (.html, "html"), (.rtf, "rtf"),
    ]

    func testTwoThousandItemLibrarySortSearchFilter() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let folder = UUID()
        let items: [DocItem] = (0..<2_000).map { i in
            let (kind, ext) = Self.kinds[i % Self.kinds.count]
            let title = i % 10 == 0 ? "Report \(i)" : "Document \(i)"
            return DocItem(fileName: "\(UUID().uuidString)/\(title).\(ext)", title: title, kind: kind, size: Int64(i * 1_000),
                           added: t0.addingTimeInterval(Double(i)), lastOpened: i % 3 == 0 ? t0.addingTimeInterval(Double(10_000 + i)) : nil,
                           isFavorite: i % 7 == 0, folderID: i % 4 == 0 ? folder : nil, tags: i % 5 == 0 ? [.red] : [])
        }

        for order in SortOrder.allCases {
            let sorted = track("2,000 items: sort by \(order.rawValue)", { LibraryLogic.apply(LibraryQuery(sort: order), to: items) },
                               detail: { "\($0.count) items" })
            XCTAssertEqual(sorted.count, 2_000)
            switch order {
            case .name:
                XCTAssertEqual(sorted.first?.title, "Document 1")
                XCTAssertEqual(sorted.last?.title, "Report 1990")
            case .size:
                XCTAssertEqual(sorted.first?.size, 1_999_000)
            case .recent:
                XCTAssertEqual(sorted.first?.title, "Document 1998")
            case .added:
                XCTAssertEqual(sorted.first?.title, "Document 1999")
            case .kind:
                XCTAssertEqual(sorted.first?.kind, .csv)
            }
        }

        // Typing a search one letter at a time recomputes the list on every keystroke.
        let typed = track("2,000 items: type a search", {
            ["r", "re", "rep", "repo", "repor", "report"].map { LibraryLogic.apply(LibraryQuery(search: $0), to: items).count }
        }, detail: { "\($0)" })
        XCTAssertEqual(typed.last, 200)

        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(search: "excel"), to: items).count, 250, "kind label")
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(search: "md"), to: items).count, 250, "extension")
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(search: "red"), to: items).count, 400, "tag name")
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(folderID: folder), to: items).count, 500)
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(tag: .red), to: items).count, 400)
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(scope: .favorites), to: items).count, 286)
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(scope: .recent), to: items).count, LibraryLogic.recentLimit)
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(folderID: folder, tag: .red, search: "report"), to: items).count, 100)
        XCTAssertEqual(LibraryLogic.continueReading(items)?.title, "Document 1998")

        let usage = track("2,000 items: storage breakdown", { LibraryLogic.breakdown(items) }, detail: { "\($0.count) kinds" })
        XCTAssertEqual(usage.count, Self.kinds.count)
        XCTAssertEqual(usage.reduce(0) { $0 + $1.count }, 2_000)
        XCTAssertEqual(usage.reduce(Int64(0)) { $0 + $1.bytes }, 1_999_000_000)
    }

    @MainActor
    func testTwoThousandItemLibraryStore() throws {
        let dir = try tempDir()
        let store = LibraryStore(directory: dir, arguments: [])
        let added = track("2,000 files into the library", {
            (0..<2_000).compactMap { i in
                autoreleasepool { store.add(data: Data("Item \(i)\n".utf8), fileName: "Doc \(i).\(Self.kinds[i % Self.kinds.count].1)") }
            }
        }, detail: { "\($0.count) items" })
        XCTAssertEqual(added.count, 2_000)
        XCTAssertEqual(store.totalBytes, added.reduce(Int64(0)) { $0 + $1.size })

        let reopened = track("reload 2,000-item library", { LibraryStore(directory: dir, arguments: []) }, detail: { "\($0.items.count) items" })
        XCTAssertEqual(reopened.items.count, 2_000)

        let folder = try XCTUnwrap(reopened.createFolder(named: "Work"))
        track("organize 100 items (folder, tag, favorite, rename)", {
            for item in added.prefix(100) {
                reopened.move(item.id, to: folder.id)
                reopened.toggleTag(.blue, on: item.id)
                reopened.toggleFavorite(item.id)
                reopened.rename(item.id, to: "Renamed \(item.title)")
            }
        }, detail: { _ in "400 changes" })
        XCTAssertEqual(reopened.count(in: folder.id), 100)
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(tag: .blue, search: "renamed"), to: reopened.items).count, 100)
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(scope: .favorites), to: reopened.items).count, 100)

        reopened.deleteFolder(folder.id)
        XCTAssertEqual(reopened.count(in: folder.id), 0)
        track("delete 100 items", { for item in added.suffix(100) { reopened.delete(item.id) } }, detail: { _ in "" })
        XCTAssertEqual(reopened.items.count, 1_900)
        XCTAssertEqual(LibraryStore(directory: dir, arguments: []).items.count, 1_900)
    }
}
