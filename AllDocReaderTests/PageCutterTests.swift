import PDFKit
import UIKit
import XCTest
@testable import AllDocReader

/// Word and Excel to PDF: nothing is cut in half at the end of a page, a page break makes a page, and every sheet
/// of a workbook is there.
final class PageCutterTests: RootedTestCase {

    // MARK: Where pages end

    private func rows(_ text: String) -> [PageCutter.Row] {
        text.map { $0 == "." ? .blank : ($0 == "-" ? .line : .ink) }
    }

    private func ranges(_ slices: [PageCutter.Slice]) -> [Range<Int>] { slices.map { $0.rows } }

    func testPagesEndAtEmptyRows() {
        XCTAssertEqual(ranges(PageCutter.slices(rows("xxx..xxx..xxx"), height: 7, margin: 0)), [0..<4, 5..<9, 10..<13])
        XCTAssertEqual(ranges(PageCutter.slices(rows("xxx..x....."), height: 7, margin: 0)), [0..<6], "empty paper at the end is no page")
        XCTAssertEqual(ranges(PageCutter.slices(rows("....."), height: 7, margin: 1)), [0..<5], "an empty document is one page")
        XCTAssertEqual(ranges(PageCutter.slices([], height: 7, margin: 1)), [0..<0])
    }

    func testTablesAreCutBelowALineAndTallThingsStillFit() {
        XCTAssertEqual(ranges(PageCutter.slices(rows("-xx-xx-xx-xx-"), height: 9, margin: 0)), [0..<7, 7..<13])
        let solid = PageCutter.slices(rows(String(repeating: "x", count: 25)), height: 10, margin: 0)
        XCTAssertEqual(ranges(solid), [0..<10, 10..<20, 20..<25], "a thing taller than the paper goes over several pages")
    }

    func testPageBreaksAndMargins() {
        let asked = PageCutter.slices(rows("xx....xx....xx"), height: 20, margin: 2, breaks: [5, 11])
        XCTAssertEqual(asked, [.init(rows: 0..<5, top: 0), .init(rows: 5..<11, top: 2), .init(rows: 11..<14, top: 2)])
        // Every row with something on it is on exactly one page, whatever the size of the paper.
        let text = rows(String(repeating: "xxxx..xx...-xxx-xxx-.xxxxxxxxx..", count: 12))
        for height in 12...60 {
            let parts = PageCutter.slices(text, height: height, margin: 3, breaks: [40, 41, 200])
            var seen = [Int](repeating: 0, count: text.count)
            for part in parts {
                XCTAssertLessThanOrEqual(part.top + part.rows.count, height)
                for row in part.rows { seen[row] += 1 }
            }
            for (row, times) in seen.enumerated() {
                XCTAssertLessThanOrEqual(times, 1)
                if text[row] != .blank { XCTAssertEqual(times, 1, "row \(row) at height \(height)") }
            }
        }
    }

    func testThickAreasAreNotTableLines() {
        let long = (blank: false, long: true)
        XCTAssertEqual(PageCutter.rows([long, (blank: true, long: false), long, long, long, long], thickest: 2), [.line, .blank, .ink, .ink, .ink, .ink])
    }

    // MARK: Whole documents

    @MainActor
    private func pdf(_ data: Data, _ name: String) async throws -> PDFDocument {
        let url = try TestSupport.write(data, name, in: AppPaths.openedDir)
        let made = try await ConversionEngine.officeToPDF(url: url, displayName: name)
        let shown = XCTAttachment(data: made, uniformTypeIdentifier: "com.adobe.pdf")
        shown.name = "cut " + name + ".pdf"
        shown.lifetime = .keepAlways
        add(shown)
        let document = try XCTUnwrap(PDFDocument(data: made))
        for index in 0..<min(document.pageCount, 4) {
            guard let page = document.page(at: index) else { continue }
            let picture = XCTAttachment(image: PDFOpen.image(of: page, width: 700))
            picture.name = "cut \(name) page \(index + 1)"
            picture.lifetime = .keepAlways
            add(picture)
        }
        return document
    }

    /// How often a word is in the text of the whole PDF. More than once: a page also holds text of the next one.
    private func times(_ word: String, in document: PDFDocument) -> Int {
        (document.string ?? "").components(separatedBy: word).count - 1
    }

    /// For each page: how many rows of a 400 x 518 picture of it are pure red.
    private func redRows(_ document: PDFDocument) -> [Int] {
        (0..<document.pageCount).map { index -> Int in
            guard let page = document.page(at: index) else { return 0 }
            let width = 400, height = 518
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            let box = page.bounds(for: .mediaBox)
            pixels.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
                context.scaleBy(x: CGFloat(width) / box.width, y: CGFloat(height) / box.height)
                page.draw(with: .mediaBox, to: context)
            }
            return (0..<height).filter { y in
                (0..<width).contains { x in
                    let at = (y * width + x) * 4
                    return pixels[at] > 200 && pixels[at + 1] < 60 && pixels[at + 2] < 60
                }
            }.count
        }
    }

    /// The fault seen on the iPhone: a signature at the end of a page was cut in half.
    @MainActor
    func testAPictureIsNeverSplitOverTwoPages() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100), format: format).pngData { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        }
        var pages: Set<Int> = []
        var heights: [Int] = []
        for lines in stride(from: 14, through: 38, by: 3) {
            var items: [DocxBuilder.Item] = (1...lines).map { DocxBuilder.text("Paragraph number \($0)") }
            items.append(.image(png, ext: "png", widthPt: 200, heightPt: 100))
            let document = try await pdf(DocxBuilder.build(items), "Signed \(lines).docx")
            let red = redRows(document)
            XCTAssertEqual(red.filter { $0 > 0 }.count, 1, "\(lines) paragraphs: the picture is on \(red)")
            XCTAssertEqual(times("Paragraph number", in: document), lines, "\(lines) paragraphs: every line is there once")
            heights.append(red.max() ?? 0)
            pages.insert(document.pageCount)
        }
        XCTAssertGreaterThan(heights.min() ?? 0, 30, "\(heights)")
        XCTAssertLessThanOrEqual((heights.max() ?? 0) - (heights.min() ?? 0), 2, "the whole picture every time: \(heights)")
        XCTAssertGreaterThan(pages.count, 1, "the picture came close to the end of a page: \(pages)")
    }

    private func grey(_ page: PDFPage) -> [UInt8] {
        let box = page.bounds(for: .mediaBox)
        let width = Int(box.width), height = Int(box.height)
        var pixels = [UInt8](repeating: 255, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            page.draw(with: .mediaBox, to: context)
        }
        return pixels
    }

    /// Each page is asked for on its own. It must show exactly what the tall page shows there: not a point higher or
    /// lower, or the tails of the letters are lost at the end of the page.
    @MainActor
    func testPagesShowExactlyTheirPartOfTheDocument() async throws {
        let table = DocxBuilder.Item.table((1...60).map { ["gypsy \($0)", "jumpy page \($0)"] })
        let word = DocxBuilder.build((1...30).map { DocxBuilder.text("Typing paragraph gypq number \($0)") } + [table])
        for (name, data) in [("Tails.docx", word), ("Tails.xlsx", workbook(["gypq"], rows: 150))] {
            let url = try TestSupport.write(data, name, in: AppPaths.openedDir)
            let whole = WebPDFRenderer()
            if name.hasSuffix("docx") { whole.question = PageBreaks.script }
            let tall = try await whole.render(url: url)
            let plan = try XCTUnwrap(PageCutter.plan(tall, aspect: 792.0 / 612.0))
            let expected = try XCTUnwrap(PDFDocument(data: PageCutter.pages(plan, tall: tall)))
            let made = try await pdf(data, name)
            XCTAssertEqual(made.pageCount, expected.pageCount, name)
            XCTAssertGreaterThan(made.pageCount, 1, name)
            for index in 0..<min(made.pageCount, expected.pageCount) {
                let one = grey(try XCTUnwrap(made.page(at: index)))
                let two = grey(try XCTUnwrap(expected.page(at: index)))
                let different = zip(one, two).filter { abs(Int($0) - Int($1)) > 60 }.count
                XCTAssertLessThan(different, 20, "\(name) page \(index + 1): \(different) pixels are not the same")
            }
            // No page ends in the middle of a line: the row below each cut is empty, or the cut is below a table line.
            let page = try XCTUnwrap(PDFDocument(data: tall)?.page(at: 0))
            let rows = PageCutter.rows(of: page, scale: 2)
            for part in plan.parts.dropLast() {
                let end = Int((part.start + part.length) * 2)
                XCTAssertTrue(rows[end] == .blank || rows[end - 1] == .line, "\(name): a page ends inside a line at \(end)")
            }
        }
    }

    @MainActor
    func testPageBreaksMakePagesAndNoBoxes() async throws {
        let document = try await pdf(DocxBuilder.build([
            DocxBuilder.text("Firstword on page one"), .pageBreak,
            DocxBuilder.text("Secondword on page two"), .pageBreak,
            DocxBuilder.text("Thirdword on page three"),
        ]), "Breaks.docx")
        XCTAssertEqual(document.pageCount, 3)
        for (index, word) in ["Firstword", "Secondword", "Thirdword"].enumerated() {
            let page = try XCTUnwrap(document.page(at: index))
            let text = page.string ?? ""
            print("CUT: page \(index + 1): \(text.debugDescription)")
            XCTAssertTrue(text.contains(word), "page \(index + 1): \(text)")
            XCTAssertEqual(times(word, in: document), 1, "\(word) is on its own page only")
            XCTAssertFalse(text.unicodeScalars.contains { $0.value == 12 || $0.value == 0xFFFD }, "page \(index + 1) has a box")
            // One line of text is one block of ink; a box would be a second one.
            let rows = PageCutter.rows(of: page, scale: 1)
            var blocks = 0
            var before = PageCutter.Row.blank
            for row in rows {
                if row != .blank && before == .blank { blocks += 1 }
                before = row
            }
            XCTAssertLessThanOrEqual(blocks, 2, "page \(index + 1): only its line of text")
        }
    }

    // MARK: Workbooks

    /// A workbook made here: every cell says its sheet, row and column.
    private func workbook(_ names: [String], rows: Int, columns: Int = 2) -> Data {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let pack = "http://schemas.openxmlformats.org/package/2006"
        let kind = "application/vnd.openxmlformats-officedocument.spreadsheetml"
        var types = "", sheets = "", links = ""
        var package = OfficePackage()
        for (index, name) in names.enumerated() {
            let number = index + 1
            types += "<Override PartName=\"/xl/worksheets/sheet\(number).xml\" ContentType=\"\(kind).worksheet+xml\"/>"
            sheets += "<sheet name=\"\(name)\" sheetId=\"\(number)\" r:id=\"rId\(number)\"/>"
            links += "<Relationship Id=\"rId\(number)\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet\(number).xml\"/>"
            var lines = ""
            for row in 0..<rows {
                var cells = ""
                for column in 0..<columns {
                    cells += "<c r=\"\(Xlsx.colName(column))\(row + 1)\" t=\"inlineStr\"><is><t>\(name)\(row + 1)c\(column)</t></is></c>"
                }
                lines += "<row r=\"\(row + 1)\">\(cells)</row>"
            }
            package.set("xl/worksheets/sheet\(number).xml", Data((head + "<worksheet xmlns=\"\(main)\"><sheetData>\(lines)</sheetData></worksheet>").utf8))
        }
        package.set("[Content_Types].xml", Data((head + "<Types xmlns=\"\(pack)/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(kind).sheet.main+xml\"/>\(types)</Types>").utf8))
        package.set("_rels/.rels", Data((head + "<Relationships xmlns=\"\(pack)/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>").utf8))
        package.set("xl/workbook.xml", Data((head + "<workbook xmlns=\"\(main)\" xmlns:r=\"\(rel)\"><sheets>\(sheets)</sheets></workbook>").utf8))
        package.set("xl/_rels/workbook.xml.rels", Data((head + "<Relationships xmlns=\"\(pack)/relationships\">\(links)</Relationships>").utf8))
        return package.data()
    }

    @MainActor
    func testEverySheetIsInThePDFFromTopToBottom() async throws {
        let document = try await pdf(workbook(["Alpha", "Middle", "Beta"], rows: 150), "Three sheets.xlsx")
        let text = document.string ?? ""
        for word in ["Alpha1c0", "Alpha150c1", "Middle150c1", "Beta1c0", "Beta150c1"] { XCTAssertTrue(text.contains(word), "\(word) is missing") }
        for row in 1...150 { XCTAssertEqual(times("Alpha\(row)c0", in: document), 1, "row \(row)") }
        XCTAssertLessThan(document.pageCount, 16, "no empty paper between the sheets")
    }

    @MainActor
    func testWideSheetsLoseNoColumns() async throws {
        let text = try await pdf(workbook(["Alpha", "Beta"], rows: 5, columns: 16), "Wide sheets.xlsx").string ?? ""
        XCTAssertTrue(text.contains("Beta"))
        for word in ["Alpha5c0", "Alpha5c15", "Beta5c15"] { XCTAssertTrue(text.contains(word), "\(word) is missing") }
        let single = try await pdf(workbook(["Only"], rows: 5, columns: 16), "One wide sheet.xlsx").string ?? ""
        XCTAssertTrue(single.contains("Only5c15"), "the last column of a single wide sheet is missing")
    }

    @MainActor
    func testOneLongSheetAndAnEmptyWorkbook() async throws {
        let long = try await pdf(workbook(["Only"], rows: 150), "One long sheet.xlsx")
        XCTAssertTrue((long.string ?? "").contains("Only150c1"))
        for row in 1...150 { XCTAssertEqual(times("Only\(row)c0", in: long), 1, "row \(row)") }
        XCTAssertGreaterThan(long.pageCount, 1)
        let empty = try await pdf(workbook(["Alpha", "Beta"], rows: 0), "Empty.xlsx")
        XCTAssertGreaterThanOrEqual(empty.pageCount, 1)
    }
}
