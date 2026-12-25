import XCTest
import PDFKit
@testable import PDFConverter

/// Big-file stress tests: every conversion, both directions, on large inputs (300-page PDF, 120 camera photos,
/// 1 MB of text, a long Word file). Each run prints a "LARGE:" line with time and peak memory, and fails if memory
/// grows past `limitMB` (an iPhone kills apps at roughly 1.5–3 GB, so this leaves a wide safety margin).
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

    /// A 300-page Letter PDF: real selectable text plus a photo on every page (~what a scanned report with text looks like).
    private static func largePDF() throws -> URL {
        if let u = bigPDF, FileManager.default.fileExists(atPath: u.path) { return u }
        let photo = UIImage(data: noisyImage(900, 600).jpegData(compressionQuality: 0.8)!)!
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.black]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("large-\(pages).pdf")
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

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("large-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    private func fileMB(_ url: URL) -> String {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return String(format: "%.1f MB", Double(size) / 1_048_576)
    }

    // MARK: PDF → other formats

    func testLargePDFIsBuilt() throws {
        let url = try Self.largePDF()
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, Self.pages)
        print("LARGE: input PDF | \(Self.pages) pages | \(fileMB(url))")
    }

    func testLargePDFToJPGAt300DPI() throws {
        let url = try Self.largePDF()
        let files = try track("PDF→JPG 300 DPI", { try ConvertEngine.pdfToImageFiles(url: url, dpi: 300, format: .jpg) },
                                detail: { "\($0.count) files" })
        defer { try? FileManager.default.removeItem(at: files[0].deletingLastPathComponent()) }
        XCTAssertEqual(files.count, Self.pages)
        let first = UIImage(contentsOfFile: files[0].path)
        XCTAssertEqual(first?.size.width ?? 0, 2550, accuracy: 2, "300 DPI Letter page is 2550 px wide")
    }

    func testLargePDFToPNGAt150DPI() throws {
        let url = try Self.largePDF()
        let files = try track("PDF→PNG 150 DPI", { try ConvertEngine.pdfToImageFiles(url: url, dpi: 150, format: .png) },
                                detail: { "\($0.count) files" })
        defer { try? FileManager.default.removeItem(at: files[0].deletingLastPathComponent()) }
        XCTAssertEqual(files.count, Self.pages)
    }

    @MainActor
    func testLargePDFImagesSavedToHistoryAndBackToPDF() throws {
        // PDF → images → history (files moved, not loaded), then the same images → PDF again (vice versa).
        let url = try Self.largePDF()
        let store = HistoryStore(directory: try tempDir(), arguments: [])
        let files = try ConvertEngine.pdfToImageFiles(url: url, dpi: 72, format: .jpg)
        let c = try track("PDF→JPG into history", {
            try store.add(kind: .pdfToImages, title: "Big", outputs: files.map { ConversionOutput(ext: "jpg", file: $0) })
        }, detail: { "\($0.files.count) saved" })
        XCTAssertEqual(c.files.count, Self.pages)
        let saved = store.urls(for: c)
        XCTAssertTrue(saved.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        let images = saved.compactMap { UIImage(contentsOfFile: $0.path) }
        let pdf = track("JPG×300→PDF", { ConvertEngine.imagesToPDF(images, pageSize: .letter, margin: 0, watermark: false) },
                          detail: { String(format: "%.1f MB", Double($0.count) / 1_048_576) })
        XCTAssertEqual(PDFDocument(data: pdf)?.pageCount, Self.pages)
    }

    func testLargePDFToLongImage() throws {
        let url = try Self.largePDF()
        let data = try track("PDF→long image", { try ConvertEngine.longImage(url: url) },
                               detail: { String(format: "%.1f MB", Double($0.count) / 1_048_576) })
        let img = UIImage(data: data)
        XCTAssertNotNil(img)
        XCTAssertLessThanOrEqual(img?.size.height ?? .infinity, 14_001)
    }

    @MainActor
    func testLargePDFToTextAndWordAndBack() async throws {
        let url = try Self.largePDF()
        let result = try await trackAsync("PDF→text", { try await ConvertEngine.extractText(url: url, ocr: false) },
                                            detail: { "\($0.pages.count) pages, \($0.joined.count) chars" })
        XCTAssertEqual(result.pages.count, Self.pages)
        XCTAssertTrue(result.joined.contains("Page 300"))

        let docx = track("text→Word (.docx)", { DocxWriter.document(pages: result.pages.map(DocxWriter.paragraphs(from:))) },
                           detail: { String(format: "%.1f MB", Double($0.count) / 1_048_576) })
        let docURL = try tempDir().appendingPathComponent("big.docx")
        try docx.write(to: docURL)

        // Vice versa: the big Word file back to PDF.
        let back = try await trackAsync("Word→PDF (300-page .docx)", {
            try await ConvertEngine.fileToPDF(docURL, paper: PageSize.letterSize)
        }, detail: { "\(ConvertEngine.pageCount(data: $0)) pages" })
        XCTAssertGreaterThan(ConvertEngine.pageCount(data: back), 50, "a 300-page Word file should not collapse to a few pages")
    }

    func testLargePDFOCRSample() async throws {
        // OCR is slow; run it on a 40-page scanned (image-only) PDF to check memory doesn't climb per page.
        let src = try Self.largePDF()
        let scanned = try ConvertEngine.compress(url: src, quality: .small) // image-only pages, no selectable text
        let doc = PDFDocument(data: scanned)!
        let few = PDFDocument()
        for i in 0..<40 { if let p = doc.page(at: i)?.copy() as? PDFPage { few.insert(p, at: few.pageCount) } }
        let url = try tempDir().appendingPathComponent("scan40.pdf")
        XCTAssertTrue(few.write(to: url))
        let r = try await trackAsync("PDF→text with OCR (40 scanned pages)", { try await ConvertEngine.extractText(url: url, ocr: true) },
                                       detail: { "\($0.ocrPages) OCR pages" })
        XCTAssertGreaterThan(r.ocrPages, 30)
    }

    // MARK: PDF tools

    func testLargePDFCompressAllQualities() throws {
        let url = try Self.largePDF()
        let original = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        for q in [CompressQuality.high, .medium, .small] {
            let data = try track("compress \(q.rawValue)", { try ConvertEngine.compress(url: url, quality: q) },
                                   detail: { String(format: "%.1f MB (from %.1f MB)", Double($0.count) / 1_048_576, Double(original) / 1_048_576) })
            XCTAssertEqual(ConvertEngine.pageCount(data: data), Self.pages)
        }
    }

    func testMergeTwoLargePDFs() throws {
        let url = try Self.largePDF()
        let data = try track("merge 300+300", { try ConvertEngine.merge(urls: [url, url]) },
                               detail: { "\(ConvertEngine.pageCount(data: $0)) pages" })
        XCTAssertEqual(ConvertEngine.pageCount(data: data), Self.pages * 2)
    }

    // MARK: Other formats → PDF

    func testOneHundredTwentyCameraPhotosToPDF() throws {
        // 12 MP camera photos as the picker hands them over (JPEG bytes), prepared one by one like the app does.
        let jpeg = Self.noisyImage(4032, 3024).jpegData(compressionQuality: 0.85)!
        let prepared = track("prepare 120 photos (12 MP)", {
            (0..<120).compactMap { _ in autoreleasepool { UIImage(data: jpeg).map { ConvertEngine.prepared($0) } } }
        }, detail: { "\($0.count) kept" })
        XCTAssertEqual(prepared.count, 120)
        XCTAssertEqual(max(prepared[0].size.width, prepared[0].size.height), 2400, accuracy: 1)

        for size in [PageSize.a4, .letter, .fit] {
            let pdf = track("120 photos→PDF \(size.rawValue)", {
                ConvertEngine.imagesToPDF(prepared, pageSize: size, margin: 18, watermark: true)
            }, detail: { String(format: "%.1f MB", Double($0.count) / 1_048_576) })
            XCTAssertEqual(PDFDocument(data: pdf)?.pageCount, 120)
        }
    }

    @MainActor
    func testOneMegabyteOfTextToPDF() throws {
        let body = String(repeating: Self.paragraph + "\n", count: 4_500) // ~1 MB
        let pdf = track("1 MB text→PDF", {
            ConvertEngine.textToPDF(ConvertEngine.note(title: "Long notes", body: body, fontSize: 11), paper: PageSize.a4Size)
        }, detail: { "\(ConvertEngine.pageCount(data: $0)) pages" })
        XCTAssertGreaterThan(ConvertEngine.pageCount(data: pdf), 200)
    }

    @MainActor
    func testLargeTxtAndHtmlFilesToPDF() async throws {
        let dir = try tempDir()
        let txt = dir.appendingPathComponent("log.txt")
        try String(repeating: "2026-12-22 10:00:00 INFO request served in 12 ms\n", count: 40_000).write(to: txt, atomically: true, encoding: .utf8)
        let a = try await trackAsync("2 MB .txt→PDF", { try await ConvertEngine.fileToPDF(txt, paper: PageSize.a4Size) },
                                       detail: { "\(ConvertEngine.pageCount(data: $0)) pages" })
        XCTAssertGreaterThan(ConvertEngine.pageCount(data: a), 200)

        var rows = ""
        for i in 0..<5_000 { rows += "<tr><td>\(i)</td><td>Item \(i)</td><td>\(i * 3).00</td></tr>" }
        let html = dir.appendingPathComponent("table.html")
        try "<html><body><h1>Big table</h1><table border=1>\(rows)</table></body></html>".write(to: html, atomically: true, encoding: .utf8)
        let b = try await trackAsync("5,000-row .html→PDF", { try await ConvertEngine.fileToPDF(html, paper: PageSize.letterSize) },
                                       detail: { "\(ConvertEngine.pageCount(data: $0)) pages" })
        XCTAssertGreaterThan(ConvertEngine.pageCount(data: b), 50)
    }
}
