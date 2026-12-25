import XCTest
import PDFKit
@testable import Scanly

private func image(_ color: UIColor, _ w: CGFloat = 400, _ h: CGFloat = 600, text: String? = nil) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: w, height: h)).image { ctx in
        color.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if let text {
            (text as NSString).draw(at: CGPoint(x: 20, y: 40), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 44), .foregroundColor: UIColor.black])
        }
    }
}

private func doc(_ n: Int) -> PDFDocument {
    PDFDocument(data: PDFTools.pdf(from: (0..<n).map { _ in image(.white) }))!
}

final class PDFToolsTests: XCTestCase {

    func testFitRectKeepsAspectAndCenters() {
        let r = PDFTools.fitRect(for: CGSize(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(r.width, 100, accuracy: 0.01)
        XCTAssertEqual(r.height, 50, accuracy: 0.01)
        XCTAssertEqual(r.midY, 50, accuracy: 0.01)
        XCTAssertEqual(PDFTools.fitRect(for: .zero, in: CGRect(x: 0, y: 0, width: 10, height: 10)).width, 10)
    }

    func testImagesBecomeLetterPages() {
        let d = doc(3)
        XCTAssertEqual(d.pageCount, 3)
        XCTAssertEqual(d.page(at: 0)!.bounds(for: .mediaBox).size, PDFTools.letter.size)
    }

    func testRotateDeleteMove() {
        let d = PDFDocument(data: PDFTools.pdf(from: [image(.red), image(.green), image(.blue)]))!
        let first = d.page(at: 0)!
        PDFTools.rotate(d, page: 0)
        XCTAssertEqual(first.rotation, 90)
        PDFTools.rotate(d, page: 0, by: -180)
        XCTAssertEqual(first.rotation, 270)

        PDFTools.move(d, from: 0, to: 2)
        XCTAssertTrue(d.page(at: 2) === first)

        PDFTools.delete(d, page: 0)
        XCTAssertEqual(d.pageCount, 2)
        PDFTools.delete(d, page: 0)
        PDFTools.delete(d, page: 0)
        XCTAssertEqual(d.pageCount, 1, "The last page can't be deleted")
    }

    func testMergeAndExtract() {
        let merged = PDFTools.merge([doc(2), doc(3)])
        XCTAssertEqual(merged.pageCount, 5)
        XCTAssertEqual(PDFTools.extract(merged, pages: [4, 0, 9]).pageCount, 2)
    }

    func testTextAndSignatureSurviveSaving() throws {
        let d = doc(1)
        let page = d.page(at: 0)!
        PDFTools.addText("Hello Scanly", to: page, at: CGRect(x: 100, y: 100, width: 200, height: 24))
        PDFTools.addSignature(strokes: [[CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 20), CGPoint(x: 100, y: 0)]],
                              canvas: CGSize(width: 100, height: 40), to: page, in: CGRect(x: 300, y: 50, width: 200, height: 80))
        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(d.dataRepresentation())))
        let types = reopened.page(at: 0)!.annotations.compactMap(\.type)
        XCTAssertTrue(types.contains("FreeText"), "\(types)")
        XCTAssertTrue(types.contains("Ink"), "\(types)")
    }

    func testPointsOnTurnedPages() {
        let box = CGRect(x: 0, y: 0, width: 600, height: 800)
        // Bottom-left of the page as shown, in the page's own coordinates.
        XCTAssertEqual(PDFTools.pagePoint(.zero, box: box, rotation: 0), .zero)
        XCTAssertEqual(PDFTools.pagePoint(.zero, box: box, rotation: 90), CGPoint(x: 600, y: 0))
        XCTAssertEqual(PDFTools.pagePoint(.zero, box: box, rotation: 180), CGPoint(x: 600, y: 800))
        XCTAssertEqual(PDFTools.pagePoint(.zero, box: box, rotation: 270), CGPoint(x: 0, y: 800))
        XCTAssertEqual(PDFTools.pageRect(CGRect(x: 100, y: 50, width: 200, height: 24), box: box, rotation: 90),
                       CGRect(x: 526, y: 100, width: 24, height: 200))
    }

    func testTextAndSignatureOnATurnedPage() throws {
        let d = doc(1)
        let page = d.page(at: 0)!
        page.rotation = 90
        XCTAssertEqual(PDFTools.shownBox(of: page).size, CGSize(width: 792, height: 612))
        let text = PDFTools.addText("Hello", to: page, at: CGRect(x: 100, y: 100, width: 200, height: 24))
        XCTAssertEqual(text.bounds.size, CGSize(width: 24, height: 200), "The box lies along the page as shown")
        let ink = PDFTools.addSignature(strokes: [[CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 40)], [CGPoint(x: 5, y: 5)]],
                                        canvas: CGSize(width: 100, height: 40), to: page, in: CGRect(x: 300, y: 50, width: 200, height: 80))
        XCTAssertEqual(try XCTUnwrap(ink).bounds.size, CGSize(width: 80, height: 200))
        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(d.dataRepresentation())))
        XCTAssertEqual(reopened.page(at: 0)!.annotations.count, 2)
        XCTAssertTrue(reopened.page(at: 0)!.annotations.contains { $0.contents == "Hello" })
    }

    func testTextBoxFitsItsText() {
        let page = PDFTools.letter
        let short = PDFTools.textRect(for: "Hi", in: page)
        let long = PDFTools.textRect(for: String(repeating: "A long note that needs lines. ", count: 12), in: page)
        XCTAssertLessThan(short.width, 60)
        XCTAssertGreaterThan(long.height, short.height * 3)
        XCTAssertTrue(page.contains(long))
        XCTAssertEqual(long.midX, page.midX, accuracy: 0.5)
    }

    func testCompressionKeepsEachPageSize() throws {
        let d = doc(2)
        d.page(at: 1)!.rotation = 90
        let small = try XCTUnwrap(PDFDocument(data: PDFTools.compressed(d, quality: .small)))
        XCTAssertEqual(small.page(at: 0)!.bounds(for: .mediaBox).width, 612, accuracy: 0.5)
        XCTAssertEqual(small.page(at: 1)!.bounds(for: .mediaBox).width, 792, accuracy: 0.5)
    }

    func testLockedAndDamagedFilesAreNamed() throws {
        let locked = try XCTUnwrap(doc(1).dataRepresentation(options: [
            PDFDocumentWriteOption.userPasswordOption: "x", PDFDocumentWriteOption.ownerPasswordOption: "y",
        ]))
        XCTAssertTrue(PDFTools.problem(with: PDFDocument(data: locked), name: "Bank")?.contains("“Bank” is locked") == true)
        XCTAssertTrue(PDFTools.problem(with: nil, name: "Old")?.contains("“Old”") == true)
        XCTAssertNil(PDFTools.problem(with: doc(1), name: "Fine"))
    }

    func testEmptySignatureAddsNothing() {
        let page = doc(1).page(at: 0)!
        PDFTools.addSignature(strokes: [], canvas: CGSize(width: 100, height: 40), to: page, in: .zero)
        XCTAssertTrue(page.annotations.isEmpty)
    }

    func testWatermarkDoesNotTouchOriginal() {
        let d = doc(2)
        let w = PDFTools.watermarked(d)
        XCTAssertEqual(w.pageCount, 2)
        XCTAssertTrue(d.page(at: 0)!.annotations.isEmpty)
        XCTAssertEqual(w.page(at: 1)!.annotations.first?.contents, PDFTools.watermarkText)
    }

    func testCompressionShrinksLargeScans() {
        // A noisy "photo" page is large; compression should make it smaller.
        let noisy = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 3200)).image { ctx in
            for y in stride(from: 0, to: 3200, by: 8) {
                for x in stride(from: 0, to: 2400, by: 8) {
                    UIColor(hue: CGFloat((x * 7 + y * 13) % 360) / 360, saturation: 0.6, brightness: 0.9, alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 8, height: 8))
                }
            }
        }
        let original = PDFTools.pdf(from: [noisy, noisy])
        let small = PDFTools.compressed(PDFDocument(data: original)!, quality: .small)
        XCTAssertEqual(PDFDocument(data: small)?.pageCount, 2)
        XCTAssertLessThan(small.count, original.count)
    }

    func testOCRReadsRenderedText() async {
        let d = PDFDocument(data: PDFTools.pdf(from: [image(.white, 1200, 600, text: "INVOICE 2048")]))!
        let text = await PDFTools.recognizeText(d)
        XCTAssertTrue(text.uppercased().contains("INVOICE"), "OCR returned: \(text)")
    }
}

final class RedesignLogicTests: XCTestCase {

    private func item(_ pages: Int) -> DocItem {
        DocItem(url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).pdf"), modified: Date(), pageCount: pages, bytes: 10)
    }

    func testCountText() {
        XCTAssertEqual(DocItem.countText([item(1)]), "1 scan · 1 page")
        XCTAssertEqual(DocItem.countText([item(1), item(3)]), "2 scans · 4 pages")
        XCTAssertFalse(DocItem.countText([]).contains("0"))
    }

    func testSizeSaving() {
        XCTAssertEqual(SizeSaving.percent(original: 1000, compressed: 250), 75)
        XCTAssertNil(SizeSaving.percent(original: 1000, compressed: 1400), "A bigger copy saves nothing")
        XCTAssertNil(SizeSaving.percent(original: 0, compressed: 0))
        XCTAssertEqual(SizeSaving.fraction(original: 1000, compressed: 250), 0.25, accuracy: 0.0001)
        XCTAssertEqual(SizeSaving.fraction(original: 1000, compressed: 4000), 1)
        XCTAssertEqual(SizeSaving.fraction(original: 0, compressed: 10), 1)
    }
}

@MainActor
final class DocumentStoreTests: XCTestCase {

    func testSafeName() {
        XCTAssertEqual(DocumentStore.safeName("a/b:c"), "a-b-c")
        XCTAssertEqual(DocumentStore.safeName("  Lease.PDF "), "Lease")
        XCTAssertEqual(DocumentStore.safeName("   "), "Document")
        XCTAssertLessThanOrEqual(DocumentStore.safeName(String(repeating: "👨‍👩‍👧‍👦", count: 80)).utf8.count, 200)
        XCTAssertTrue(DocumentStore.defaultScanName(date: Date(timeIntervalSince1970: 0)).hasPrefix("Scan 1970-01-01"))
    }

    func testSaveUniqueRenameDelete() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("scanly-\(UUID().uuidString)")
        let store = DocumentStore(directory: dir)
        let data = PDFTools.pdf(from: [image(.white)])
        let a = try XCTUnwrap(store.save(data, name: "Invoice"))
        let b = try XCTUnwrap(store.save(data, name: "Invoice"))
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(b.lastPathComponent, "Invoice 2.pdf")
        XCTAssertEqual(store.docs.count, 2)
        XCTAssertEqual(store.docs.first?.pageCount, 1)

        store.rename(store.docs.first { $0.url == b }!, to: "Receipt")
        XCTAssertTrue(store.docs.contains { $0.name == "Receipt" })
        XCTAssertTrue(store.rename(store.docs.first { $0.name == "Receipt" }!, to: "Receipt"))
        XCTAssertTrue(store.docs.contains { $0.name == "Receipt" }, "The same name again changes nothing")
        store.delete(store.docs.first { $0.name == "Receipt" }!)
        XCTAssertEqual(store.docs.count, 1)
    }

    func testFailedSavesAreReported() {
        let store = DocumentStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("scanly-\(UUID().uuidString)"))
        try? FileManager.default.removeItem(at: store.dir) // nowhere to write any more
        XCTAssertNil(store.save(Data([1]), name: "Scan"))
        XCTAssertFalse(store.overwrite(store.dir.appendingPathComponent("Scan.pdf"), with: Data([1])))
    }
}
