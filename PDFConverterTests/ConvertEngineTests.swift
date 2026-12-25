import XCTest
import PDFKit
@testable import PDFConverter

private func image(_ color: UIColor, _ w: CGFloat = 400, _ h: CGFloat = 600, text: String? = nil) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { ctx in
        color.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if let text {
            (text as NSString).draw(at: CGPoint(x: 20, y: 40), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 44), .foregroundColor: UIColor.black])
        }
    }
}

private func tempFile(_ data: Data, _ name: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdfconv-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent(name)
    try data.write(to: url)
    return url
}

private func pdfFile(pages: Int) throws -> URL {
    let data = ConvertEngine.imagesToPDF((0..<pages).map { _ in image(.white) }, pageSize: .letter, margin: 0, watermark: false)
    return try tempFile(data, "test.pdf")
}

final class ConvertEngineTests: XCTestCase {

    func testFitRect() {
        let r = ConvertEngine.fitRect(for: CGSize(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(r.width, 100, accuracy: 0.01)
        XCTAssertEqual(r.height, 50, accuracy: 0.01)
        XCTAssertEqual(r.midY, 50, accuracy: 0.01)
    }

    func testLayoutPortraitLandscapeAndFit() {
        let portrait = ConvertEngine.layout(imageSize: CGSize(width: 300, height: 400), pageSize: .a4, margin: 18)
        XCTAssertEqual(portrait.page.size, PageSize.a4Size)

        let landscape = ConvertEngine.layout(imageSize: CGSize(width: 800, height: 400), pageSize: .letter, margin: 0)
        XCTAssertEqual(landscape.page.width, 792, "landscape images get a landscape page")
        XCTAssertEqual(landscape.image.width, 792, accuracy: 0.01)

        let fit = ConvertEngine.layout(imageSize: CGSize(width: 2400, height: 1200), pageSize: .fit, margin: 10)
        XCTAssertEqual(fit.image.width, 1200, accuracy: 0.01, "long side capped at 1200 pt")
        XCTAssertEqual(fit.page.width, 1220, accuracy: 0.01)
        XCTAssertEqual(fit.page.height, 620, accuracy: 0.01)
    }

    func testEachPageKeepsItsOwnSize() throws {
        // Letter portrait, then a landscape image (auto-rotated page): every page keeps its own media box.
        let mixed = PDFDocument(data: ConvertEngine.imagesToPDF([image(.red, 400, 600), image(.blue, 800, 400)],
                                                                 pageSize: .letter, margin: 0, watermark: false))!
        XCTAssertEqual(mixed.pageCount, 2)
        XCTAssertEqual(mixed.page(at: 0)!.bounds(for: .mediaBox).size, PageSize.letterSize)
        XCTAssertEqual(mixed.page(at: 1)!.bounds(for: .mediaBox).width, 792, accuracy: 0.5)

        let a4 = PDFDocument(data: ConvertEngine.imagesToPDF([image(.white)], pageSize: .a4, margin: 0, watermark: false))!
        XCTAssertEqual(a4.page(at: 0)!.bounds(for: .mediaBox).width, 595.28, accuracy: 0.5)
    }

    func testImagesToPDFAndWatermark() throws {
        let plain = PDFDocument(data: ConvertEngine.imagesToPDF([image(.red), image(.blue)], pageSize: .a4, margin: 18, watermark: false))!
        XCTAssertEqual(plain.pageCount, 2)
        XCTAssertFalse((plain.string ?? "").contains(ConvertEngine.watermarkText))

        let marked = PDFDocument(data: ConvertEngine.imagesToPDF([image(.red)], pageSize: .a4, margin: 18, watermark: true))!
        XCTAssertTrue((marked.page(at: 0)?.string ?? "").contains("PDF Converter"), "free PDFs carry the watermark")
    }

    func testSourceKinds() {
        XCTAssertEqual(ConvertEngine.sourceKind(forExtension: "DOCX"), .office)
        XCTAssertEqual(ConvertEngine.sourceKind(forExtension: "pptx"), .office)
        XCTAssertEqual(ConvertEngine.sourceKind(forExtension: "pages"), .office)
        XCTAssertEqual(ConvertEngine.sourceKind(forExtension: "rtf"), .rtf)
        XCTAssertEqual(ConvertEngine.sourceKind(forExtension: "htm"), .html)
        XCTAssertEqual(ConvertEngine.sourceKind(forExtension: "txt"), .plainText)
        XCTAssertNil(ConvertEngine.sourceKind(forExtension: "exe"))
    }

    func testNormalizedWebURL() {
        XCTAssertEqual(ConvertEngine.normalizedWebURL("apple.com")?.absoluteString, "https://apple.com")
        XCTAssertEqual(ConvertEngine.normalizedWebURL("  https://example.com/a?b=1 ")?.absoluteString, "https://example.com/a?b=1")
        XCTAssertEqual(ConvertEngine.normalizedWebURL("HTTP://example.com/x")?.absoluteString, "https://example.com/x")
        XCTAssertNil(ConvertEngine.normalizedWebURL(""))
        XCTAssertNil(ConvertEngine.normalizedWebURL("not a url"))
        XCTAssertNil(ConvertEngine.normalizedWebURL("ftp://example.com"))
        XCTAssertNil(ConvertEngine.normalizedWebURL("localhost"))
    }

    func testSliceCount() {
        XCTAssertEqual(ConvertEngine.sliceCount(contentHeight: 800, sliceHeight: 800), 1)
        XCTAssertEqual(ConvertEngine.sliceCount(contentHeight: 801, sliceHeight: 800), 1, "a sliver is ignored")
        XCTAssertEqual(ConvertEngine.sliceCount(contentHeight: 1000, sliceHeight: 800), 2)
        XCTAssertEqual(ConvertEngine.sliceCount(contentHeight: 2400, sliceHeight: 800), 3)
        XCTAssertEqual(ConvertEngine.sliceCount(contentHeight: 0, sliceHeight: 800), 1)
    }

    func testPaginateCutsTallPage() throws {
        // One 612 x 2000 page, like WKWebView.createPDF output.
        let tall = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 2000)).pdfData { ctx in
            ctx.beginPage()
            ("Top line" as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
        }
        let data = ConvertEngine.paginate(tall, aspect: 792.0 / 612.0)
        let doc = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(doc.pageCount, 3)
        XCTAssertEqual(doc.page(at: 0)!.bounds(for: .mediaBox).height, 792, accuracy: 0.5)
    }

    func testPDFToImagesRespectsDPI() throws {
        let url = try pdfFile(pages: 2)
        let jpgs = try ConvertEngine.pdfToImages(url: url, dpi: 72, format: .jpg)
        XCTAssertEqual(jpgs.count, 2)
        let first = try XCTUnwrap(UIImage(data: jpgs[0]))
        XCTAssertEqual(first.size.width * first.scale, 612, accuracy: 1)

        let pngs = try ConvertEngine.pdfToImages(url: url, dpi: 150, format: .png)
        let png = try XCTUnwrap(UIImage(data: pngs[0]))
        XCTAssertEqual(png.size.width * png.scale, 1275, accuracy: 1)
        XCTAssertEqual(Array(pngs[0].prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testLongImageLayout() {
        let l = ConvertEngine.longImageLayout(pageSizes: [CGSize(width: 612, height: 792), CGSize(width: 612, height: 792)],
                                              width: 1080, maxHeight: 100_000)
        XCTAssertEqual(l.width, 1080)
        XCTAssertEqual(l.heights[0], 1397.6, accuracy: 0.1)

        let capped = ConvertEngine.longImageLayout(pageSizes: Array(repeating: CGSize(width: 100, height: 1000), count: 10),
                                                   width: 100, maxHeight: 5000)
        XCTAssertEqual(capped.heights.reduce(0, +), 5000, accuracy: 0.1)
        XCTAssertEqual(capped.width, 50, accuracy: 0.1)
    }

    func testLongDocumentsAreSplitIntoReadableStrips() {
        let letter = CGSize(width: 612, height: 792) // 1,398 px high at 1,080 px wide
        XCTAssertEqual(ConvertEngine.longImageParts(pageSizes: Array(repeating: letter, count: 12), width: 1080), [0..<12],
                       "a little narrower is still fine")
        let parts = ConvertEngine.longImageParts(pageSizes: Array(repeating: letter, count: 25), width: 1080)
        XCTAssertEqual(parts, [0..<10, 10..<20, 20..<25])
        let onePage = ConvertEngine.longImageParts(pageSizes: [CGSize(width: 100, height: 9_000)], width: 1080)
        XCTAssertEqual(onePage, [0..<1], "a single page is never cut")
    }

    func testLongImageFilesForALongPDF() throws {
        let files = try ConvertEngine.longImageFiles(url: try pdfFile(pages: 25))
        XCTAssertEqual(files.count, 3)
        let img = try XCTUnwrap(UIImage(contentsOfFile: files[0].path))
        XCTAssertEqual(img.size.width * img.scale, 1080, accuracy: 1)
    }

    func testHugePagesAreRenderedSmaller() throws {
        let poster = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 3000, height: 4000)).pdfData { $0.beginPage() }
        let page = try XCTUnwrap(PDFDocument(data: poster)?.page(at: 0))
        let img = ConvertEngine.renderPage(page, scale: 300.0 / 72)
        XCTAssertEqual(img.size.height * img.scale, ConvertEngine.maxPagePixels, accuracy: 1)
        XCTAssertEqual(img.size.width * img.scale, 6_000, accuracy: 1)
    }

    func testLockedPDFIsRefusedByName() throws {
        let doc = try XCTUnwrap(PDFDocument(url: try pdfFile(pages: 1)))
        let data = try XCTUnwrap(doc.dataRepresentation(options: [
            PDFDocumentWriteOption.userPasswordOption: "x", PDFDocumentWriteOption.ownerPasswordOption: "y",
        ]))
        let url = try tempFile(data, "bank.pdf")
        XCTAssertThrowsError(try ConvertEngine.merge(urls: [url])) { XCTAssertTrue($0.localizedDescription.contains("“bank.pdf” is locked")) }
        XCTAssertThrowsError(try ConvertEngine.compress(url: url, quality: .small))
        XCTAssertThrowsError(try ConvertEngine.longImageFiles(url: url))
        XCTAssertThrowsError(try ConvertEngine.pdfToImageFiles(url: url, dpi: 72, format: .jpg))
    }

    func testDecodeText() throws {
        XCTAssertEqual(ConvertEngine.decodeText(Data([0xEF, 0xBB, 0xBF]) + Data("hi".utf8)), "hi")
        XCTAssertEqual(ConvertEngine.decodeText(Data([0x63, 0x61, 0x66, 0xE9])), "café")
        XCTAssertEqual(ConvertEngine.decodeText(try XCTUnwrap("héllo".data(using: .utf16))), "héllo")
    }

    func testRedirectsDoNotFailAWebPage() {
        XCTAssertTrue(WebPDFRenderer.isRedirect(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        XCTAssertFalse(WebPDFRenderer.isRedirect(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)))
    }

    func testLongImageStacksPages() throws {
        let url = try pdfFile(pages: 3)
        let img = try XCTUnwrap(UIImage(data: try ConvertEngine.longImage(url: url, width: 300)))
        XCTAssertEqual(img.size.width * img.scale, 300, accuracy: 1)
        XCTAssertEqual(img.size.height * img.scale, 3 * 300 * 792 / 612, accuracy: 3)
    }

    func testExtractTextWithoutOCRCountsScannedPages() async throws {
        let url = try pdfFile(pages: 2) // image-only pages
        let r = try await ConvertEngine.extractText(url: url, ocr: false)
        XCTAssertFalse(r.hasText)
        XCTAssertEqual(r.scannedSkipped, 2)
        XCTAssertTrue(r.note.contains("2 scanned pages skipped"))
    }

    func testOCRReadsScannedPage() async throws {
        let data = ConvertEngine.imagesToPDF([image(.white, 1200, 600, text: "INVOICE 2048")], pageSize: .fit, margin: 0, watermark: false)
        let url = try tempFile(data, "scan.pdf")
        let r = try await ConvertEngine.extractText(url: url, ocr: true)
        XCTAssertTrue(r.joined.uppercased().contains("INVOICE"), "OCR returned: \(r.joined)")
        XCTAssertEqual(r.ocrPages, 1)
    }

    func testMergeAndCompress() throws {
        let a = try pdfFile(pages: 2), b = try pdfFile(pages: 3)
        let merged = try ConvertEngine.merge(urls: [a, b])
        XCTAssertEqual(PDFDocument(data: merged)?.pageCount, 5)

        let oneX = UIGraphicsImageRendererFormat()
        oneX.scale = 1
        let noisy = UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 2600), format: oneX).image { ctx in
            for y in stride(from: 0, to: 2600, by: 8) {
                for x in stride(from: 0, to: 2000, by: 8) {
                    UIColor(hue: CGFloat((x * 7 + y * 13) % 360) / 360, saturation: 0.6, brightness: 0.9, alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 8, height: 8))
                }
            }
        }
        let big = try tempFile(ConvertEngine.imagesToPDF([noisy, noisy], pageSize: .a4, margin: 0, watermark: false), "big.pdf")
        let small = try ConvertEngine.compress(url: big, quality: .small)
        XCTAssertEqual(PDFDocument(data: small)?.pageCount, 2)
        let original = try Data(contentsOf: big)
        XCTAssertLessThan(small.count, original.count)
    }

    func testBadPDFThrows() throws {
        let junk = try tempFile(Data("not a pdf".utf8), "junk.pdf")
        XCTAssertThrowsError(try ConvertEngine.pdfToImages(url: junk, dpi: 72, format: .jpg))
        XCTAssertThrowsError(try ConvertEngine.merge(urls: [junk]))
    }
}

@MainActor
final class HistoryStoreTests: XCTestCase {

    func testSafeNameAndFileNames() {
        XCTAssertEqual(HistoryStore.safeName("a/b:c"), "a-b-c")
        XCTAssertEqual(HistoryStore.safeName("  Report.PDF "), "Report")
        XCTAssertEqual(HistoryStore.safeName("notes.docx"), "notes")
        XCTAssertEqual(HistoryStore.safeName(".hidden"), "hidden")
        XCTAssertEqual(HistoryStore.safeName("   "), "Converted")
        XCTAssertEqual(HistoryStore.safeName(String(repeating: "x", count: 200)).count, 80)
        XCTAssertLessThanOrEqual(HistoryStore.safeName(String(repeating: "हि", count: 100)).utf8.count, 200)
        XCTAssertEqual(HistoryStore.fileNames(base: "Doc", exts: ["pdf"]), ["Doc.pdf"])
        XCTAssertEqual(HistoryStore.fileNames(base: "Doc", exts: ["jpg", "jpg"]), ["Doc 1.jpg", "Doc 2.jpg"])
        XCTAssertTrue(HistoryStore.defaultName("Scan", date: Date(timeIntervalSince1970: 0)).hasPrefix("Scan 1970-01-01"))
    }

    func testAddRenameDeletePersist() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)")
        let store = HistoryStore(directory: dir, arguments: [])
        XCTAssertTrue(store.items.isEmpty)

        let pdf = ConvertEngine.imagesToPDF([image(.white)], pageSize: .a4, margin: 0, watermark: false)
        let a = try store.add(kind: .photosToPDF, title: "Trip", outputs: [ConversionOutput(ext: "pdf", data: pdf)])
        let b = try store.add(kind: .pdfToImages, title: "Pages", outputs: [
            ConversionOutput(ext: "jpg", data: Data([1])), ConversionOutput(ext: "jpg", data: Data([2])),
        ], note: "2 JPG")
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.urls(for: b).map(\.lastPathComponent), ["Pages 1.jpg", "Pages 2.jpg"])
        XCTAssertEqual(store.recentPDFs.count, 1)
        XCTAssertGreaterThan(store.bytes(for: a), 0)

        store.rename(b, to: "Receipt")
        let renamed = try XCTUnwrap(store.item(b.id))
        XCTAssertEqual(renamed.title, "Receipt")
        XCTAssertEqual(renamed.files, ["Receipt 1.jpg", "Receipt 2.jpg"])
        XCTAssertTrue(store.urls(for: renamed).allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        // A new store reads the same index.
        let reopened = HistoryStore(directory: dir, arguments: [])
        XCTAssertEqual(reopened.items.map(\.title).sorted(), ["Receipt", "Trip"])
        XCTAssertEqual(reopened.item(b.id)?.note, "2 JPG")

        reopened.delete(a)
        XCTAssertNil(reopened.item(a.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.folder(for: a).path))
        XCTAssertEqual(HistoryStore(directory: dir, arguments: []).items.count, 1)
    }

    func testAddRejectsEmptyOutputs() {
        let store = HistoryStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("h-\(UUID().uuidString)"), arguments: [])
        XCTAssertThrowsError(try store.add(kind: .textToPDF, title: "x", outputs: []))
    }

    func testSampleDataSeedsFourItems() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("seed-\(UUID().uuidString)")
        let store = HistoryStore(directory: dir, arguments: ["-sampleData"])
        XCTAssertEqual(store.items.count, 4)
        XCTAssertEqual(store.items.first?.title, "Project Proposal", "newest first")
        XCTAssertEqual(store.recentPDFs.count, 2)
    }
}

@MainActor
final class BatchTests: XCTestCase {

    private func item(_ url: URL) -> Conversion {
        Conversion(id: UUID(), title: url.lastPathComponent, kind: .mergePDF, date: Date(), files: [], note: nil)
    }

    func testOneBadFileDoesNotStopTheBatch() async throws {
        let progress = JobProgress()
        let urls = ["a.pdf", "bad.pdf", "c.pdf"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        progress.begin(urls.count)
        let done = try await progress.each(urls) { url in
            if url.lastPathComponent == "bad.pdf" { throw ConvertError.unreadable("bad.pdf") }
            return self.item(url)
        }
        XCTAssertEqual(done.map(\.title), ["a.pdf", "c.pdf"])
        XCTAssertEqual(progress.problem, "1 not converted: bad.pdf")
        XCTAssertEqual(progress.done, 3)
    }

    func testASingleBadFileGivesItsError() async {
        do {
            _ = try await JobProgress().each([URL(fileURLWithPath: "/tmp/bad.pdf")]) { _ in throw ConvertError.locked("bad.pdf") }
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("bad.pdf"))
        }
    }
}

/// UIKit print formatters must run on the main thread.
@MainActor
final class PrintFormatterTests: XCTestCase {

    func testTextToPDFPaginates() {
        let body = Array(repeating: "The quick brown fox jumps over the lazy dog.", count: 400).joined(separator: " ")
        let data = ConvertEngine.textToPDF(ConvertEngine.note(title: "Long Note", body: body, fontSize: 12), paper: PageSize.letterSize)
        let doc = PDFDocument(data: data)!
        XCTAssertGreaterThan(doc.pageCount, 1)
        XCTAssertEqual(doc.page(at: 0)!.bounds(for: .mediaBox).size, PageSize.letterSize)
        XCTAssertTrue((doc.page(at: 0)?.string ?? "").contains("Long Note"))
    }

    func testHTMLAndPlainTextFiles() async throws {
        let html = try tempFile(Data("<h1>Hello HTML</h1><p>Paragraph</p>".utf8), "page.html")
        let fromHTML = try await ConvertEngine.fileToPDF(html, paper: PageSize.a4Size)
        XCTAssertTrue((PDFDocument(data: fromHTML)?.string ?? "").contains("Hello HTML"))

        let txt = try tempFile(Data("Plain text file".utf8), "notes.txt")
        let fromText = try await ConvertEngine.fileToPDF(txt, paper: PageSize.a4Size)
        XCTAssertTrue((PDFDocument(data: fromText)?.string ?? "").contains("Plain text file"))
    }

    func testUnsupportedExtensionThrows() async throws {
        let url = try tempFile(Data([1, 2, 3]), "archive.zip")
        do {
            _ = try await ConvertEngine.fileToPDF(url, paper: PageSize.a4Size)
            XCTFail("expected an error")
        } catch let error as ConvertError {
            if case .unsupported(let ext) = error { XCTAssertEqual(ext, "zip") } else { XCTFail("\(error)") }
        }
    }
}
