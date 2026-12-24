import XCTest
import PDFKit
@testable import Scanly

/// Big-file stress tests: every Scanly operation on large inputs (150 scanned 12 MP pages, a 300-page PDF with text
/// and a photo on every page). Each step prints a "LARGE:" line with time and peak memory, and fails if memory grows
/// past `limitMB` (an iPhone kills apps at roughly 1.5–3 GB, so this leaves a wide safety margin).
final class LargeFileTests: XCTestCase {

    private let limitMB = 700
    private static var bigPDF: URL?
    static let pages = 300
    static let scans = 150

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

    /// A 12 MP (3024×4032) decoded bitmap, the way the document camera hands each page over: paper, a coloured
    /// header, lines of text and a photo-like block.
    private static func scanBitmap(_ i: Int) -> UIImage {
        let size = CGSize(width: 3024, height: 4032)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(white: 0.96, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let tints: [UIColor] = [.systemBlue, .systemTeal, .systemOrange]
            tints[i % tints.count].setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: 360))
            let title = "SCAN \(i + 1)" as NSString
            title.draw(at: CGPoint(x: 160, y: 110), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 140), .foregroundColor: UIColor.white])
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 64), .foregroundColor: UIColor.darkGray]
            for line in 0..<24 {
                let text = "Line \(line + 1): the quarterly report covers revenue and costs" as NSString
                text.draw(at: CGPoint(x: 160, y: 460 + CGFloat(line) * 80), withAttributes: attrs)
            }
            for y in stride(from: 0, to: 1200, by: 12) {
                for x in stride(from: 0, to: 2700, by: 12) {
                    UIColor(hue: CGFloat((x * 7 + y * 13 + i * 40) % 360) / 360, saturation: 0.5, brightness: 0.85, alpha: 1).setFill()
                    ctx.fill(CGRect(x: 160 + x, y: 2500 + y, width: 12, height: 12))
                }
            }
        }
    }

    static let paragraph = "The quarterly report covers revenue, costs and the plan for next year. Each section lists the numbers, "
        + "the reasons behind them and what the team will change. Customers asked for faster delivery and clearer invoices. "

    /// A 300-page Letter PDF: real selectable text plus a photo on every page.
    private static func largePDF() throws -> URL {
        if let u = bigPDF, FileManager.default.fileExists(atPath: u.path) { return u }
        let photo = UIImage(data: noisyImage(900, 600).jpegData(compressionQuality: 0.8)!)!
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.black]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scanly-large-\(pages).pdf")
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
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("scanly-large-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    private static func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }

    private func fileMB(_ url: URL) -> String {
        Self.mb((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
    }

    private func text(_ doc: PDFDocument, _ index: Int) -> String { doc.page(at: index)?.string ?? "" }

    // MARK: Scan → PDF → library → page images → PDF

    @MainActor
    func testOneHundredFiftyScansToPDFSavedAndBack() throws {
        let bitmaps = (0..<3).map { Self.scanBitmap($0) }
        let jpegs = track("keep \(Self.scans) scans (12 MP) as JPEG", {
            PDFTools.jpegPages(count: Self.scans) { bitmaps[$0 % bitmaps.count] }
        }, detail: { "\($0.count) pages, \(Self.mb($0.reduce(0) { $0 + $1.count }))" })
        XCTAssertEqual(jpegs.count, Self.scans)
        XCTAssertEqual(UIImage(data: jpegs[0])?.size.width ?? 0, 3024, accuracy: 1, "scan pages keep full resolution")

        let pdf = track("\(Self.scans) scans→PDF", { PDFTools.pdf(fromImageData: jpegs) }, detail: { Self.mb($0.count) })
        XCTAssertEqual(PDFDocument(data: pdf)?.pageCount, Self.scans)

        let store = DocumentStore(directory: try tempDir())
        let saved = track("save \(Self.scans)-page scan to library", { store.save(pdf, name: DocumentStore.defaultScanName()) },
                          detail: { _ in "\(store.docs.first?.pageCount ?? 0) pages listed" })
        let url = try XCTUnwrap(saved)
        XCTAssertEqual(store.docs.count, 1)
        XCTAssertEqual(store.docs.first?.pageCount, Self.scans)

        // Vice versa: the saved scan back to page images (Compress re-renders every page as JPEG) and into a PDF again.
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let back = track("\(Self.scans)-page scan→page images→PDF", { PDFTools.compressed(doc, quality: .medium) },
                         detail: { "\(Self.mb($0.count)) (from \(Self.mb(pdf.count)))" })
        XCTAssertEqual(PDFDocument(data: back)?.pageCount, Self.scans)
        XCTAssertLessThan(back.count, pdf.count)
    }

    // MARK: Big PDF: pages

    func testLargePDFIsBuilt() throws {
        let url = try Self.largePDF()
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, Self.pages)
        print("LARGE: input PDF | \(Self.pages) pages | \(fileMB(url))")
    }

    func testLargePDFRotateReorderDeleteAndSave() throws {
        let url = try Self.largePDF()
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let n = doc.pageCount
        XCTAssertEqual(n, Self.pages)

        let thumbs = track("Pages grid thumbnails ×\(n)", { () -> Int in
            var made = 0
            for i in 0..<doc.pageCount {
                autoreleasepool {
                    if let page = doc.page(at: i), page.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox).size.width > 0 { made += 1 }
                }
            }
            return made
        }, detail: { "\($0) thumbnails" })
        XCTAssertEqual(thumbs, n)

        track("rotate all \(n) pages", { for i in 0..<n { PDFTools.rotate(doc, page: i) } }, detail: { _ in "90°" })
        track("reverse \(n) pages (move)", { for i in 0..<n { PDFTools.move(doc, from: n - 1, to: i) } },
              detail: { _ in "first page: \(self.text(doc, 0).prefix(8))" })
        track("delete every other page", { for i in stride(from: n - 1, through: 1, by: -2) { PDFTools.delete(doc, page: i) } },
              detail: { _ in "\(doc.pageCount) left" })
        XCTAssertEqual(doc.pageCount, n / 2)

        let data = try XCTUnwrap(track("save edited PDF", { doc.dataRepresentation() }, detail: { Self.mb($0?.count ?? 0) }))
        let reopened = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(reopened.pageCount, n / 2)
        XCTAssertTrue((0..<reopened.pageCount).allSatisfy { reopened.page(at: $0)?.rotation == 90 })
        XCTAssertTrue(text(reopened, 0).contains("Page \(n)"), "reversed: last page comes first")
        XCTAssertTrue(text(reopened, reopened.pageCount - 1).contains("Page 2"), "odd positions were deleted")
    }

    // MARK: Big PDF: merge / split

    func testMergeTwoLargePDFsThenSplitAndMergeBack() throws {
        let url = try Self.largePDF()
        let total = Self.pages * 2
        let merged = track("merge \(Self.pages)+\(Self.pages)", { PDFTools.merge([url, url].compactMap(PDFDocument.init(url:))) },
                           detail: { "\($0.pageCount) pages" })
        XCTAssertEqual(merged.pageCount, total)
        let mergedData = try XCTUnwrap(track("save merged (\(total) pages)", { merged.dataRepresentation() },
                                             detail: { Self.mb($0?.count ?? 0) }))
        let reopened = try XCTUnwrap(PDFDocument(data: mergedData))
        XCTAssertEqual(reopened.pageCount, total)

        // Split: extract both halves, plus every 10th page in reverse order.
        let halves = track("split \(total) → 2×\(Self.pages) (extract)", {
            [PDFTools.extract(reopened, pages: Array(0..<Self.pages)), PDFTools.extract(reopened, pages: Array(Self.pages..<total))]
        }, detail: { $0.map { "\($0.pageCount)" }.joined(separator: " + ") })
        XCTAssertEqual(halves.map(\.pageCount), [Self.pages, Self.pages])
        let picked = track("extract every 10th page reversed", { PDFTools.extract(reopened, pages: Array(stride(from: total - 1, through: 0, by: -10))) },
                           detail: { "\($0.pageCount) pages" })
        XCTAssertEqual(picked.pageCount, total / 10)
        XCTAssertTrue(text(picked, 0).contains("Page \(Self.pages)"))

        let halfData = track("save both halves", { halves.compactMap { $0.dataRepresentation() } },
                             detail: { $0.map { Self.mb($0.count) }.joined(separator: " + ") })
        XCTAssertEqual(halfData.count, 2)
        let back = track("merge halves back", { PDFTools.merge(halfData.compactMap(PDFDocument.init(data:))) },
                         detail: { "\($0.pageCount) pages" })
        XCTAssertEqual(back.pageCount, total)
        XCTAssertTrue(text(back, Self.pages).contains("Page 1"))
        XCTAssertTrue(text(back, total - 1).contains("Page \(Self.pages)"))
    }

    // MARK: Big PDF: text, signature, watermarked export

    func testLargePDFTextSignatureAndWatermarkedExport() throws {
        let url = try Self.largePDF()
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let strokes: [[CGPoint]] = [(0..<200).map { CGPoint(x: Double($0), y: 20 + 15 * sin(Double($0) / 9)) }]

        track("text + signature on \(doc.pageCount) pages", {
            for i in 0..<doc.pageCount {
                autoreleasepool {
                    guard let page = doc.page(at: i) else { return }
                    let b = page.bounds(for: .mediaBox)
                    PDFTools.addText("Approved \(i + 1)", to: page, at: CGRect(x: b.midX - 150, y: b.midY - 12, width: 300, height: 24))
                    PDFTools.addSignature(strokes: strokes, canvas: CGSize(width: 200, height: 40), to: page,
                                          in: CGRect(x: b.maxX - b.width * 0.42 - 24, y: b.minY + 40, width: b.width * 0.42, height: b.width * 0.16))
                }
            }
        }, detail: { _ in "2 annotations per page" })

        let signedData = try XCTUnwrap(track("save signed PDF", { doc.dataRepresentation() }, detail: { Self.mb($0?.count ?? 0) }))
        let signed = try XCTUnwrap(PDFDocument(data: signedData))
        XCTAssertEqual(signed.pageCount, Self.pages)
        let types = signed.page(at: Self.pages - 1)?.annotations.compactMap(\.type) ?? []
        XCTAssertTrue(types.contains("FreeText"), "\(types)")
        XCTAssertTrue(types.contains("Ink"), "\(types)")

        // Free-plan share: watermark on every page, written to a temp file like DocumentView.share().
        let marked = track("watermarked export", { PDFTools.watermarked(signed) }, detail: { "\($0.pageCount) pages" })
        let out = try tempDir().appendingPathComponent("export.pdf")
        let markedData = try XCTUnwrap(marked.dataRepresentation())
        try markedData.write(to: out)
        let exported = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(exported.pageCount, Self.pages)
        let contents = exported.page(at: Self.pages - 1)?.annotations.compactMap(\.contents) ?? []
        XCTAssertTrue(contents.contains(PDFTools.watermarkText), "\(contents)")
        XCTAssertTrue(doc.page(at: 0)?.annotations.allSatisfy { $0.contents != PDFTools.watermarkText } ?? false, "original untouched")
    }

    // MARK: Big PDF: compress, OCR

    func testLargePDFCompressAllQualities() throws {
        let url = try Self.largePDF()
        let doc = try XCTUnwrap(PDFDocument(url: url))
        for q in PDFTools.Quality.allCases {
            let data = track("compress \(q.rawValue)", { PDFTools.compressed(doc, quality: q) },
                             detail: { "\(Self.mb($0.count)) (from \(self.fileMB(url)))" })
            XCTAssertEqual(PDFDocument(data: data)?.pageCount, Self.pages)
        }
    }

    func testLargePDFTextAndOCR() async throws {
        let url = try Self.largePDF()
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let text = await trackAsync("read text of \(Self.pages) pages", { await PDFTools.recognizeText(doc) },
                                    detail: { "\($0.count) chars" })
        XCTAssertTrue(text.contains("Page \(Self.pages)"))

        // Scanned (image-only) pages need real OCR, which is slow: 20 pages turned into images by Compress.
        let first = PDFTools.extract(doc, pages: Array(0..<20))
        let scanned = try XCTUnwrap(PDFDocument(data: PDFTools.compressed(first, quality: .high)))
        XCTAssertEqual(scanned.pageCount, 20)
        XCTAssertTrue((scanned.page(at: 0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "no text layer left")
        let ocr = await trackAsync("OCR 20 scanned pages", { await PDFTools.recognizeText(scanned) },
                                   detail: { "\($0.count) chars" })
        XCTAssertTrue(ocr.lowercased().contains("quarterly"), String(ocr.prefix(200)))
        XCTAssertGreaterThanOrEqual(ocr.components(separatedBy: "\n\n").count, 15, "most pages gave text")
    }

    // MARK: Library with a big file

    @MainActor
    func testLargePDFImportOverwriteRenameDelete() throws {
        let src = try Self.largePDF()
        let store = DocumentStore(directory: try tempDir())
        let saved = try track("import \(Self.pages)-page PDF", { () throws -> URL? in
            store.save(try Data(contentsOf: src), name: src.deletingPathExtension().lastPathComponent)
        }, detail: { _ in self.fileMB(src) })
        let url = try XCTUnwrap(saved)
        XCTAssertEqual(store.docs.first?.pageCount, Self.pages)

        let doc = try XCTUnwrap(PDFDocument(url: url))
        PDFTools.delete(doc, page: 0)
        let edited = try XCTUnwrap(doc.dataRepresentation())
        track("overwrite with edited copy", { store.overwrite(url, with: edited) },
              detail: { _ in "\(store.docs.first?.pageCount ?? 0) pages" })
        XCTAssertEqual(store.docs.first?.pageCount, Self.pages - 1)

        let item = try XCTUnwrap(store.docs.first)
        store.rename(item, to: "Big report")
        XCTAssertEqual(store.docs.first?.name, "Big report")
        store.delete(try XCTUnwrap(store.docs.first))
        XCTAssertTrue(store.docs.isEmpty)
    }
}
