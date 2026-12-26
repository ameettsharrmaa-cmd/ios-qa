import XCTest
import PDFKit
import UIKit
@testable import ScanlyAndroid

/// The cases of the Android `PdfServiceTest` and `SampleAssetsPdfTest`, with the real PDF writer.
final class PdfServiceTests: XCTestCase {
    private var store: ImageStore!
    private var service: PdfService!
    private var work: URL!

    override func setUp() {
        super.setUp()
        store = TestSupport.store()
        service = PdfService(store: store)
        work = TestSupport.tempDir("pdf")
    }

    func testCreatePdfProducesNonEmptyValidPdf() throws {
        let images = try TestSupport.sampleImageFiles(3, in: work)
        let out = work.appendingPathComponent("out.pdf")
        try service.createPdf(imageFiles: images, output: out)

        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path), "PDF should exist")
        let size = (try FileManager.default.attributesOfItem(atPath: out.path)[.size] as? NSNumber)?.intValue ?? 0
        XCTAssertGreaterThan(size, 0, "PDF should be non-empty")
        let doc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(doc.pageCount, 3)
    }

    func testExportDocWithWatermarkIsOpenableAndNonEmpty() throws {
        let images = try TestSupport.sampleImageFiles(2, in: work)
        let out = try service.exportDoc(imageFiles: images, baseName: "Watermarked", watermarkText: "CONFIDENTIAL")

        XCTAssertEqual(out.lastPathComponent, "Watermarked.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertFalse(doc.isLocked)
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertTrue(TestSupport.hasWatermark(doc, at: out, "CONFIDENTIAL"), "the watermark is on the pages")
    }

    func testExportDocWithPasswordRequiresPasswordToOpen() throws {
        let images = try TestSupport.sampleImageFiles(1, in: work)
        let out = try service.exportDoc(imageFiles: images, baseName: "Secret", password: "s3cret")

        let doc = try XCTUnwrap(PDFDocument(url: out))
        // Opening without the password must not give the pages.
        XCTAssertTrue(doc.isEncrypted)
        XCTAssertTrue(doc.isLocked)
        XCTAssertFalse(doc.unlock(withPassword: "wrong"))
        // With the right password it opens.
        XCTAssertTrue(doc.unlock(withPassword: "s3cret"))
        XCTAssertFalse(doc.isLocked)
        XCTAssertEqual(doc.pageCount, 1)
    }

    func testExportDocWithWatermarkAndPasswordRequiresPassword() throws {
        let images = try TestSupport.sampleImageFiles(1, in: work)
        let out = try service.exportDoc(imageFiles: images, baseName: "Both", watermarkText: "DRAFT", password: "pw123")

        let doc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertTrue(doc.isLocked)
        XCTAssertTrue(doc.unlock(withPassword: "pw123"))
        XCTAssertTrue(doc.isEncrypted)
        XCTAssertEqual(doc.pageCount, 1)
    }

    /// `SampleAssetsPdfTest`: the three bundled sample JPGs through the whole export.
    func testBundledSamplesProduceValidPdf() throws {
        var samples: [URL] = []
        for number in 1...3 {
            let url = try TestSupport.androidSample(number)
            let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            XCTAssertGreaterThan(size, 0, "Sample \(number) should be non-empty")
            samples.append(url)
        }
        let out = try service.exportDoc(imageFiles: samples, baseName: "Samples")
        let doc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(doc.pageCount, 3)
        XCTAssertFalse(doc.isEncrypted)
    }

    // MARK: More than the Android tests

    func testEachPageHasThePictureSizeInPixels() throws {
        let files = [
            try write(TestSupport.solid(.red, width: 300, height: 400), "a.jpg"),
            try write(TestSupport.solid(.blue, width: 640, height: 200), "b.jpg"),
            try write(TestSupport.solid(.green, width: 300, height: 400), "c.jpg"),
        ]
        let out = work.appendingPathComponent("mixed.pdf")
        try service.createPdf(imageFiles: files, output: out)
        let doc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(doc.pageCount, 3)
        let expected = [CGSize(width: 300, height: 400), CGSize(width: 640, height: 200), CGSize(width: 300, height: 400)]
        for index in 0..<3 {
            let box = try XCTUnwrap(doc.page(at: index)).bounds(for: .mediaBox)
            XCTAssertEqual(box.width, expected[index].width, accuracy: 0.5, "page \(index + 1)")
            XCTAssertEqual(box.height, expected[index].height, accuracy: 0.5, "page \(index + 1)")
        }
    }

    func testSameSizePagesKeepTheirSizeToo() throws {
        let images = try TestSupport.sampleImageFiles(2, in: work)
        let size = ImageFilters.pixelSize(of: try XCTUnwrap(UIImage(contentsOfFile: images[0].path)))
        let out = work.appendingPathComponent("same.pdf")
        try service.createPdf(imageFiles: images, output: out)
        let box = try XCTUnwrap(PDFDocument(url: out)?.page(at: 1)).bounds(for: .mediaBox)
        XCTAssertEqual(box.width, size.width, accuracy: 0.5)
        XCTAssertEqual(box.height, size.height, accuracy: 0.5)
    }

    func testNoPagesAndBrokenPagesAreErrors() throws {
        let out = work.appendingPathComponent("none.pdf")
        XCTAssertThrowsError(try service.createPdf(imageFiles: [], output: out)) { error in
            XCTAssertEqual(error as? PdfError, .noPages)
            XCTAssertEqual(error.localizedDescription, "No pages to export")
        }
        let broken = work.appendingPathComponent("broken.jpg")
        try Data("not a picture".utf8).write(to: broken)
        XCTAssertThrowsError(try service.createPdf(imageFiles: [broken], output: out)) { error in
            XCTAssertEqual(error as? PdfError, .noDecodablePages)
            XCTAssertEqual(error.localizedDescription, "No decodable pages to export")
        }
    }

    func testBrokenPagesAreSkippedWhenOthersAreFine() throws {
        let broken = work.appendingPathComponent("broken.jpg")
        try Data("not a picture".utf8).write(to: broken)
        let good = try TestSupport.sampleImageFiles(1, in: work)
        let out = work.appendingPathComponent("one.pdf")
        try service.createPdf(imageFiles: [broken] + good, output: out)
        XCTAssertEqual(PDFDocument(url: out)?.pageCount, 1)
    }

    func testExportNameIsCleanedAndTemporaryFilesAreRemoved() throws {
        let images = try TestSupport.sampleImageFiles(1, in: work)
        let out = try service.exportDoc(imageFiles: images, baseName: "Scan Jul 5, 14:30", watermarkText: "X", password: "p")
        XCTAssertEqual(out.lastPathComponent, "Scan Jul 5_ 14_30.pdf")
        XCTAssertEqual(out.deletingLastPathComponent().path, store.exportDir().path)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.exportDir().path)
        XCTAssertEqual(names, ["Scan Jul 5_ 14_30.pdf"], "no .tmp files stay behind")

        // Exporting again replaces the file.
        let again = try service.exportDoc(imageFiles: images, baseName: "Scan Jul 5, 14:30")
        XCTAssertEqual(again, out)
        XCTAssertEqual(PDFDocument(url: again)?.isLocked, false)
    }

    func testSafeName() {
        XCTAssertEqual(PdfService.safeName("Invoice 1042"), "Invoice 1042")
        XCTAssertEqual(PdfService.safeName("a/b:c*d"), "a_b_c_d")
        XCTAssertEqual(PdfService.safeName("Tax_2026.final-v2"), "Tax_2026.final-v2")
        XCTAssertEqual(PdfService.safeName("₹12,450"), "_12_450")
        XCTAssertEqual(PdfService.safeName(""), "document")
        XCTAssertEqual(PdfService.safeName("   "), "document")
    }

    func testBlankWatermarkAndEmptyPasswordAreIgnored() throws {
        let images = try TestSupport.sampleImageFiles(1, in: work)
        let out = try service.exportDoc(imageFiles: images, baseName: "Plain", watermarkText: "   ", password: "")
        let doc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertFalse(doc.isEncrypted)
        XCTAssertFalse(doc.isLocked)
        XCTAssertFalse(TestSupport.hasWatermarkText(doc, "CONFIDENTIAL"))
    }

    func testWatermarkPositionsFollowTheAndroidLoops() {
        // 800 x 1100: rows at y = 0, 160 ... 1120 (8 rows); even rows start at x = -80, odd rows at x = 40.
        let points = PdfService.watermarkPositions(width: 800, height: 1100)
        XCTAssertEqual(points.first, CGPoint(x: -80, y: 0))
        let rows = Set(points.map { $0.y }).sorted()
        XCTAssertEqual(rows, [0, 160, 320, 480, 640, 800, 960, 1120])
        XCTAssertEqual(points.filter { $0.y == 0 }.map { $0.x }, [-80, 160, 400, 640, 880])
        XCTAssertEqual(points.filter { $0.y == 160 }.map { $0.x }, [40, 280, 520, 760])
        XCTAssertEqual(points.count, 36)
    }

    func testWatermarkKeepsPageSizes() throws {
        let files = [
            try write(TestSupport.solid(.white, width: 300, height: 400), "a.jpg"),
            try write(TestSupport.solid(.white, width: 640, height: 200), "b.jpg"),
        ]
        let plain = work.appendingPathComponent("plain.pdf")
        try service.createPdf(imageFiles: files, output: plain)
        let marked = work.appendingPathComponent("marked.pdf")
        try service.addWatermark(input: plain, output: marked, text: "SAMPLE")
        let doc = try XCTUnwrap(PDFDocument(url: marked))
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertEqual(try XCTUnwrap(doc.page(at: 0)).bounds(for: .mediaBox).width, 300, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(doc.page(at: 1)).bounds(for: .mediaBox).width, 640, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(doc.page(at: 1)).bounds(for: .mediaBox).height, 200, accuracy: 0.5)
        // The pages were plain white: every pixel that is not white now is watermark.
        let plainDoc = try XCTUnwrap(PDFDocument(url: plain))
        XCTAssertLessThan(TestSupport.inkPixels(try XCTUnwrap(plainDoc.page(at: 0))), 20)
        XCTAssertGreaterThan(TestSupport.inkPixels(try XCTUnwrap(doc.page(at: 0))), 200)
        XCTAssertGreaterThan(TestSupport.inkPixels(try XCTUnwrap(doc.page(at: 1))), 200)
        // Grey at 35 %, not solid: the lightest ink is far from black.
        XCTAssertGreaterThan(TestSupport.darkestValue(try XCTUnwrap(doc.page(at: 0))), 150)
    }

    func testLockedInputIsReportedNotCrashed() throws {
        let images = try TestSupport.sampleImageFiles(1, in: work)
        let plain = work.appendingPathComponent("plain.pdf")
        try service.createPdf(imageFiles: images, output: plain)
        let locked = work.appendingPathComponent("locked.pdf")
        try service.encrypt(input: plain, output: locked, password: "pw")
        XCTAssertThrowsError(try service.addWatermark(input: locked, output: work.appendingPathComponent("x.pdf"), text: "A")) { error in
            XCTAssertEqual(error as? PdfError, .locked)
        }
        XCTAssertThrowsError(try service.encrypt(input: locked, output: work.appendingPathComponent("y.pdf"), password: "b")) { error in
            XCTAssertEqual(error as? PdfError, .locked)
        }
        let missing = work.appendingPathComponent("missing.pdf")
        XCTAssertThrowsError(try service.encrypt(input: missing, output: work.appendingPathComponent("z.pdf"), password: "b")) { error in
            XCTAssertEqual(error as? PdfError, .cannotOpen)
        }
    }

    private func write(_ image: UIImage, _ name: String) throws -> URL {
        let url = work.appendingPathComponent(name)
        try XCTUnwrap(ImageFilters.jpegData(image)).write(to: url)
        return url
    }
}
