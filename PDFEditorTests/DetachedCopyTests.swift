import PDFKit
import XCTest
@testable import PDFEditor

/// Pages are taken from a separate copy, so the document on screen keeps its own form fields.
final class DetachedCopyTests: XCTestCase {

    func testSplittingAFormLeavesTheOriginalWhole() throws {
        let doc = try XCTUnwrap(PDFDocument(data: SampleDocuments.contract().data))
        let fieldsBefore = FormFields.all(in: doc).count
        XCTAssertGreaterThan(fieldsBefore, 0, "the sample has form fields on its first page")
        let firstPage = try XCTUnwrap(doc.page(at: 0))

        var parts: (PDFDocument, PDFDocument)? = PDFOps.split(doc, after: 1)
        XCTAssertEqual(parts?.0.pageCount, 1)
        XCTAssertEqual(parts?.1.pageCount, 1)
        XCTAssertEqual(FormFields.all(in: try XCTUnwrap(parts?.0)).count, fieldsBefore, "the form went into part 1")
        XCTAssertNotNil(parts?.0.dataRepresentation())
        // The parts go away, as when the sheet closes.
        parts = nil

        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertEqual(FormFields.all(in: doc).count, fieldsBefore)
        XCTAssertTrue(doc.page(at: 0) === firstPage, "the page on screen is still the same page")
        // The original can still be drawn and saved.
        let picture = firstPage.thumbnail(of: CGSize(width: 200, height: 260), for: .mediaBox)
        XCTAssertGreaterThan(picture.size.width, 0)
        XCTAssertNotNil(doc.dataRepresentation())
    }

    func testAProtectedPDFIsCopiedToo() throws {
        let plain = try XCTUnwrap(PDFDocument(data: SampleDocuments.contract().data))
        let data = try XCTUnwrap(PDFOps.data(of: plain, password: "abc123"))
        let doc = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertTrue(doc.isLocked)
        XCTAssertTrue(doc.unlock(withPassword: "abc123"))
        let copy = PDFOps.detached(doc, password: "abc123")
        XCTAssertFalse(copy === doc, "the editor and the page pictures would share one document")
        XCTAssertFalse(copy.isLocked)
        XCTAssertEqual(copy.pageCount, doc.pageCount)
        XCTAssertGreaterThan(copy.page(at: 0)?.string?.count ?? 0, 0)
        let (a, b) = PDFOps.split(doc, after: 1, password: "abc123")
        XCTAssertEqual(a.pageCount, 1)
        XCTAssertEqual(b.pageCount, 1)
        XCTAssertGreaterThan(a.page(at: 0)?.string?.count ?? 0, 0)
    }

    func testDetachedIsADifferentDocumentWithTheSamePages() throws {
        let doc = try XCTUnwrap(PDFDocument(data: SampleDocuments.contract().data))
        let copy = PDFOps.detached(doc)
        XCTAssertFalse(copy === doc)
        XCTAssertEqual(copy.pageCount, doc.pageCount)
        XCTAssertFalse(copy.page(at: 0) === doc.page(at: 0))
        // Changes made on the page but not yet saved are in the copy too.
        _ = Annotations.addTextBox("Draft", at: CGPoint(x: 100, y: 300), on: try XCTUnwrap(doc.page(at: 0)), color: .black)
        let later = PDFOps.detached(doc)
        XCTAssertTrue(later.page(at: 0)?.annotations.contains { $0.contents == "Draft" } ?? false)
        XCTAssertEqual(PDFOps.extract(doc, pages: [1, 0]).pageCount, 2)
    }
}
