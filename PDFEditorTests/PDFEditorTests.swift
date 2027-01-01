import UniformTypeIdentifiers
import XCTest
import PDFKit
import UIKit
import StoreKit
@testable import PDFEditor

private func blankDoc(_ pages: Int) -> PDFDocument {
    let data = UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
        for i in 0..<pages {
            ctx.beginPage()
            ("Page \(i + 1)" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
    }
    return PDFDocument(data: data)!
}

private func reopened(_ doc: PDFDocument) throws -> PDFDocument {
    try XCTUnwrap(PDFDocument(data: try XCTUnwrap(doc.dataRepresentation())))
}

final class PageRangeTests: XCTestCase {
    func testParsesSinglesAndRanges() {
        XCTAssertEqual(PDFOps.parsePageRange("1-3, 5", pageCount: 6), [0, 1, 2, 4])
        XCTAssertEqual(PDFOps.parsePageRange(" 2 ", pageCount: 3), [1])
        XCTAssertEqual(PDFOps.parsePageRange("3-1", pageCount: 3), [2, 1, 0])
        XCTAssertEqual(PDFOps.parsePageRange("1\u{2013}2", pageCount: 3), [0, 1], "en dash works like a hyphen")
        XCTAssertEqual(PDFOps.parsePageRange("2, 1-3", pageCount: 3), [1, 0, 2], "no duplicates, first order kept")
    }

    func testRejectsBadInput() {
        XCTAssertNil(PDFOps.parsePageRange("", pageCount: 3))
        XCTAssertNil(PDFOps.parsePageRange("0", pageCount: 3))
        XCTAssertNil(PDFOps.parsePageRange("4", pageCount: 3))
        XCTAssertNil(PDFOps.parsePageRange("1-", pageCount: 3))
        XCTAssertNil(PDFOps.parsePageRange("a", pageCount: 3))
        XCTAssertNil(PDFOps.parsePageRange("1-2-3", pageCount: 3))
        XCTAssertNil(PDFOps.parsePageRange("1", pageCount: 0))
    }
}

final class PageRangeTextTests: XCTestCase {
    func testJoinsRisingNeighboursOnly() {
        XCTAssertEqual(PageRangeText.string(from: []), "")
        XCTAssertEqual(PageRangeText.string(from: [0, 1, 3]), "1-2, 4")
        XCTAssertEqual(PageRangeText.string(from: [2, 1, 0]), "3, 2, 1")
    }

    func testTogglingAddsAndRemovesInPageOrder() {
        XCTAssertEqual(PageRangeText.toggling(1, in: [0, 2]), "1-3")
        XCTAssertEqual(PageRangeText.toggling(1, in: [0, 1, 2]), "1, 3")
        XCTAssertEqual(PageRangeText.toggling(4, in: [4]), "")
    }

    func testTextIsUnderstoodByTheParser() {
        for pages in [[0], [0, 1, 2], [4, 0, 1], [5, 3, 1]] {
            XCTAssertEqual(PDFOps.parsePageRange(PageRangeText.string(from: pages), pageCount: 6), pages)
        }
    }
}

final class QuickActionTests: XCTestCase {
    func testOnlyDrawIsFreeLikeInTheEditor() {
        XCTAssertEqual(QuickAction.allCases.filter { !$0.isPro }, [.draw])
        XCTAssertFalse(EditTool.pen.isPro)
    }

    func testEveryActionIsReachableFromHome() {
        XCTAssertEqual(Set(QuickAction.home + QuickAction.more), Set(QuickAction.allCases))
        XCTAssertEqual(QuickAction.home.map(\.fullName), ["Edit PDF", "Sign PDF", "Fill PDF Form", "Merge PDF", "Compress PDF", "Split PDF", "Draw on PDF", "Organize PDF"])
        XCTAssertEqual(ConvertTool.home.map(\.title), ["PDF to Word", "Word to PDF", "PDF to JPG", "JPG to PDF", "Excel to PDF", "PPT to PDF", "PDF to Text", "Scan to PDF"])
    }

    /// A missing picture would leave an empty tile, and nothing else would tell.
    func testEveryPictureIsInTheApp() {
        let names = ConvertTool.allCases.map(\.picture) + QuickAction.allCases.map(\.picture) + FileKind.allCases.map(\.picture)
        for name in names { XCTAssertNotNil(UIImage(named: name), "\(name) is missing") }
    }

    /// The file picker of a converter offers its own kind of file, and no kind is missing on this iOS.
    func testConvertersAskForTheRightFiles() {
        for (tool, name) in [(ConvertTool.excelToPDF, "xlsx"), (.excelToPDF, "xls"), (.powerPointToPDF, "pptx"), (.powerPointToPDF, "ppt"), (.wordToPDF, "docx"), (.pdfToWord, "pdf")] {
            let type = UTType(filenameExtension: name)
            XCTAssertTrue(tool.fileTypes.contains { type?.conforms(to: $0) == true }, "\(tool.title) does not take .\(name)")
        }
        XCTAssertFalse(ConvertTool.excelToPDF.fileTypes.contains { UTType(filenameExtension: "docx")!.conforms(to: $0) })
    }
}

final class PDFOpsTests: XCTestCase {

    func testFitRectKeepsAspectAndCenters() {
        let r = PDFOps.fitRect(for: CGSize(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(r.width, 100, accuracy: 0.01)
        XCTAssertEqual(r.height, 50, accuracy: 0.01)
        XCTAssertEqual(r.midY, 50, accuracy: 0.01)
    }

    func testRotateDeleteMoveDuplicateBlank() {
        let d = blankDoc(3)
        let first = d.page(at: 0)!
        PDFOps.rotate(d, page: 0)
        XCTAssertEqual(first.rotation, 90)
        PDFOps.rotate(d, page: 0, by: -180)
        XCTAssertEqual(first.rotation, 270)

        PDFOps.move(d, from: 0, to: 2)
        XCTAssertTrue(d.page(at: 2) === first)

        PDFOps.duplicate(d, page: 0)
        XCTAssertEqual(d.pageCount, 4)

        PDFOps.insertBlank(d, after: 1)
        XCTAssertEqual(d.pageCount, 5)
        XCTAssertEqual(d.page(at: 2)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", "")
        XCTAssertEqual(d.page(at: 2)!.bounds(for: .mediaBox).size, PDFOps.letter.size)

        for _ in 0..<10 { PDFOps.delete(d, page: 0) }
        XCTAssertEqual(d.pageCount, 1, "The last page can't be deleted")
    }

    func testMergeExtractSplit() {
        let merged = PDFOps.merge([blankDoc(2), blankDoc(3)])
        XCTAssertEqual(merged.pageCount, 5)
        let extracted = PDFOps.extract(merged, pages: [4, 0, 9])
        XCTAssertEqual(extracted.pageCount, 2)
        XCTAssertTrue(extracted.page(at: 0)?.string?.contains("Page 3") ?? false)

        let (a, b) = PDFOps.split(merged, after: 2)
        XCTAssertEqual(a.pageCount, 2)
        XCTAssertEqual(b.pageCount, 3)
        XCTAssertEqual(merged.pageCount, 5, "Splitting doesn't change the source")
    }

    func testPasswordRoundTripAndRemoval() throws {
        let data = try XCTUnwrap(PDFOps.data(of: blankDoc(2), password: "s3cret"))
        let locked = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertTrue(locked.isEncrypted)
        XCTAssertTrue(locked.isLocked)
        XCTAssertFalse(locked.unlock(withPassword: "wrong"))
        XCTAssertTrue(locked.unlock(withPassword: "s3cret"))
        XCTAssertEqual(locked.pageCount, 2)

        let open = PDFOps.unlockedCopy(locked)
        let reread = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(open.dataRepresentation())))
        XCTAssertFalse(reread.isLocked)
        XCTAssertEqual(reread.pageCount, 2)

        XCTAssertNotNil(PDFOps.data(of: blankDoc(1), password: nil))
        XCTAssertFalse(PDFDocument(data: PDFOps.data(of: blankDoc(1), password: "")!)!.isEncrypted)
    }

    func testFooterDoesNotTouchOriginal() {
        let d = blankDoc(2)
        let stamped = PDFOps.footerStamped(d)
        XCTAssertEqual(stamped.pageCount, 2)
        XCTAssertTrue(d.page(at: 0)!.annotations.isEmpty)
        XCTAssertEqual(stamped.page(at: 1)!.annotations.first?.contents, PDFOps.footerText)
    }

    func testWatermarkOnEveryPage() throws {
        let d = blankDoc(3)
        PDFOps.addWatermark("  draft ", to: d)
        let r = try reopened(d)
        for i in 0..<3 {
            XCTAssertEqual(r.page(at: i)!.annotations.first?.contents, "DRAFT")
        }
        let empty = blankDoc(1)
        PDFOps.addWatermark("   ", to: empty)
        XCTAssertTrue(empty.page(at: 0)!.annotations.isEmpty)
    }

    func testWatermarkStaysFaintAfterSaving() throws {
        let d = blankDoc(1)
        PDFOps.addWatermark("confidential", to: d)
        let page = try XCTUnwrap(try reopened(try reopened(d)).page(at: 0))
        let mark = try XCTUnwrap(page.annotations.first).bounds
        let size = page.bounds(for: .mediaBox).size
        let gray = try XCTUnwrap(SignatureImport.grayPixels(of: page.thumbnail(of: size, for: .mediaBox), width: Int(size.width), height: Int(size.height)))
        var darkest = 255
        for y in Int(size.height - mark.maxY)..<Int(size.height - mark.minY) {
            for x in Int(mark.minX)..<Int(mark.maxX) { darkest = min(darkest, Int(gray[y * Int(size.width) + x])) }
        }
        XCTAssertLessThan(darkest, 240, "the watermark can be seen")
        XCTAssertGreaterThan(darkest, 140, "and the page can be read through it")
    }

    func testAddedTextKeepsItsLookAfterSaving() throws {
        func ink(bold: Bool) throws -> Int {
            let d = blankDoc(1)
            let page = d.page(at: 0)!
            XCTAssertNotNil(Annotations.addTextBox("Approved", at: CGPoint(x: 300, y: 400), on: page, color: .black, fontSize: 24, bold: bold))
            let saved = try XCTUnwrap(try reopened(d).page(at: 0))
            let size = saved.bounds(for: .mediaBox).size
            let gray = try XCTUnwrap(SignatureImport.grayPixels(of: saved.thumbnail(of: size, for: .mediaBox), width: Int(size.width), height: Int(size.height)))
            return gray.reduce(0) { $0 + 255 - Int($1) }
        }
        XCTAssertGreaterThan(try ink(bold: true), try ink(bold: false), "bold is still bold in the saved file")
    }

    func testWatermarkAndFooterFollowATurnedPage() {
        let d = blankDoc(1)
        d.page(at: 0)!.rotation = 90
        PDFOps.addWatermark("draft", to: d)
        let mark = d.page(at: 0)!.annotations[0]
        XCTAssertGreaterThan(mark.bounds.height, mark.bounds.width, "runs along the long side, which is across the shown page")
        XCTAssertEqual(mark.contents, "DRAFT")
        let page = d.page(at: 0)!.bounds(for: .mediaBox)
        let footer = PDFOps.footerStamped(d).page(at: 0)!.annotations.last
        XCTAssertEqual(footer?.bounds.maxX ?? 0, page.maxX - 6, accuracy: 1, "the shown bottom edge")
    }

    func testHugePageRangeIsRejectedAtOnce() {
        XCTAssertNil(PDFOps.parsePageRange("1-9000000000000", pageCount: 5))
    }

    func testCompressionShrinksPhotoPages() {
        let noisy = UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 2600)).image { ctx in
            for y in stride(from: 0, to: 2600, by: 8) {
                for x in stride(from: 0, to: 2000, by: 8) {
                    UIColor(hue: CGFloat((x * 7 + y * 13) % 360) / 360, saturation: 0.6, brightness: 0.9, alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 8, height: 8))
                }
            }
        }
        let original = UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
            for _ in 0..<2 { ctx.beginPage(); noisy.draw(in: PDFOps.letter) }
        }
        let small = PDFOps.compressed(PDFDocument(data: original)!, quality: .small)
        XCTAssertEqual(PDFDocument(data: small)?.pageCount, 2)
        XCTAssertLessThan(small.count, original.count)
    }
}

final class AnnotationTests: XCTestCase {

    func testInkShapesTextAndNoteSurviveSaving() throws {
        let d = blankDoc(1)
        let page = d.page(at: 0)!
        XCTAssertNil(Annotations.addInk(points: [CGPoint(x: 10, y: 10)], to: page, color: .red, width: 3), "one point isn't a stroke")
        XCTAssertNotNil(Annotations.addInk(points: [CGPoint(x: 100, y: 100), CGPoint(x: 150, y: 140), CGPoint(x: 200, y: 90)],
                                           to: page, color: .red, width: 3))
        Annotations.addShape(.rectangle, from: CGPoint(x: 300, y: 300), to: CGPoint(x: 200, y: 200), on: page, color: .blue, width: 2)
        Annotations.addShape(.oval, from: CGPoint(x: 50, y: 400), to: CGPoint(x: 150, y: 460), on: page, color: .blue, width: 2)
        Annotations.addShape(.arrow, from: CGPoint(x: 50, y: 600), to: CGPoint(x: 250, y: 650), on: page, color: .blue, width: 2)
        XCTAssertNotNil(Annotations.addTextBox("Approved", at: CGPoint(x: 300, y: 700), on: page, color: .black))
        XCTAssertNil(Annotations.addTextBox("   ", at: CGPoint(x: 300, y: 700), on: page, color: .black))
        XCTAssertNotNil(Annotations.addNote("Check the totals", at: CGPoint(x: 500, y: 500), on: page))

        let types = Set(try reopened(d).page(at: 0)!.annotations.compactMap(\.type))
        for expected in ["Ink", "Square", "Circle", "Line", "Stamp", "Text"] {
            XCTAssertTrue(types.contains(expected), "missing \(expected) in \(types)")
        }
    }

    func testShapeRectIsNormalized() {
        let r = ShapeGeometry.rect(from: CGPoint(x: 50, y: 80), to: CGPoint(x: 10, y: 20))
        XCTAssertEqual(r, CGRect(x: 10, y: 20, width: 40, height: 60))
        let head = ShapeGeometry.arrowHead(from: .zero, to: CGPoint(x: 100, y: 0), length: 10)
        XCTAssertLessThan(head.0.x, 100)
        XCTAssertLessThan(head.1.x, 100)
        XCTAssertEqual(head.0.y, -head.1.y, accuracy: 0.001)
    }

    func testTextBoxGrowsWithText() {
        let short = Annotations.textBoxSize(for: "Hi", fontSize: 14)
        let long = Annotations.textBoxSize(for: String(repeating: "Long sentence ", count: 12), fontSize: 14)
        XCTAssertGreaterThan(long.height, short.height)
        XCTAssertLessThanOrEqual(long.width, 292.01)
    }

    func testMarkupOnSelectedText() throws {
        let d = blankDoc(1)
        let page = d.page(at: 0)!
        let selection = try XCTUnwrap(d.findString("Page 1", withOptions: []).first)
        let added = Annotations.markup(selection, subtype: .highlight, color: Annotations.highlightColor)
        XCTAssertFalse(added.isEmpty)
        XCTAssertEqual(page.annotations.first?.type, "Highlight")
        Annotations.markup(selection, subtype: .strikeOut, color: Annotations.strikeColor)
        Annotations.markup(selection, subtype: .underline, color: Annotations.underlineColor)
        let types = Set(try reopened(d).page(at: 0)!.annotations.compactMap(\.type))
        XCTAssertEqual(types, ["Highlight", "StrikeOut", "Underline"])
    }

    func testSignaturePlacement() throws {
        let sig = try XCTUnwrap(SavedSignature.trimmed(strokes: [[CGPoint(x: 40, y: 50), CGPoint(x: 90, y: 70), CGPoint(x: 140, y: 40)]]))
        let d = blankDoc(1)
        let page = d.page(at: 0)!
        XCTAssertNotNil(Annotations.addSignature(sig, to: page, in: CGRect(x: 300, y: 80, width: 200, height: 60)))
        XCTAssertNil(Annotations.addSignature(sig, to: page, in: .zero))
        XCTAssertEqual(try reopened(d).page(at: 0)!.annotations.compactMap(\.type), ["Ink"])
    }
}

/// Where a new signature starts on the page.
final class SignatureSpotTests: XCTestCase {
    private let page = CGRect(x: 0, y: 60, width: 400, height: 520)
    private let area = CGRect(x: 0, y: 50, width: 400, height: 560)

    /// A page of 40 x 52 cells; `full` are the filled parts, in cells.
    private func map(_ full: [CGRect]) throws -> SignatureSpot.InkMap {
        var cells = [Bool](repeating: false, count: 40 * 52)
        for r in full { for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) { cells[y * 40 + x] = true } } }
        return try XCTUnwrap(SignatureSpot.InkMap(columns: 40, rows: 52, filled: cells))
    }

    func testAnEmptyPageGivesTheBottomRightCorner() throws {
        let empty = try map([])
        for ink in [nil, empty] as [SignatureSpot.InkMap?] {
            let r = SignatureSpot.start(page: page, area: area, aspect: 0.35, ink: ink)
            XCTAssertEqual(r.maxX, page.maxX - 24, accuracy: 0.5)
            XCTAssertEqual(r.maxY, page.maxY - 20, accuracy: 0.5)
            XCTAssertEqual(r.height / r.width, 0.35, accuracy: 0.01)
        }
    }

    /// Words at the bottom: the signature goes just above them, still on the right.
    func testWordsAtTheBottomPushItUp() throws {
        let r = SignatureSpot.start(page: page, area: area, aspect: 0.35, ink: try map([CGRect(x: 0, y: 44, width: 40, height: 8)]))
        XCTAssertLessThanOrEqual(r.maxY, page.minY + 440)
        XCTAssertGreaterThan(r.maxY, page.minY + 420)
        XCTAssertEqual(r.maxX, page.maxX - 24, accuracy: 0.5)
    }

    /// Only one free place: it is found, wherever it is.
    func testTheOnlyFreePlaceIsFound() throws {
        let ink = try map([CGRect(x: 0, y: 0, width: 40, height: 10), CGRect(x: 0, y: 20, width: 40, height: 32), CGRect(x: 20, y: 10, width: 20, height: 10)])
        let r = SignatureSpot.start(page: page, area: area, aspect: 0.35, ink: ink)
        XCTAssertTrue(CGRect(x: 0, y: page.minY + 100, width: 200, height: 100).contains(r), "\(r)")
    }

    func testAFullPageOrAStrangeShapeStaysOnThePage() throws {
        let full = try map([CGRect(x: 0, y: 0, width: 40, height: 52)])
        for aspect in [0.05, 0.35, 1, 4, 0, CGFloat.nan] as [CGFloat] {
            let r = SignatureSpot.start(page: page, area: area, aspect: aspect, ink: full)
            XCTAssertTrue(page.contains(r) && r.width >= 1 && r.height >= 1, "\(aspect): \(r)")
        }
    }

    /// Zoomed in, or a page that goes on below the screen: only the part in sight counts.
    func testOnlyTheShownPartIsUsed() {
        let r = SignatureSpot.start(page: CGRect(x: -200, y: -300, width: 900, height: 1200), area: area, aspect: 0.35, ink: nil)
        XCTAssertTrue(area.contains(r), "\(r)")
        XCTAssertTrue(area.contains(SignatureSpot.start(page: .zero, area: area, aspect: 0.35, ink: nil)))
    }

    func testADraggedSignatureCannotGetLost() {
        let screen = CGSize(width: 400, height: 600)
        let r = CGRect(x: 100, y: 100, width: 100, height: 40)
        XCTAssertEqual(SignatureSpot.kept(r, in: screen), r)
        XCTAssertEqual(SignatureSpot.kept(r.offsetBy(dx: 900, dy: -900), in: screen), CGRect(x: 350, y: -20, width: 100, height: 40))
    }

    /// The real sample pages, drawn: what is found there is free of words, also on a turned page.
    func testTheSamplePagesGetAFreePlace() throws {
        for sample in SampleDocuments.all() {
            let doc = try XCTUnwrap(PDFDocument(data: sample.data))
            for i in 0..<doc.pageCount {
                for turn in [0, 90] {
                    let page = try XCTUnwrap(doc.page(at: i))
                    page.rotation = turn
                    let box = page.bounds(for: .cropBox), ink = try XCTUnwrap(SignatureSpot.ink(of: page))
                    let wide = turn == 0 ? box.width : box.height, high = turn == 0 ? box.height : box.width
                    let frame = CGRect(x: 0, y: 0, width: 400, height: 400 * high / wide)
                    XCTAssertGreaterThan(ink.share(of: CGRect(x: 0, y: 0, width: 1, height: 1)), 0.005, "no words seen")
                    let r = SignatureSpot.start(page: frame, area: frame, aspect: 0.35, ink: ink)
                    let part = CGRect(x: r.minX / frame.width, y: r.minY / frame.height, width: r.width / frame.width, height: r.height / frame.height)
                    XCTAssertEqual(ink.share(of: part), 0, "page \(i) turned \(turn): on top of words")
                }
            }
        }
    }

    /// A second signature does not land on the first one.
    func testASecondSignatureFindsItsOwnPlace() throws {
        let page = blankDoc(1).page(at: 0)!
        let sig = try XCTUnwrap(SavedSignature.trimmed(strokes: [[CGPoint(x: 40, y: 50), CGPoint(x: 90, y: 70), CGPoint(x: 140, y: 40)]]))
        let box = page.bounds(for: .cropBox)
        let frame = CGRect(origin: .zero, size: box.size)
        let first = SignatureSpot.start(page: frame, area: frame, aspect: sig.aspect, ink: SignatureSpot.ink(of: page))
        Annotations.addSignature(sig, to: page, in: CGRect(x: first.minX, y: box.height - first.maxY, width: first.width, height: first.height))
        let second = SignatureSpot.start(page: frame, area: frame, aspect: sig.aspect, ink: SignatureSpot.ink(of: page))
        XCTAssertNotEqual(first, second)
    }
}

/// Picking up again what was put on a page.
final class PageMarksTests: XCTestCase {
    private func signed(turn: Int = 0) throws -> (PDFDocument, PDFPage, SavedSignature) {
        let sig = try XCTUnwrap(SavedSignature.trimmed(strokes: [[CGPoint(x: 40, y: 50), CGPoint(x: 90, y: 70), CGPoint(x: 140, y: 40)]]))
        let d = blankDoc(2)
        let page = d.page(at: 0)!
        page.rotation = turn
        let tall = turn % 180 != 0
        Annotations.addSignature(sig, to: page, in: CGRect(x: 300, y: 80, width: tall ? 60 : 200, height: tall ? 200 : 60))
        return (d, page, sig)
    }

    /// The strokes come back in the same shape, also from a saved file and on a turned page.
    func testASignatureIsReadBack() throws {
        for turn in [0, 90, 180, 270] {
            for again in [false, true] {
                let (made, _, sig) = try signed(turn: turn)
                let d = again ? try reopened(made) : made
                let page = d.page(at: 0)!
                let a = try XCTUnwrap(PageMarks.mark(at: CGPoint(x: 330, y: 110), on: page, reach: 0, handyOnly: true), "turn \(turn) again \(again)")
                let back = try XCTUnwrap(PageMarks.signature(from: a, on: page), "turn \(turn) again \(again)")
                XCTAssertEqual(back.canvas.width, 200, accuracy: 1)
                let first = try XCTUnwrap(back.strokes.first?.first), last = try XCTUnwrap(back.strokes.first?.last)
                XCTAssertLessThan(first.x, last.x, "mirrored: turn \(turn)")
                XCTAssertGreaterThan(first.y, last.y, "upside down: turn \(turn)")
                XCTAssertEqual(back.strokes.first?.count, sig.strokes.first?.count)
            }
        }
    }

    func testMovingToAnotherPageAndSaving() throws {
        let (d, page, _) = try signed()
        let other = d.page(at: 1)!
        let a = page.annotations[0], sig = try XCTUnwrap(PageMarks.signature(from: a, on: page))
        PageMarks.move(a, from: page, to: other, in: CGRect(x: 50, y: 400, width: 300, height: 90), signature: sig, lineWidth: 2)
        let saved = try reopened(d)
        XCTAssertTrue(saved.page(at: 0)!.annotations.isEmpty)
        let moved = try XCTUnwrap(saved.page(at: 1)!.annotations.first)
        XCTAssertEqual(moved.bounds.midX, 200, accuracy: 3)
        XCTAssertEqual(moved.bounds.midY, 445, accuracy: 3)
        XCTAssertEqual(moved.border?.lineWidth ?? 0, 3, accuracy: 0.2)
    }

    /// A text from a saved file is drawn in its new place, and no longer in the old one.
    func testAMovedTextIsDrawnInItsNewPlace() throws {
        let first = blankDoc(1)
        Annotations.addTextBox("Paid in full", at: CGPoint(x: 100, y: 300), on: first.page(at: 0)!, color: .black, fontSize: 24)
        let d = try reopened(first)
        let page = d.page(at: 0)!
        let a = try XCTUnwrap(PageMarks.mark(at: CGPoint(x: 120, y: 290), on: page, reach: 4, handyOnly: true))
        XCTAssertNotNil(PageMarks.picture(of: a, on: page, scale: 2))
        let size = a.bounds.size
        PageMarks.move(a, from: page, to: page, in: CGRect(x: 300, y: 500, width: size.width, height: size.height), signature: nil, lineWidth: 1)
        let shown = try reopened(d).page(at: 0)!
        let box = shown.bounds(for: .cropBox), ink = try XCTUnwrap(SignatureSpot.ink(of: shown))
        func share(_ r: CGRect) -> CGFloat {
            ink.share(of: CGRect(x: r.minX / box.width, y: (box.height - r.maxY) / box.height, width: r.width / box.width, height: r.height / box.height))
        }
        XCTAssertGreaterThan(share(CGRect(x: 300, y: 500, width: size.width, height: size.height)), 0.1, "not drawn in the new place")
        XCTAssertEqual(share(CGRect(x: 90, y: 260, width: 190, height: 50)), 0, "still drawn in the old place")
    }

    func testWhatStaysFixed() throws {
        let d = blankDoc(1), page = d.page(at: 0)!
        PDFOps.addWatermark("Draft", to: d)
        XCTAssertNil(PageMarks.mark(at: CGPoint(x: 306, y: 396), on: page, reach: 0, handyOnly: false), "the watermark moves")
        Annotations.addShape(.rectangle, from: CGPoint(x: 50, y: 50), to: CGPoint(x: 400, y: 400), on: page, color: .red, width: 2)
        XCTAssertNotNil(PageMarks.mark(at: CGPoint(x: 100, y: 100), on: page, reach: 0, handyOnly: false))
        XCTAssertNil(PageMarks.mark(at: CGPoint(x: 100, y: 100), on: page, reach: 0, handyOnly: true), "a box must not stop the page from scrolling")
    }
}

final class ScanWorkTests: XCTestCase {
    func testCornersMustGoRound() {
        XCTAssertTrue(ScanCorners.whole.isUsable)
        XCTAssertEqual(ScanCorners.whole.area, 1, accuracy: 0.001)
        var crossed = ScanCorners.whole
        crossed.topLeft = CGPoint(x: 1, y: 0)
        crossed.topRight = .zero
        XCTAssertFalse(crossed.isUsable)
        var thin = ScanCorners.whole
        thin.bottomLeft = CGPoint(x: 0, y: 0.01)
        thin.bottomRight = CGPoint(x: 1, y: 0.01)
        XCTAssertFalse(thin.isUsable)
    }

    func testAStripOfTheTableIsNotPaper() {
        let strip = ScanCorners(topLeft: CGPoint(x: 0, y: 0.72), topRight: CGPoint(x: 1, y: 0.75), bottomRight: CGPoint(x: 1, y: 1), bottomLeft: CGPoint(x: 0, y: 1))
        XCTAssertTrue(strip.isUsable)
        XCTAssertFalse(strip.looksLikePaper)
        XCTAssertTrue(ScanCorners.whole.looksLikePaper)
        let sheet = ScanCorners(topLeft: CGPoint(x: 0.15, y: 0.1), topRight: CGPoint(x: 0.9, y: 0.12), bottomRight: CGPoint(x: 0.85, y: 0.9), bottomLeft: CGPoint(x: 0.1, y: 0.88))
        XCTAssertTrue(sheet.looksLikePaper)
        XCTAssertTrue(sheet.trimmed.isUsable)
        XCTAssertLessThan(sheet.trimmed.area, sheet.area)
    }

    func testStraightenTurnAndLooks() {
        let photo = ScanWork.upright(ScanWork.samplePhoto)
        XCTAssertEqual(photo.size, CGSize(width: 1200, height: 1600))
        let half = ScanCorners(topLeft: .zero, topRight: CGPoint(x: 1, y: 0), bottomRight: CGPoint(x: 1, y: 0.5), bottomLeft: CGPoint(x: 0, y: 0.5))
        for look in ScanLook.allCases {
            let flat = ScanWork.render(photo, corners: half, quarterTurns: 0, look: look)
            XCTAssertEqual(flat.size.width, 1200, accuracy: 8, look.rawValue)
            XCTAssertEqual(flat.size.height, 800, accuracy: 8, look.rawValue)
        }
        let turned = ScanWork.render(photo, corners: .whole, quarterTurns: 1, look: .original)
        XCTAssertEqual(turned.size, CGSize(width: 1600, height: 1200))
        XCTAssertEqual(ScanWork.upright(photo, longest: 800).size, CGSize(width: 600, height: 800))
    }

    func testAPhotoBecomesAPageOfAPDF() async throws {
        let page = await ScanWork.page(from: ScanWork.samplePhoto)
        XCTAssertTrue(page.corners.isUsable)
        let data = try XCTUnwrap(Converters.pdf(fromPictures: [page.picture]))
        XCTAssertEqual(PDFDocument(data: data)?.pageCount, 1)
    }
}

final class TurnedPageTests: XCTestCase {
    /// The shown bottom-left and top-left corners land on the right corners of the page.
    func testUprightTransform() {
        let size = CGSize(width: 20, height: 100)
        let quarter = Annotations.uprightTransform(turn: 90, size: size)
        XCTAssertEqual(CGPoint(x: 0, y: 0).applying(quarter), CGPoint(x: 20, y: 0))
        XCTAssertEqual(CGPoint(x: 100, y: 20).applying(quarter), CGPoint(x: 0, y: 100))
        let threeQuarters = Annotations.uprightTransform(turn: 270, size: size)
        XCTAssertEqual(CGPoint(x: 0, y: 0).applying(threeQuarters), CGPoint(x: 0, y: 100))
        XCTAssertEqual(CGPoint(x: 100, y: 20).applying(threeQuarters), CGPoint(x: 20, y: 0))
        let half = Annotations.uprightTransform(turn: 180, size: size)
        XCTAssertEqual(CGPoint(x: 0, y: 0).applying(half), CGPoint(x: 20, y: 100))
    }

    func testTextBoxStartsWhereTapped() throws {
        let d = blankDoc(1)
        let page = d.page(at: 0)!
        page.rotation = 90
        let a = try XCTUnwrap(Annotations.addTextBox("Hello there", at: CGPoint(x: 100, y: 200), on: page, color: .black))
        XCTAssertEqual(a.bounds.origin, CGPoint(x: 100, y: 200))
        XCTAssertGreaterThan(a.bounds.height, a.bounds.width)
    }

    func testBoldAndBigTextNeedMoreRoom() {
        let plain = Annotations.textBoxSize(for: "Paid in full", fontSize: 14)
        let bold = Annotations.textBoxSize(for: "Paid in full", fontSize: 14, bold: true)
        let big = Annotations.textBoxSize(for: "Paid in full", fontSize: 24)
        XCTAssertGreaterThan(bold.width, plain.width)
        XCTAssertGreaterThan(big.height, plain.height)
        XCTAssertEqual(TextSize.allCases.map(\.rawValue), [11, 14, 18, 24])
        XCTAssertEqual(InkColor.allCases.count, 7)
    }

    func testFontSizeFitsTheLine() {
        XCTAssertEqual(Annotations.fontSize(forLineHeight: 12), 10)
        XCTAssertEqual(Annotations.fontSize(forLineHeight: 28.8), 24)
        XCTAssertEqual(Annotations.fontSize(forLineHeight: 1), 6)
        XCTAssertEqual(Annotations.fontSize(forLineHeight: 500), 72)
    }

    func testALineOfThePageIsFoundAndChanged() throws {
        let d = blankDoc(1)
        let page = d.page(at: 0)!
        let whole = try XCTUnwrap(page.selection(for: page.bounds(for: .mediaBox)))
        let first = try XCTUnwrap(whole.selectionsByLine().first)
        let box = first.bounds(for: page)
        let found = try XCTUnwrap(Annotations.line(at: CGPoint(x: box.midX, y: box.midY), on: page))
        XCTAssertEqual(found.text, "Page 1")
        XCTAssertNil(Annotations.line(at: CGPoint(x: 400, y: 100), on: page), "empty paper has no line")

        let made = Annotations.replaceLine(in: found.bounds, with: "Page 1 of Amit", on: page, color: .black)
        XCTAssertEqual(made.count, 2)
        XCTAssertEqual(made[0].userName, Annotations.textCoverName)
        XCTAssertTrue(made[0].bounds.contains(found.bounds), "the cover hides the whole old line")
        XCTAssertEqual(made[1].contents, "Page 1 of Amit")
        XCTAssertGreaterThanOrEqual(made[1].bounds.width, found.bounds.width)

        // Tapping the changed line again gives the new words, not the covered ones.
        let again = try XCTUnwrap(Annotations.line(at: CGPoint(x: box.midX, y: box.midY), on: page))
        XCTAssertEqual(again.text, "Page 1 of Amit")

        // It survives saving.
        let saved = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(d.dataRepresentation())))
        let kept = saved.page(at: 0)!.annotations.compactMap(\.contents)
        XCTAssertTrue(kept.contains("Page 1 of Amit"))
    }

    func testAnEmptyTextOnlyCoversTheLine() {
        let d = blankDoc(1)
        let page = d.page(at: 0)!
        let made = Annotations.replaceLine(in: CGRect(x: 72, y: 700, width: 80, height: 24), with: "  ", on: page, color: .black)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(made[0].userName, Annotations.textCoverName)
        XCTAssertTrue(Annotations.replaceLine(in: .zero, with: "x", on: page, color: .black).isEmpty)
    }

    func testPaperColourOfAWhitePageIsWhite() {
        let d = blankDoc(1)
        let page = d.page(at: 0)!
        var white: CGFloat = 0
        Annotations.paperColor(near: CGRect(x: 300, y: 300, width: 50, height: 12), on: page).getWhite(&white, alpha: nil)
        XCTAssertGreaterThan(white, 0.95)
    }
}

final class SignatureTests: XCTestCase {

    func testTrimMovesStrokesToOrigin() throws {
        let sig = try XCTUnwrap(SavedSignature.trimmed(strokes: [[CGPoint(x: 100, y: 200), CGPoint(x: 300, y: 260)], [CGPoint(x: 5, y: 5)]], padding: 10))
        XCTAssertEqual(sig.strokes.count, 1, "single taps are dropped")
        XCTAssertEqual(sig.strokes[0][0], CGPoint(x: 10, y: 10))
        XCTAssertEqual(sig.canvas, CGSize(width: 220, height: 80))
        XCTAssertEqual(sig.aspect, 80.0 / 220.0, accuracy: 0.0001)
        XCTAssertNil(SavedSignature.trimmed(strokes: []))
        XCTAssertNil(SavedSignature.trimmed(strokes: [[CGPoint(x: 1, y: 1)]]))
    }

    func testStoreRoundTrip() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "pdfeditor-tests-\(UUID().uuidString)"))
        XCTAssertNil(SignatureStore.load(defaults))
        let sig = SavedSignature(strokes: [[CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)]], canvas: CGSize(width: 10, height: 5))
        SignatureStore.save(sig, defaults)
        XCTAssertEqual(SignatureStore.load(defaults), sig)
        SignatureStore.clear(defaults)
        XCTAssertNil(SignatureStore.load(defaults))
    }
}

final class EditHistoryTests: XCTestCase {

    private func d(_ s: String) -> Data { Data(s.utf8) }

    func testUndoRedo() {
        var h = EditHistory()
        XCTAssertFalse(h.canUndo)
        h.record(d("A"))          // A -> B
        h.record(d("B"))          // B -> C
        XCTAssertEqual(h.undo(current: d("C")), d("B"))
        XCTAssertEqual(h.undo(current: d("B")), d("A"))
        XCTAssertNil(h.undo(current: d("A")))
        XCTAssertEqual(h.redo(current: d("A")), d("B"))
        XCTAssertTrue(h.canRedo)
        h.record(d("B"))          // a new edit clears redo
        XCTAssertFalse(h.canRedo)
        h.reset()
        XCTAssertFalse(h.canUndo)
    }

    func testLimitDropsOldest() {
        var h = EditHistory(limit: 3)
        for s in ["1", "2", "3", "4", "5"] { h.record(d(s)) }
        XCTAssertEqual(h.undoStack, [d("3"), d("4"), d("5")])
    }
}

final class FormAndSampleTests: XCTestCase {

    func testSamplesAreValidPDFs() {
        let samples = SampleDocuments.all()
        XCTAssertEqual(samples.map(\.name), ["Service Agreement", "Invoice INV-2207", "Meeting Notes"])
        for s in samples {
            let doc = PDFDocument(data: s.data)
            XCTAssertNotNil(doc, s.name)
            XCTAssertGreaterThan(doc?.pageCount ?? 0, 0, s.name)
        }
        XCTAssertEqual(PDFDocument(data: samples[0].data)?.pageCount, 2)
        XCTAssertTrue(PDFDocument(data: samples[1].data)?.string?.contains("INV-2207") ?? false)
    }

    func testContractHasFillableFieldsThatSave() throws {
        let doc = try XCTUnwrap(PDFDocument(data: SampleDocuments.contract().data))
        let fields = FormFields.all(in: doc)
        XCTAssertEqual(fields.map(\.name), ["client_name", "start_date", "agree_terms"])
        XCTAssertEqual(fields.map(\.isCheckbox), [false, false, true])
        XCTAssertEqual(fields[0].displayName, "Client name")

        fields[0].annotation.widgetStringValue = "Jordan Lee"
        let saved = FormFields.all(in: try reopened(doc))
        XCTAssertEqual(saved.first?.annotation.widgetStringValue, "Jordan Lee")
    }

    func testListAndRadioFieldsCountAsChanges() {
        let doc = blankDoc(1)
        let list = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 100, height: 20), forType: .widget, withProperties: nil)
        list.widgetFieldType = .choice
        list.fieldName = "country"
        list.choices = ["India", "France"]
        list.widgetStringValue = "India"
        doc.page(at: 0)!.addAnnotation(list)
        let before = FormFields.values(in: doc)
        list.widgetStringValue = "France"
        XCTAssertNotEqual(FormFields.values(in: doc), before)
    }
}

@MainActor
final class LibraryStoreTests: XCTestCase {

    func testFreePlanLimit() {
        XCTAssertTrue(FreePlan.canAdd(count: 2, isPro: false))
        XCTAssertFalse(FreePlan.canAdd(count: 3, isPro: false))
        XCTAssertTrue(FreePlan.canAdd(count: 300, isPro: true))
    }

    func testSafeName() {
        XCTAssertEqual(FileNames.safe("a/b:c"), "a-b-c")
        XCTAssertEqual(FileNames.safe("  Lease.PDF "), "Lease")
        XCTAssertEqual(FileNames.safe("   "), "Document")
        XCTAssertEqual(FileNames.safe(".pdf"), "Document")
    }

    func testSaveUniqueRenameDuplicateDelete() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdfeditor-\(UUID().uuidString)")
        let store = LibraryStore(directory: dir, arguments: [])
        let data = try XCTUnwrap(blankDoc(2).dataRepresentation())
        let a = try XCTUnwrap(store.save(data, name: "Invoice"))
        let b = try XCTUnwrap(store.save(data, name: "Invoice"))
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(b.lastPathComponent, "Invoice 2.pdf")
        XCTAssertEqual(store.docs.count, 2)
        XCTAssertEqual(store.docs.first?.pageCount, 2)

        store.rename(store.docs.first { $0.url == b }!, to: "Receipt")
        XCTAssertTrue(store.docs.contains { $0.name == "Receipt" })
        XCTAssertNotNil(store.duplicate(store.docs.first { $0.name == "Receipt" }!))
        XCTAssertTrue(store.docs.contains { $0.name == "Receipt copy" })
        store.delete(store.docs.first { $0.name == "Receipt" }!)
        XCTAssertEqual(store.docs.count, 2)
    }

    func testFailedSaveIsKeptUntilItWorks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdfeditor-\(UUID().uuidString)")
        let store = LibraryStore(directory: dir, arguments: [])
        let url = try XCTUnwrap(store.save(try XCTUnwrap(blankDoc(1).dataRepresentation()), name: "Form"))
        try FileManager.default.removeItem(at: dir)
        let changed = try XCTUnwrap(blankDoc(2).dataRepresentation())
        XCTAssertFalse(store.overwrite(url, with: changed))
        store.keepUnsaved(changed, for: url)
        XCTAssertEqual(store.unsavedData(for: url), changed)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store.retrySave()
        XCTAssertNil(store.unsavedData(for: url))
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 2)
    }

    func testSaveErrorWaitsForWhatCoversThePage() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdfeditor-\(UUID().uuidString)")
        let store = LibraryStore(directory: dir, arguments: [])
        store.editorCover = .toolSheet
        store.keepUnsaved(Data([1]), for: dir.appendingPathComponent("A.pdf"))
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertTrue(store.showSaveErrorInSheet)
        XCTAssertFalse(store.showSaveError)
        // The sheet closes before the alert was answered.
        store.editorCover = .none
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertFalse(store.showSaveErrorInSheet)
        XCTAssertTrue(store.showSaveError)
    }

    func testPlansAndWhatTheyCharge() {
        XCTAssertEqual(PlanInfo.samples.map(\.id), ProStore.productIDs)
        XCTAssertEqual(PlanInfo.samples.map(\.price), ["$0.99", "$1.99", "$3.99", "$15.00"])
        XCTAssertEqual(PlanInfo.samples.filter(\.isPass).map(\.title), ["7-Day Pass"])
        for plan in PlanInfo.samples {
            XCTAssertEqual(plan.trial, plan.isPass ? nil : "7-day free trial", plan.id)
            XCTAssertTrue(plan.terms.hasPrefix(plan.isPass ? "$1.99 today" : "7 days free, then \(plan.price) \(plan.period) from day 8."), plan.terms)
            XCTAssertEqual(plan.terms.contains("does not renew"), plan.isPass)
        }
    }

    func testPassLastsFourteenDaysAndAddsUp() {
        let day = 86_400.0, start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(Pass.end(boughtOn: []))
        XCTAssertEqual(Pass.end(boughtOn: [start]), start.addingTimeInterval(7 * day))
        XCTAssertEqual(Pass.end(boughtOn: [start.addingTimeInterval(4 * day), start]), start.addingTimeInterval(14 * day))
        XCTAssertEqual(Pass.end(boughtOn: [start, start.addingTimeInterval(30 * day)]), start.addingTimeInterval(37 * day))
    }

    func testOnlyBackupsStayFreeInTools() {
        XCTAssertEqual(ConvertTool.allCases.filter { !$0.isPro }, [.backup, .restore])
    }

    func testRestoreMessage() {
        XCTAssertNil(ProStore.restoreMessage(paid: true, error: nil))
        XCTAssertNil(ProStore.restoreMessage(paid: false, error: StoreKitError.userCancelled))
        XCTAssertEqual(ProStore.restoreMessage(paid: false, error: nil), "No purchase was found for this Apple ID.")
        XCTAssertEqual(ProStore.restoreMessage(paid: false, error: URLError(.notConnectedToInternet))?.contains("App Store"), true)
    }

    func testEmptyNameKeepsTheOldOne() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdfeditor-\(UUID().uuidString)")
        let store = LibraryStore(directory: dir, arguments: [])
        store.save(try XCTUnwrap(blankDoc(1).dataRepresentation()), name: "Lease")
        store.rename(store.docs[0], to: "  ")
        XCTAssertEqual(store.docs.map(\.name), ["Lease"])
    }

    func testLockedFilesAreFlagged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdfeditor-\(UUID().uuidString)")
        let store = LibraryStore(directory: dir, arguments: [])
        store.save(try XCTUnwrap(PDFOps.data(of: blankDoc(1), password: "1234")), name: "Secret")
        XCTAssertEqual(store.docs.first?.isLocked, true)
    }

    func testSampleDataSeedsThreeDocuments() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdfeditor-\(UUID().uuidString)")
        let store = LibraryStore(directory: dir, arguments: ["-sampleData"])
        XCTAssertEqual(store.docs.count, 3)
    }
}
