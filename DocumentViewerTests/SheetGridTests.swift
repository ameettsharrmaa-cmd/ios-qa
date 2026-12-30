import XCTest
@testable import DocumentViewer

/// The grid of an Excel file, and the page numbers of Word and PowerPoint files.
final class SheetGridTests: XCTestCase {
    private func workbook(_ rows: String, second: String = "") -> Data {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        let main = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\""
        let relation = "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
        var zip = ZipWriter()
        zip.add("xl/workbook.xml", Data((head + "<workbook \(main) \(relation)><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/>"
            + "<sheet name=\"Secret\" sheetId=\"2\" state=\"hidden\" r:id=\"rId2\"/></sheets></workbook>").utf8))
        zip.add("xl/_rels/workbook.xml.rels", Data((head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + "<Relationship Id=\"rId1\" Type=\"x/worksheet\" Target=\"worksheets/sheet1.xml\"/>"
            + "<Relationship Id=\"rId2\" Type=\"x/worksheet\" Target=\"worksheets/sheet2.xml\"/></Relationships>").utf8))
        zip.add("xl/styles.xml", Data((head + "<styleSheet \(main)><numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"&quot;$&quot;#,##0.00\"/></numFmts>"
            + "<cellXfs count=\"4\"><xf numFmtId=\"0\"/><xf numFmtId=\"15\"/><xf numFmtId=\"164\"/><xf numFmtId=\"10\"/></cellXfs></styleSheet>").utf8))
        zip.add("xl/worksheets/sheet1.xml", Data((head + "<worksheet \(main)><sheetData>" + rows + "</sheetData></worksheet>").utf8))
        zip.add("xl/worksheets/sheet2.xml", Data((head + "<worksheet \(main)><sheetData>" + second + "</sheetData></worksheet>").utf8))
        return zip.finish()
    }

    func testEmptyCellsAndRowsKeepTheirPlace() throws {
        let sheets = SheetGridReader.read(data: workbook(
            "<row r=\"1\"><c r=\"A1\" t=\"str\"><v>Item</v></c><c r=\"C1\" t=\"str\"><v>Price</v></c></row>"
            + "<row r=\"4\"><c r=\"A4\" t=\"str\"><v>Shelf</v></c><c r=\"B4\" s=\"2\"/><c r=\"C4\" s=\"2\"><v>1937.5</v></c></row>"))
        XCTAssertEqual(sheets.map { $0.name }, ["Data"], "a hidden sheet stays hidden")
        let sheet = try XCTUnwrap(sheets.first)
        XCTAssertEqual(sheet.columns, 3)
        XCTAssertEqual(sheet.widths.count, 3)
        XCTAssertEqual(sheet.rows.map { $0.number }, [1, 2, 3, 4])
        XCTAssertNil(sheet.rows[0].cells[1], "B1 is empty")
        XCTAssertEqual(sheet.rows[0].cells[2]?.text, "Price")
        XCTAssertTrue(sheet.rows[1].cells.isEmpty)
        XCTAssertEqual(sheet.rows[3].cells[2], GridCell(text: "$1,937.50", isNumber: true))
        XCTAssertFalse(sheet.isCut)
    }

    func testValuesLookAsInExcel() throws {
        let sheets = SheetGridReader.read(data: workbook(
            "<row r=\"1\"><c r=\"A1\"><f>5*5</f><v>25</v></c><c r=\"B1\" s=\"1\"><v>46095</v></c><c r=\"C1\" s=\"3\"><v>0.125</v></c>"
            + "<c r=\"D1\" t=\"b\"><v>1</v></c><c r=\"E1\" t=\"e\"><v>#DIV/0!</v></c><c r=\"F1\" t=\"inlineStr\"><is><t>inline</t></is></c></row>"))
        let row = try XCTUnwrap(sheets.first?.rows.first)
        XCTAssertEqual((0..<6).map { row.cells[$0]?.text ?? "" }, ["25", "14-Mar-26", "12.50%", "TRUE", "#DIV/0!", "inline"])
    }

    func testVeryLargeSheetsAreCutAndSaySo() throws {
        let wide = try XCTUnwrap(SheetGridReader.read(data: workbook(
            "<row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"XFD1\"><v>2</v></c></row><row r=\"1000000\"><c r=\"A1000000\"><v>3</v></c></row>")).first)
        XCTAssertEqual(wide.columns, 1)
        XCTAssertTrue(wide.isCut)
        XCTAssertEqual(wide.rows.map { $0.number }, [1, 1_000_000], "a million empty rows are not listed")
        var rows = ""
        for number in 1...(SheetGridReader.maxRows + 1) { rows += "<row r=\"\(number)\"><c r=\"A\(number)\"><v>1</v></c></row>" }
        let long = try XCTUnwrap(SheetGridReader.read(data: workbook(rows)).first)
        XCTAssertEqual(long.rows.count, SheetGridReader.maxRows)
        XCTAssertTrue(long.isCut)
    }

    func testBrokenFilesGiveNoSheets() {
        XCTAssertTrue(SheetGridReader.read(data: Data("junk".utf8)).isEmpty)
        XCTAssertTrue(SheetGridReader.read(data: DocxWriter.data(paragraphs: [DocxParagraph(text: "Hello")])).isEmpty)
    }

    func testColumnNames() {
        for (index, name) in [(0, "A"), (25, "Z"), (26, "AA"), (54, "BC"), (701, "ZZ"), (702, "AAA")] {
            XCTAssertEqual(SheetGridReader.columnName(index), name)
            XCTAssertEqual(SheetGridReader.columnIndex(name + "12"), index)
        }
        XCTAssertNil(SheetGridReader.columnIndex(nil))
        XCTAssertNil(SheetGridReader.columnIndex("12"))
    }

    func testRealBudget() throws {
        let sheets = SheetGridReader.read(url: try RealDocs.url("Workshop budget.xlsx"))
        XCTAssertEqual(sheets.map { $0.name }, ["Budget", "Summary"])
        XCTAssertEqual((0..<4).map { sheets[0].rows[0].cells[$0]?.text ?? "" }, ["Item", "Quantity", "Unit price", "Total"])
        let total = try XCTUnwrap(sheets[0].rows.first { $0.cells[0]?.text == "Grand total" })
        XCTAssertNil(total.cells[1])
        // It stood under "Unit price" when empty cells were left out.
        XCTAssertNil(total.cells[2])
        XCTAssertTrue((total.cells[3]?.text ?? "").replacingOccurrences(of: ",", with: "").contains("1937.5"), "\(total)")
    }

    /// The same budget as an old Excel file: the same cells in the same places as in the new one.
    func testRealOldBudgetIsTheSameGrid() throws {
        let old = SheetGridReader.read(url: try RealDocs.url("Old budget.xls"))
        let new = SheetGridReader.read(url: try RealDocs.url("Workshop budget.xlsx"))
        XCTAssertEqual(old.map { $0.name }, ["Budget", "Summary"])
        XCTAssertEqual(old, new)
    }

    /// Texts cut in the middle, packed numbers, formulas, a chart inside the sheet and a hidden sheet.
    func testOldExcelFileWithDifficultContents() throws {
        let data = try XCTUnwrap(Data(base64Encoded: SheetGridTests.oldWorkbook, options: .ignoreUnknownCharacters))
        let sheets = SheetGridReader.read(data: data)
        XCTAssertEqual(sheets.map { $0.name }, ["Data"], "a hidden sheet stays hidden")
        let sheet = try XCTUnwrap(sheets.first)
        XCTAssertEqual(sheet.rows.map { $0.number }, [1, 2, 3, 4, 5, 6])
        func line(_ row: Int) -> [String] { (0..<6).map { sheet.rows[row].cells[$0]?.text ?? "" } }
        XCTAssertEqual(line(0), ["Oak shelf", "नमस्ते", "Bold", "Extra", "", "Last"])
        XCTAssertEqual(line(1), ["", "", "", "", "", ""])
        XCTAssertEqual(line(3), ["$1,937.50", "-7", "$12.50", "0.5", "14-Mar-26", ""])
        XCTAssertEqual(line(4), ["42", "Hello", "TRUE", "#DIV/0!", "#N/A", ""])
        XCTAssertEqual(line(5), ["Label", "", "", "", "", ""])
        // Every cut-off or damaged version ends without a crash.
        for length in stride(from: 0, to: data.count, by: 37) { _ = SheetGridReader.read(data: data.prefix(length)) }
        for place in stride(from: 8, to: data.count, by: 3) {
            var broken = data
            broken[place] = 0xFF
            _ = SheetGridReader.read(data: broken)
        }
    }

    private static let oldWorkbook = """
        0M8R4KGxGuEAAAAAAAAAAAAAAAAAAAAAPgADAP7/CQAGAAAAAAAAAAAAAAABAAAAAgAAAAAAAAAAEAAAAQAAAAEAAAD+////AAAAAAAAAAD/////////////
        ////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
        ////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
        ////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
        ////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
        ///////////////////////////////////////////////////////////////////////////////////9/////v////7///8EAAAA/v////7////+////
        /v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7/
        ///+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+////
        /v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7/
        ///+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+////
        /v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7/
        ///+/////v////7////+/////v////7////+/////v////7///8CAAAAAwAAAAQAAAAFAAAABgAAAAcAAAAIAAAACQAAAAoAAAD+/////v////7////+////
        /v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7/
        ///+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+////
        /v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7/
        ///+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+////
        /v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7////+/////v////7/
        ///+////UgBvAG8AdAAgAEUAbgB0AHIAeQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABYABQH//////////wEAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAAAAwAIAAAAAAAABAFMAaAAzADMAdABKADUAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAEgACAf////8CAAAA/////wAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAFcAbwByAGsA
        YgBvAG8AawAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAASAAIB////////////////AAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAQAAAHYCAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAD///////////////8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA3MjYyAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACQgQAAAGBQAAAAAAAAAAAAAAAAAeBBAApAALAAAiJCIjLCMjMC4wMOAAFAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAOAAFAAAAKQAAAAAAAAAAAAAAAAAAAAAAOAAFAAAAA8AAAAAAAAAAAAAAAAAAAAAAIUADAD2AAAAAAAEAERhdGGFAA4ATAIAAAEA
        BgBTZWNyZXT8AA8ABQAAAAUAAAAJAABPYWsgPAAoAAFzAGgAZQBsAGYABgABKAkuCTgJTQkkCUcJBAAIAgBCb2xkAAAAAAA8ABIAAAAABQAEAwAAAEV4dHJh
        AAAAPAAHAAQAAExhc3QKAAAACQgQAAAGEAAAAAAAAAAAAAAAAAD9AAoAAAAAAAAAAAAAAP0ACgAAAAEAAAABAAAA/QAKAAAAAgAAAAIAAAD9AAoAAAADAAAA
        AwAAAP0ACgAAAAUAAAAEAAAAAwIOAAMAAAABAAAAAAAARp5AvQAYAAMAAQAAAOb///8BAIsTAAAAAAAA4D8DAH4CCgADAAQAAgA+0AIABgAWAAQAAAAAAAAA
        AAAAAEVAAAAAAAAAAAAGABYABAABAAAAAAAAAAAA//8AAAAAAAAAAAcCCAAFAABIZWxsbwYAFgAEAAIAAAABAAEAAAD//wAAAAAAAAAABgAWAAQAAwAAAAIA
        BwAAAP//AAAAAAAAAAAFAggABAAEAAAAKgEJCBAAAAYgAAAAAAAAAAAAAAAAAAMCDgAJAAkAAAAAAAAAAMBYQAoAAAAEAg4ABQAAAAAABQAATGFiZWwKAAAA
        CQgQAAAGEAAAAAAAAAAAAAAAAAADAg4AAAAAAAAAAAAAAAAAFEAKAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAA
        """

    func testSlidesAreFoundOnTheirPage() {
        // Three slides with a margin, each with a background of the same size, one with a picture; the body around all.
        let boxes: [[Double]] = [[0, 0, 720, 1700], [10, 10, 700, 525], [10, 10, 700, 525], [50, 60, 200, 150],
                                 [10, 560, 700, 525], [10, 1110, 700, 525]]
        XCTAssertEqual(OfficePage.slideStarts(boxes: boxes, height: 1700, count: 3), [10.0 / 1700, 560.0 / 1700, 1110.0 / 1700].map { CGFloat($0) })
        // No box was found: the height is shared out.
        XCTAssertEqual(OfficePage.slideStarts(boxes: [], height: 1000, count: 4), [0, 0.25, 0.5, 0.75])
        XCTAssertEqual(OfficePage.slideStarts(boxes: [], height: 1000, count: 0), [0])
    }

    func testWordPagesFollowTheContentNotTheScreen() {
        XCTAssertEqual(OfficePage.pageStarts(width: 600, height: 1100, bottom: 300).count, 1, "a short letter on a high screen")
        XCTAssertEqual(OfficePage.pageStarts(width: 600, height: 848.52 * 3, bottom: 848.52 * 3).count, 3)
        XCTAssertEqual(OfficePage.pageStarts(width: 0, height: 0, bottom: 0), [0])
    }
}
