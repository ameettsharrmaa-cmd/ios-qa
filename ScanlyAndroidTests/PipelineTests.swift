import XCTest
import UIKit
import PDFKit
@testable import ScanlyAndroid

/// The cases of the Android `SampleOcrPipelineTest`: one OCR result through every text path the app has
/// (share, clipboard, UTF-8 file, library name + search). The app has no "summarize" feature.
/// The sample text is invented; special characters (₹, #) must survive every hop.
final class OcrPipelineTests: XCTestCase {
    private let sampleOcr = "Invoice #4821 dated 05 July 2026. Amount due: ₹12,450. "
        + "Payable to Northwind Demo Traders, Pune. GST 18% included. Due date: 20 July 2026."

    func testSampleContainsSpecialChars() {
        XCTAssertTrue(sampleOcr.contains("₹"))
        XCTAssertTrue(sampleOcr.contains("#"))
        XCTAssertTrue(sampleOcr.contains("₹12,450"))
        XCTAssertTrue(sampleOcr.contains("#4821"))
    }

    /// OCR text -> share sheet: the request must carry exactly the text.
    func testSharePreservesTextVerbatim() {
        let request = ShareUtils.textRequest(sampleOcr)
        XCTAssertEqual(request.items.count, 1)
        XCTAssertEqual(request.items.first as? String, sampleOcr)
    }

    /// OCR text -> clipboard: the copied value must be the same.
    func testCopyToClipboardPreservesText() {
        let board = UIPasteboard.withUniqueName()
        ShareUtils.copy(sampleOcr, to: board)
        XCTAssertEqual(board.string, sampleOcr)
        UIPasteboard.remove(withName: board.name)
    }

    /// OCR text -> UTF-8 file in the real export folder, read back exactly.
    func testExportToUtf8FileRoundTripsExactly() throws {
        let store = TestSupport.store()
        let out = store.exportDir().appendingPathComponent("ocr_export.txt")
        try sampleOcr.write(to: out, atomically: true, encoding: .utf8)

        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path), "export file should exist")
        XCTAssertEqual(try String(contentsOf: out, encoding: .utf8), sampleOcr)
        // ₹ (U+20B9) is 3 bytes in UTF-8, so there are more bytes than characters.
        XCTAssertGreaterThan(try Data(contentsOf: out).count, sampleOcr.count)
    }

    /// OCR text -> saved as a document name and found again by the library search.
    func testHistorySavePersistsAndIsSearchableWithSpecialChars() {
        let dao = DocDatabase()
        let id = dao.insertDoc(ScanDoc(name: sampleOcr, createdAt: 1_000))

        XCTAssertEqual(dao.doc(id)?.name, sampleOcr)
        let library = dao.docsWithMeta()
        XCTAssertEqual(library.count, 1)
        XCTAssertEqual(library.first?.doc.name, sampleOcr)

        XCTAssertEqual(dao.searchDocsWithMeta("#4821").count, 1)
        XCTAssertEqual(dao.searchDocsWithMeta("₹12,450").count, 1)
        XCTAssertEqual(dao.searchDocsWithMeta("Northwind").count, 1)
        XCTAssertTrue(dao.searchDocsWithMeta("nonexistent-xyz").isEmpty)
    }

    // MARK: Real OCR (Vision runs on the simulator)

    func testOcrReadsTheGeneratedInvoicePage() async throws {
        let text = try await OcrService.recognize(data: SampleContent.invoicePage())
        let upper = text.uppercased()
        XCTAssertTrue(upper.contains("INVOICE"), "OCR said: \(text)")
        XCTAssertTrue(upper.contains("1042"), "OCR said: \(text)")
        XCTAssertTrue(upper.contains("SAMPLE"), "OCR said: \(text)")
    }

    func testOcrReadsTheAndroidSamplePictures() async throws {
        let expected = [1: "INVOICE", 2: "MEETING", 3: "RECEIPT"]
        for number in 1...3 {
            let data = try Data(contentsOf: try TestSupport.androidSample(number))
            let text = try await OcrService.recognize(data: data)
            XCTAssertTrue(text.uppercased().contains(expected[number] ?? ""), "sample_\(number): \(text)")
        }
    }

    func testOcrOfAnEmptyPageFindsNothingAndBadBytesFail() async throws {
        let blank = try XCTUnwrap(ImageFilters.jpegData(TestSupport.solid(.white, width: 400, height: 300)))
        let text = try await OcrService.recognize(data: blank)
        XCTAssertTrue(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "found: \(text)")
        do {
            _ = try await OcrService.recognize(data: Data("no picture".utf8))
            XCTFail("bytes that are no picture must fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Text recognition failed")
        }
    }

    /// Scan -> filter -> rotate back and forth -> PDF with watermark and password -> OCR of the page picture.
    func testWholeFlowOnGeneratedPages() async throws {
        let store = TestSupport.store()
        let repo = await DocRepository(db: DocDatabase(), store: store)
        let docId = await repo.createDoc(name: "Flow: test", images: SampleContent.scanPages())
        let pages = await repo.pagesFor(docId)
        XCTAssertEqual(pages.count, 3)
        let files = pages.map { store.url(for: $0.filePath) }

        ImageFilters.applyToFile(files[0], filter: .bwSharp)
        ImageFilters.rotateFile(files[1], degrees: 90)
        let text = try await OcrService.recognize(data: try Data(contentsOf: files[0]))
        XCTAssertTrue(text.uppercased().contains("INVOICE"), "after B&W Sharp OCR said: \(text)")

        let out = try PdfService(store: store).exportDoc(imageFiles: files, baseName: "Flow: test",
                                                         watermarkText: "CONFIDENTIAL", password: "s3cret")
        XCTAssertEqual(out.lastPathComponent, "Flow_ test.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertTrue(doc.isLocked)
        XCTAssertTrue(doc.unlock(withPassword: "s3cret"))
        XCTAssertEqual(doc.pageCount, 3)
        let second = try XCTUnwrap(doc.page(at: 1)).bounds(for: .mediaBox)
        XCTAssertEqual(second.width, 1100, accuracy: 0.5, "the rotated page is wide")
        XCTAssertEqual(second.height, 800, accuracy: 0.5)
    }
}

/// Small rules: signature picture, placing maths, links, settings, events.
final class SmallRulesTests: XCTestCase {

    /// The rating window comes after the second finished document, once per version.
    func testRatingIsAskedOncePerVersion() throws {
        let suite = "rating-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(RatingAsk.countAndCheck(version: "1.0.0", defaults: defaults))
        XCTAssertTrue(RatingAsk.countAndCheck(version: "1.0.0", defaults: defaults))
        XCTAssertFalse(RatingAsk.countAndCheck(version: "1.0.0", defaults: defaults))
        XCTAssertTrue(RatingAsk.countAndCheck(version: "1.1.0", defaults: defaults))
        XCTAssertFalse(RatingAsk.countAndCheck(version: "1.1.0", defaults: defaults))
    }
    func testInkBoundsAddAMarginAndStayInsideTheCanvas() throws {
        let strokes = [[CGPoint(x: 100, y: 50), CGPoint(x: 200, y: 80)], [CGPoint(x: 150, y: 120)]]
        let box = try XCTUnwrap(SignatureRenderer.inkBounds(strokes: strokes, canvas: CGSize(width: 600, height: 300)))
        // Margin = 2 stroke widths = 16 px.
        XCTAssertEqual(box, CGRect(x: 84, y: 34, width: 132, height: 102))
        let edge = try XCTUnwrap(SignatureRenderer.inkBounds(strokes: [[CGPoint(x: 5, y: 5), CGPoint(x: 598, y: 299)]],
                                                             canvas: CGSize(width: 600, height: 300)))
        XCTAssertEqual(edge, CGRect(x: 0, y: 0, width: 600, height: 300))
        XCTAssertNil(SignatureRenderer.inkBounds(strokes: [], canvas: CGSize(width: 600, height: 300)))
        XCTAssertNil(SignatureRenderer.inkBounds(strokes: [[]], canvas: CGSize(width: 600, height: 300)))
        XCTAssertNil(SignatureRenderer.inkBounds(strokes: strokes, canvas: .zero))
    }

    func testSignatureIsATransparentPictureCutToTheInk() throws {
        let strokes = [[CGPoint(x: 100, y: 50), CGPoint(x: 200, y: 80)], [CGPoint(x: 150, y: 120)]]
        let image = try XCTUnwrap(SignatureRenderer.render(strokes: strokes, canvas: CGSize(width: 600, height: 300)))
        XCTAssertEqual(ImageFilters.pixelSize(of: image), CGSize(width: 132, height: 102))
        let png = try XCTUnwrap(image.pngData())
        let reread = try XCTUnwrap(UIImage(data: png)?.cgImage)
        let alpha = reread.alphaInfo
        XCTAssertFalse(alpha == .none || alpha == .noneSkipLast || alpha == .noneSkipFirst, "the PNG keeps transparency")
        XCTAssertNil(SignatureRenderer.render(strokes: [], canvas: CGSize(width: 600, height: 300)))
    }

    func testSignatureIsBakedWhereItWasPlaced() throws {
        let page = TestSupport.solid(.white, width: 400, height: 600)
        let signature = try XCTUnwrap(SignatureRenderer.render(
            strokes: [[CGPoint(x: 20, y: 40), CGPoint(x: 220, y: 40)]], canvas: CGSize(width: 240, height: 80)))
        let dest = SignatureRenderer.destination(pageSize: CGSize(width: 400, height: 600),
                                                 signatureSize: ImageFilters.pixelSize(of: signature),
                                                 centerXNorm: 0.5, centerYNorm: 0.25, widthFraction: 0.5)
        XCTAssertEqual(dest.midX, 200, accuracy: 0.01)
        XCTAssertEqual(dest.midY, 150, accuracy: 0.01)
        XCTAssertEqual(dest.width, 200, accuracy: 0.01)

        let baked = SignatureRenderer.bake(page: page, signature: signature, centerXNorm: 0.5, centerYNorm: 0.25, widthFraction: 0.5)
        XCTAssertEqual(ImageFilters.pixelSize(of: baked), CGSize(width: 400, height: 600))
        XCTAssertLessThan(TestSupport.rgb(of: baked, x: 200, y: 150)[0], 80, "ink in the middle of the signature")
        XCTAssertGreaterThan(TestSupport.rgb(of: baked, x: 200, y: 450)[0], 240, "the rest of the page is untouched")
        XCTAssertGreaterThan(TestSupport.rgb(of: baked, x: 20, y: 150)[0], 240)
    }

    func testSignatureFileFlow() throws {
        let store = TestSupport.store()
        XCTAssertFalse(store.hasSignature)
        let signature = try XCTUnwrap(SignatureRenderer.render(
            strokes: [[CGPoint(x: 20, y: 40), CGPoint(x: 220, y: 40)]], canvas: CGSize(width: 240, height: 80)))
        try XCTUnwrap(signature.pngData()).write(to: store.signatureFile())
        XCTAssertTrue(store.hasSignature)
        XCTAssertEqual(store.signatureFile().lastPathComponent, "signature.png")

        let page = store.root.appendingPathComponent("page.jpg")
        try SampleContent.receiptPage().write(to: page)
        XCTAssertTrue(SignatureRenderer.applyToFile(page: page, signature: store.signatureFile(),
                                                    centerXNorm: 0.5, centerYNorm: 0.8, widthFraction: 0.4))
        let baked = try XCTUnwrap(UIImage(contentsOfFile: page.path))
        XCTAssertEqual(ImageFilters.pixelSize(of: baked), CGSize(width: 800, height: 1100))
        XCTAssertLessThan(TestSupport.rgb(of: baked, x: 400, y: 880)[0], 110, "ink where the signature was put")
        XCTAssertFalse(SignatureRenderer.applyToFile(page: page, signature: store.root.appendingPathComponent("none.png"),
                                                     centerXNorm: 0.5, centerYNorm: 0.5, widthFraction: 0.4))
    }

    func testFittedRectAndPlacement() throws {
        // A 800 x 1100 page in a 400 x 600 box: scale 0.5 by width, centred vertically.
        let fitted = try XCTUnwrap(SignaturePlacement.fittedImageRect(container: CGSize(width: 400, height: 600),
                                                                      image: CGSize(width: 800, height: 1100)))
        XCTAssertEqual(fitted, CGRect(x: 0, y: 25, width: 400, height: 550))
        XCTAssertNil(SignaturePlacement.fittedImageRect(container: .zero, image: CGSize(width: 800, height: 1100)))
        XCTAssertNil(SignaturePlacement.fittedImageRect(container: CGSize(width: 400, height: 600), image: nil))

        let middle = SignaturePlacement.normalized(container: CGSize(width: 400, height: 600), fitted: fitted, offset: .zero, scale: 1)
        XCTAssertEqual(middle.centerX, 0.5, accuracy: 0.0001)
        XCTAssertEqual(middle.centerY, 0.5, accuracy: 0.0001)
        XCTAssertEqual(middle.widthFraction, 0.4, accuracy: 0.0001)

        let moved = SignaturePlacement.normalized(container: CGSize(width: 400, height: 600), fitted: fitted,
                                                  offset: CGSize(width: 100, height: -110), scale: 2)
        XCTAssertEqual(moved.centerX, 0.75, accuracy: 0.0001)
        XCTAssertEqual(moved.centerY, 0.3, accuracy: 0.0001)
        XCTAssertEqual(moved.widthFraction, 0.8, accuracy: 0.0001)

        let far = SignaturePlacement.normalized(container: CGSize(width: 400, height: 600), fitted: fitted,
                                                offset: CGSize(width: 900, height: 900), scale: 3)
        XCTAssertEqual(far, SignaturePlacement.Normalized(centerX: 1, centerY: 1, widthFraction: 1))
        let tiny = SignaturePlacement.normalized(container: CGSize(width: 400, height: 600), fitted: fitted, offset: .zero, scale: 0.1)
        XCTAssertEqual(tiny.widthFraction, 0.05, accuracy: 0.0001)
    }

    func testWebLinks() {
        XCTAssertTrue(ShareUtils.isWebURL(SampleContent.qrPayload))
        XCTAssertTrue(ShareUtils.isWebURL("http://example.com"))
        XCTAssertEqual(ShareUtils.webURL("https://example.com/a?b=1")?.absoluteString, "https://example.com/a?b=1")
        XCTAssertFalse(ShareUtils.isWebURL("Read https://example.com now"))
        XCTAssertFalse(ShareUtils.isWebURL("just some words"))
        XCTAssertFalse(ShareUtils.isWebURL(""))
    }

    func testShareRequests() {
        let a = URL(fileURLWithPath: "/tmp/a.jpg")
        let b = URL(fileURLWithPath: "/tmp/b.jpg")
        XCTAssertNil(ShareUtils.imagesRequest([]))
        XCTAssertEqual(ShareUtils.imagesRequest([a, b])?.items.count, 2)
        XCTAssertEqual(ShareUtils.pdfRequest(a).items.first as? URL, a)
    }

    func testLinksAndSettingNames() {
        XCTAssertEqual(AppLinks.privacy.absoluteString, "https://digitalamit4.github.io/scanlyandroid-legal/privacy.html")
        XCTAssertEqual(PrefKeys.all, ["onboarding_done", "print_help_seen", "finished_docs", "rating_asked_version"])
    }

    func testAnalyticsLineHasTheEventNameAndSortedParameters() {
        XCTAssertEqual(Analytics.tag, "ScanlyAnalytics")
        XCTAssertEqual(Analytics.line(event: "ocr_used"), "event=ocr_used params={}")
        XCTAssertEqual(Analytics.line(event: "scan_complete", params: ["source": "camera", "pages": "3"]),
                       "event=scan_complete params={pages=3, source=camera}")
    }

    func testDatesAndNames() {
        let date = Date(timeIntervalSince1970: 1_780_000_000)
        XCTAssertTrue(ScanFormat.newDocName(date: date).hasPrefix("Scan "))
        XCTAssertTrue(ScanFormat.newDocName(date: date).contains(":"))
        XCTAssertTrue(ScanFormat.cardDate(millis: 1_780_000_000_000).contains("2026"))
        XCTAssertGreaterThan(ScanFormat.nowMillis(), 1_700_000_000_000)
    }

    @MainActor
    func testPrefsKeepTheSettings() throws {
        let name = "scanly-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let prefs = UserPrefs(defaults: defaults)
        XCTAssertFalse(prefs.onboardingDone)
        XCTAssertFalse(prefs.printHelpSeen)

        prefs.setOnboardingDone()
        prefs.setPrintHelpSeen()
        let again = UserPrefs(defaults: defaults)
        XCTAssertTrue(again.onboardingDone)
        XCTAssertTrue(again.printHelpSeen)

        UserPrefs.wipe(defaults)
        XCTAssertFalse(UserPrefs(defaults: defaults).onboardingDone)
    }

    func testSamplePagesArePictures() throws {
        for data in SampleContent.scanPages() + SampleContent.importPages() {
            let image = try XCTUnwrap(UIImage(data: data))
            XCTAssertEqual(ImageFilters.pixelSize(of: image), CGSize(width: 800, height: 1100))
            XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])
        }
        XCTAssertEqual(SampleContent.scanPages().count, 3)
        XCTAssertEqual(SampleContent.importPages().count, 2)
    }
}
