import PDFKit
import XCTest
@testable import PDFEditor

final class TextEditingTests: XCTestCase {

    private func doc(_ draw: (CGRect) -> Void) -> PDFDocument {
        let data = UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
            ctx.beginPage()
            draw(PDFOps.letter)
        }
        return PDFDocument(data: data)!
    }

    private func lineBox(_ page: PDFPage, containing words: String) throws -> CGRect {
        let whole = try XCTUnwrap(page.selection(for: page.bounds(for: .mediaBox)))
        let line = try XCTUnwrap(whole.selectionsByLine().first { ($0.string ?? "").contains(words) })
        return line.bounds(for: page)
    }

    func testParagraphLinesGoTogetherButShortRowsStayApart() {
        // Three wide lines of a paragraph, then two short rows of a table. y grows upwards.
        let lines: [CGRect] = [
            CGRect(x: 72, y: 700, width: 460, height: 12),
            CGRect(x: 72, y: 684, width: 455, height: 12),
            CGRect(x: 72, y: 668, width: 200, height: 12),
            CGRect(x: 72, y: 600, width: 90, height: 12),
            CGRect(x: 72, y: 584, width: 110, height: 12),
        ]
        XCTAssertEqual(TextEditing.paragraph(around: 1, lines: lines, pageWidth: 612), 0...2)
        XCTAssertEqual(TextEditing.paragraph(around: 2, lines: lines, pageWidth: 612), 0...2)
        XCTAssertEqual(TextEditing.paragraph(around: 3, lines: lines, pageWidth: 612), 3...3)
        XCTAssertEqual(TextEditing.paragraph(around: 4, lines: lines, pageWidth: 612), 4...4)
        XCTAssertEqual(TextEditing.paragraph(around: 9, lines: lines, pageWidth: 612), 9...9)
        // A heading in a bigger size is not part of the paragraph under it.
        let withHeading: [CGRect] = [CGRect(x: 72, y: 716, width: 400, height: 22)] + lines
        XCTAssertEqual(TextEditing.paragraph(around: 1, lines: withHeading, pageWidth: 612), 1...3)
    }

    func testFontSizeAndFace() {
        XCTAssertEqual(TextEditing.fontSize(reported: 11, lineHeight: 13.2), 11)
        XCTAssertEqual(TextEditing.fontSize(reported: 1, lineHeight: 12), 10, "a size that cannot be right is not used")
        XCTAssertEqual(TextEditing.fontSize(reported: nil, lineHeight: 24), 20)
        XCTAssertTrue(TextEditing.font(likeName: "TimesNewRomanPS-BoldMT", size: 12, bold: true, italic: false).familyName.contains("Times"))
        XCTAssertTrue(TextEditing.isBold(TextEditing.font(likeName: "Helvetica-Bold", size: 12, bold: true, italic: false)))
        XCTAssertFalse(TextEditing.isBold(TextEditing.font(likeName: nil, size: 12, bold: false, italic: false)))
        XCTAssertTrue(TextEditing.font(likeName: "CourierNewPSMT", size: 12, bold: false, italic: false).familyName.contains("Courier"))
        let plain = UIFont.systemFont(ofSize: 15)
        XCTAssertTrue(TextEditing.isBold(TextEditing.with(plain, bold: true, italic: false)))
        XCTAssertFalse(TextEditing.isBold(TextEditing.with(TextEditing.with(plain, bold: true, italic: false), bold: false, italic: false)))
        XCTAssertEqual(TextEditing.with(plain, bold: true, italic: false).pointSize, 15)
    }

    func testTheFontIsFoundByMeasuringTheLine() {
        let words = "Quarterly sales report for the board"
        func width(_ font: UIFont) -> CGFloat { (words as NSString).size(withAttributes: [.font: font]).width }
        let bold = UIFont.boldSystemFont(ofSize: 14)
        XCTAssertTrue(TextEditing.isBold(TextEditing.face(fitting: words, width: width(bold), size: 14)))
        let plain = TextEditing.face(fitting: words, width: width(UIFont.systemFont(ofSize: 14)), size: 14)
        XCTAssertFalse(TextEditing.isBold(plain))
        XCTAssertFalse(plain.familyName.contains("Times"))
        if let times = UIFont(name: "Times New Roman", size: 14) {
            XCTAssertTrue(TextEditing.face(fitting: words, width: width(times), size: 14).familyName.contains("Times"))
        }
        if let courier = UIFont(name: "Courier New", size: 14) {
            XCTAssertTrue(TextEditing.face(fitting: words, width: width(courier), size: 14).familyName.contains("Courier"))
        }
        XCTAssertEqual(TextEditing.face(fitting: "", width: 0, size: 9).pointSize, 9)
    }

    func testScalingGoesThereAndBack() {
        let text = NSAttributedString(string: "Hello", attributes: [.font: UIFont.boldSystemFont(ofSize: 10)])
        let big = TextEditing.scaled(text, by: 2.5)
        XCTAssertEqual((big.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize, 25)
        let back = TextEditing.scaled(big, by: 1 / 2.5)
        let font = try? XCTUnwrap(back.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertEqual(font?.pointSize ?? 0, 10, accuracy: 0.01)
        XCTAssertTrue(font.map(TextEditing.isBold) ?? false)
    }

    func testALineIsPickedWithItsSizeAndChangedInPlace() throws {
        let d = doc { _ in
            ("Invoice number 4471" as NSString).draw(at: CGPoint(x: 72, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
            ("Total due" as NSString).draw(at: CGPoint(x: 72, y: 300), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 12)])
        }
        let page = d.page(at: 0)!
        let box = try lineBox(page, containing: "Invoice number")
        let block = try XCTUnwrap(TextEditing.block(at: CGPoint(x: box.midX, y: box.midY), on: page))
        XCTAssertEqual(block.text.string, "Invoice number 4471")
        XCTAssertNil(block.old)
        XCTAssertFalse(block.fromScan)
        let size = try XCTUnwrap(block.text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont).pointSize
        XCTAssertEqual(size, 18, accuracy: 3.5, "the size follows the line")
        XCTAssertFalse(try XCTUnwrap(block.text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont).familyName.contains("Times"), "the line is not set in a serif font")
        XCTAssertNil(TextEditing.block(at: CGPoint(x: 400, y: 80), on: page), "empty paper has no text")

        // Put words in the middle, one of them bold and blue.
        let changed = NSMutableAttributedString(attributedString: block.text)
        changed.insert(NSAttributedString(string: "Amit ", attributes: [
            .font: UIFont.boldSystemFont(ofSize: size), .foregroundColor: UIColor.blue,
        ]), at: 8)
        let made = TextEditing.replace(block, with: changed, on: page, paper: .white)
        XCTAssertEqual(made.count, 2)
        XCTAssertEqual(made[0].userName, Annotations.textCoverName)
        XCTAssertTrue(made[0].bounds.contains(block.bounds), "the cover hides all of the old words")
        XCTAssertEqual(made[1].contents, "Invoice Amit number 4471")
        XCTAssertGreaterThan(made[1].bounds.width, block.bounds.width, "a longer line needs more room")
        XCTAssertEqual(made[1].bounds.maxY, block.bounds.maxY + 2, accuracy: 0.5, "the top stays where it was")

        // Picking it again gives the new words with their styles, and no second cover.
        let again = try XCTUnwrap(TextEditing.block(at: CGPoint(x: box.midX, y: box.midY), on: page))
        XCTAssertEqual(again.text.string, "Invoice Amit number 4471")
        XCTAssertNotNil(again.old)
        XCTAssertTrue(TextEditing.isBold(try XCTUnwrap(again.text.attribute(.font, at: 9, effectiveRange: nil) as? UIFont)))
        let before = page.annotations.count
        let second = TextEditing.replace(again, with: NSAttributedString(string: "Invoice 1", attributes: [.font: UIFont.systemFont(ofSize: size)]), on: page, paper: .white)
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(page.annotations.count, before)

        // The words survive saving and can be picked in the saved file.
        let saved = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(d.dataRepresentation())))
        let savedPage = saved.page(at: 0)!
        XCTAssertTrue(savedPage.annotations.compactMap(\.contents).contains("Invoice 1"))
        let reopened = try XCTUnwrap(TextEditing.block(at: CGPoint(x: box.minX + 10, y: box.midY), on: savedPage))
        XCTAssertEqual(reopened.text.string, "Invoice 1")
    }

    func testRemovingOnlyCovers() throws {
        let d = doc { _ in ("Delete me" as NSString).draw(at: CGPoint(x: 72, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 14)]) }
        let page = d.page(at: 0)!
        let box = try lineBox(page, containing: "Delete me")
        let block = try XCTUnwrap(TextEditing.block(at: CGPoint(x: box.midX, y: box.midY), on: page))
        let made = TextEditing.replace(block, with: NSAttributedString(string: "  "), on: page, paper: .white)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(made[0].userName, Annotations.textCoverName)
    }

    func testAParagraphKeepsItsWidthAndGrowsDown() {
        let block = TextBlock(bounds: CGRect(x: 72, y: 600, width: 300, height: 40), text: NSAttributedString(string: "x"),
                              lineHeight: 12, old: nil, fromScan: false)
        let long = NSAttributedString(string: String(repeating: "More words in the paragraph. ", count: 12),
                                      attributes: [.font: UIFont.systemFont(ofSize: 10)])
        let rect = TextEditing.writtenRect(for: long, block: block, pageBounds: PDFOps.letter)
        XCTAssertEqual(rect.width, 306, accuracy: 0.5)
        XCTAssertGreaterThan(rect.height, 44)
        XCTAssertEqual(rect.maxY, 642, accuracy: 0.5)
        // One line may grow to the right, but not off the page.
        let line = TextBlock(bounds: CGRect(x: 72, y: 600, width: 100, height: 12), text: NSAttributedString(string: "x"),
                             lineHeight: 12, old: nil, fromScan: false)
        let grown = TextEditing.writtenRect(for: long, block: line, pageBounds: PDFOps.letter)
        XCTAssertGreaterThan(grown.width, 104)
        XCTAssertLessThanOrEqual(grown.maxX, PDFOps.letter.maxX)
    }

    func testTextOfAScanIsReadFromItsPicture() async throws {
        // A page that is only a picture of words, as a scanner makes it.
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 1224, height: 1584)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1224, height: 1584))
            ("RECEIPT NUMBER 5521" as NSString).draw(at: CGPoint(x: 140, y: 300), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 64), .foregroundColor: UIColor.black,
            ])
        }
        let d = doc { box in picture.draw(in: box) }
        let page = d.page(at: 0)!
        XCTAssertNil(TextEditing.block(at: CGPoint(x: 200, y: 625), on: page), "the file itself has no text")
        let lines = await TextEditing.readLines(in: try XCTUnwrap(picture.cgImage))
        try XCTSkipIf(lines.isEmpty, "this Mac cannot read text from pictures")
        // The words are drawn 150...182 pt from the top of a 792 pt page.
        let read = await TextEditing.scannedBlock(at: CGPoint(x: 200, y: 792 - 166), on: page)
        let block = try XCTUnwrap(read)
        XCTAssertTrue(block.fromScan)
        XCTAssertTrue(block.text.string.uppercased().contains("RECEIPT"), block.text.string)
        XCTAssertEqual(block.bounds.midY, 792 - 166, accuracy: 14)
    }
}
