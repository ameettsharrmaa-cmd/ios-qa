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
        XCTAssertEqual(Set(QuickAction.toolRow + [.sign, .fill]), Set(QuickAction.allCases))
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
        for expected in ["Ink", "Square", "Circle", "Line", "FreeText", "Text"] {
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

    func testEverySubscriptionStartsWithThreeFreeDays() {
        for plan in PlanInfo.samples {
            XCTAssertEqual(plan.trial, plan.period == "one-time" ? nil : "3-day free trial", plan.id)
        }
    }

    func testRestoreMessage() {
        XCTAssertNil(ProStore.restoreMessage(isPro: true, error: nil))
        XCTAssertNil(ProStore.restoreMessage(isPro: false, error: StoreKitError.userCancelled))
        XCTAssertEqual(ProStore.restoreMessage(isPro: false, error: nil), "No purchase was found for this Apple ID.")
        XCTAssertEqual(ProStore.restoreMessage(isPro: false, error: URLError(.notConnectedToInternet))?.contains("App Store"), true)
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
