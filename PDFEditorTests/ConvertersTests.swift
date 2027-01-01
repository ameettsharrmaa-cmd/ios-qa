import PDFKit
import XCTest
@testable import PDFEditor

final class ConvertersTests: XCTestCase {

    private func doc(pages: Int = 1) -> PDFDocument {
        let data = UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
            for page in 0..<pages {
                ctx.beginPage()
                ("Quarterly Report \(page + 1)" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 22)])
                ("Sales grew & costs fell <fast>" as NSString).draw(at: CGPoint(x: 72, y: 140), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
            }
        }
        return PDFDocument(data: data)!
    }

    private func le32(_ data: Data, _ at: Int) -> UInt32 {
        UInt32(data[at]) | UInt32(data[at + 1]) << 8 | UInt32(data[at + 2]) << 16 | UInt32(data[at + 3]) << 24
    }

    func testChecksum() {
        XCTAssertEqual(Converters.crc32(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(Converters.crc32(Data()), 0)
    }

    func testZipLayout() {
        let a = Data("hello".utf8), b = Data("second file".utf8)
        let zip = Converters.zip([(name: "a.txt", data: a), (name: "dir/b.txt", data: b)])
        XCTAssertEqual(Array(zip.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        XCTAssertEqual(le32(zip, 14), Converters.crc32(a))
        XCTAssertEqual(le32(zip, 18), 5)
        XCTAssertEqual(Data(zip[30..<35]), Data("a.txt".utf8))
        XCTAssertEqual(Data(zip[35..<40]), a)
        // The end record says two files and where the directory starts.
        let end = zip.count - 22
        XCTAssertEqual(Array(zip[end..<end + 4]), [0x50, 0x4B, 0x05, 0x06])
        XCTAssertEqual(zip[end + 10], 2)
        let start = Int(le32(zip, end + 16))
        XCTAssertEqual(Array(zip[start..<start + 4]), [0x50, 0x4B, 0x01, 0x02])
        XCTAssertEqual(Int(le32(zip, end + 12)), end - start)
        // The second entry of the directory points at the second local header.
        let second = start + 46 + 5
        let offset = Int(le32(zip, second + 42))
        XCTAssertEqual(Array(zip[offset..<offset + 4]), [0x50, 0x4B, 0x03, 0x04])
        XCTAssertEqual(offset, 40)
    }

    func testWordXML() {
        XCTAssertEqual(Converters.xmlEscaped("a & b <c> \"d\"\u{01}"), "a &amp; b &lt;c&gt; &quot;d&quot; ")
        let xml = Converters.wordXML([[.line(Converters.WordLine(text: "Title", size: 22, bold: true))],
                                      [.line(Converters.WordLine(text: "A & B", size: 10.5, gapBefore: true))]])
        XCTAssertTrue(xml.contains("<w:b/><w:sz w:val=\"44\"/>"))
        XCTAssertTrue(xml.contains("<w:br w:type=\"page\"/>"))
        XCTAssertTrue(xml.contains("<w:p/><w:p>"))
        XCTAssertTrue(xml.contains("<w:sz w:val=\"21\"/></w:rPr><w:t xml:space=\"preserve\">A &amp; B</w:t>"))
        XCTAssertTrue(XMLParser(data: Data(xml.utf8)).parse(), "the XML must be well formed")
    }

    func testPDFBecomesAWordFile() throws {
        let d = doc(pages: 2)
        let lines = Converters.wordBlocks(of: d).map { page in
            page.compactMap { block -> Converters.WordLine? in
                if case .line(let line) = block { return line }
                return nil
            }
        }
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].first?.text, "Quarterly Report 1")
        XCTAssertGreaterThan(lines[0][0].size, lines[0][1].size)
        XCTAssertTrue(lines[0][0].bold)
        XCTAssertFalse(lines[0][1].bold)
        XCTAssertNil(lines[0][1].color, "black needs no colour")
        XCTAssertTrue(lines[0][1].gapBefore, "the body is set apart from the title")
        let word = try XCTUnwrap(Converters.wordFile(from: d))
        // The files are stored as they are, so the words can be found in the bytes.
        for part in ["[Content_Types].xml", "_rels/.rels", "word/document.xml", "Quarterly Report 2", "Sales grew &amp; costs fell &lt;fast&gt;"] {
            XCTAssertNotNil(word.range(of: Data(part.utf8)), part)
        }
        XCTAssertNil(Converters.wordFile(from: PDFDocument()), "nothing to convert in an empty PDF")
    }

    func testATableStaysATableInWord() throws {
        let rows = [["Item", "Qty", "Amount"], ["Brand workshop", "1", "$900.00"], ["Logo design", "12", "$1,800.00"], ["Total", "", "$2,700.00"]]
        let data = UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
            ctx.beginPage()
            ("Invoice for the work done in spring" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20), .foregroundColor: UIColor(red: 0.1, green: 0.3, blue: 0.8, alpha: 1)])
            for (index, row) in rows.enumerated() {
                let font = index == 0 ? UIFont.boldSystemFont(ofSize: 12) : UIFont.systemFont(ofSize: 12)
                for (column, x) in [72, 300, 420].enumerated() {
                    (row[column] as NSString).draw(at: CGPoint(x: x, y: 140 + index * 24), withAttributes: [.font: font])
                }
            }
            ("Thank you for your business, payment is due in thirty days." as NSString).draw(at: CGPoint(x: 72, y: 300), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
        }
        let blocks = try XCTUnwrap(Converters.wordBlocks(of: try XCTUnwrap(PDFDocument(data: data))).first)
        XCTAssertEqual(blocks.count, 3, "\(blocks)")
        guard blocks.count == 3, case .line(let title) = blocks[0], case .table(let table) = blocks[1], case .line = blocks[2] else { return XCTFail("\(blocks)") }
        XCTAssertNotNil(title.color, "the blue title keeps its colour")
        XCTAssertTrue(title.bold)
        XCTAssertEqual(table.map { $0.map(\.text) }, rows.map { $0.filter { !$0.isEmpty } })
        XCTAssertTrue(table[0].allSatisfy(\.bold), "\(table[0])")
        XCTAssertFalse(table[1][0].bold)
        XCTAssertEqual(Converters.columns(of: table).places, [[0, 1, 2], [0, 1, 2], [0, 1, 2], [0, 2]])
        let xml = Converters.tableXML(table)
        XCTAssertEqual(xml.components(separatedBy: "<w:tr>").count, 5)
        XCTAssertEqual(xml.components(separatedBy: "<w:tc>").count, 13)
        XCTAssertTrue(XMLParser(data: Data(Converters.wordXML([blocks]).utf8)).parse())
    }

    func testListsAndTwoColumnsAreNotTables() {
        func cell(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> Converters.WordCell {
            Converters.WordCell(text: text, box: CGRect(x: x, y: y, width: width, height: 12))
        }
        let list = [[cell("1.", 72, 700, 8), cell("First", 110, 700, 30)], [cell("2.", 72, 684, 8), cell("Second", 110, 684, 40)]]
        XCTAssertFalse(Converters.blocks(list).contains { if case .table = $0 { return true } else { return false } })
        let left = cell("A long line of a page that has two columns", 40, 700, 250)
        let right = cell("Another long line in the second column here", 320, 700, 250)
        XCTAssertEqual(Converters.joinedRows([[left], [right]], pageWidth: 612).count, 2)
        XCTAssertEqual(Converters.joinedRows([[cell("Date", 40, 700, 30)], [cell("Jan 4", 320, 700, 40)]], pageWidth: 612).count, 1)
        XCTAssertNil(Converters.colorCode(20, 20, 24))
        XCTAssertNil(Converters.colorCode(255, 255, 255))
        XCTAssertEqual(Converters.colorCode(26, 77, 204), "1A4DCC")
    }

    func testTextAndPictures() {
        let d = doc(pages: 3)
        let text = Converters.text(of: d)
        XCTAssertTrue(text.contains("Quarterly Report 1"))
        XCTAssertTrue(text.contains("Quarterly Report 3"))
        let pictures = Converters.pictures(of: d)
        XCTAssertEqual(pictures.count, 3)
        let first = UIImage(data: pictures[0])
        XCTAssertEqual(first?.size.width ?? 0, 1224, accuracy: 1)
        XCTAssertEqual(first?.size.height ?? 0, 1584, accuracy: 1)
    }

    func testPicturesBecomeAPDF() throws {
        func picture(_ size: CGSize) -> UIImage {
            UIGraphicsImageRenderer(size: size).image { ctx in
                UIColor.orange.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
        }
        let data = try XCTUnwrap(Converters.pdf(fromPictures: [picture(CGSize(width: 300, height: 500)), picture(CGSize(width: 800, height: 400))]))
        let made = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(made.pageCount, 2)
        let tall = made.page(at: 0)!.bounds(for: .mediaBox), wide = made.page(at: 1)!.bounds(for: .mediaBox)
        XCTAssertGreaterThan(tall.height, tall.width)
        XCTAssertGreaterThan(wide.width, wide.height, "a wide photo gets a wide page")
        XCTAssertNil(Converters.pdf(fromPictures: []))
    }

    func testSmallerOnlyWhenItHelps() {
        let d = doc(pages: 2)
        XCTAssertNil(Converters.smaller(d, than: 100), "a PDF this small cannot shrink")
        XCTAssertNotNil(Converters.smaller(d, than: 50_000_000))
    }

    @MainActor
    func testAWordFileBecomesAPDF() async throws {
        // Made by this app from a PDF, then turned back into a PDF by the iPhone\u{2019}s viewer.
        let word = try XCTUnwrap(Converters.wordFile(from: doc(pages: 1)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        try word.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let converted = await Converters.pdf(fromDocument: file)
        let data = try XCTUnwrap(converted)
        let made = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(made.pageCount, 1, "a one-page Word file got an empty page at the end")
        XCTAssertTrue((made.string ?? "").contains("Quarterly Report"), made.string ?? "no text")
    }

    /// A workbook made here: every cell says its sheet, row and column.
    private func workbook(_ names: [String], rows: Int, columns: Int = 2) -> Data {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main", rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let pack = "http://schemas.openxmlformats.org/package/2006"
        let numbers = names.indices.map { $0 + 1 }
        var files: [(name: String, data: Data)] = [
            (name: "[Content_Types].xml", data: Data((head + "<Types xmlns=\"\(pack)/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" + numbers.map { "<Override PartName=\"/xl/worksheets/sheet\($0).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined() + "</Types>").utf8)),
            (name: "_rels/.rels", data: Data((head + "<Relationships xmlns=\"\(pack)/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>").utf8)),
            (name: "xl/workbook.xml", data: Data((head + "<workbook xmlns=\"\(main)\" xmlns:r=\"\(rel)\"><sheets>" + zip(names, numbers).map { "<sheet name=\"\($0)\" sheetId=\"\($1)\" r:id=\"rId\($1)\"/>" }.joined() + "</sheets></workbook>").utf8)),
            (name: "xl/_rels/workbook.xml.rels", data: Data((head + "<Relationships xmlns=\"\(pack)/relationships\">" + numbers.map { "<Relationship Id=\"rId\($0)\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet\($0).xml\"/>" }.joined() + "</Relationships>").utf8)),
        ]
        for (name, number) in zip(names, numbers) {
            let lines = rows == 0 ? "" : (1...rows).map { row in
                let cells = (0..<columns).map { "<c r=\"\(String(UnicodeScalar(UInt8(65 + $0))))\(row)\" t=\"inlineStr\"><is><t>\(name)\(row)c\($0)</t></is></c>" }
                return "<row r=\"\(row)\">\(cells.joined())</row>"
            }.joined()
            files.append((name: "xl/worksheets/sheet\(number).xml", data: Data((head + "<worksheet xmlns=\"\(main)\"><sheetData>\(lines)</sheetData></worksheet>").utf8)))
        }
        return Converters.zip(files)
    }

    @MainActor
    private func converted(_ workbook: Data) async throws -> PDFDocument {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
        try workbook.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let made = await Converters.pdf(fromDocument: file)
        return try XCTUnwrap(PDFDocument(data: try XCTUnwrap(made)))
    }

    @MainActor
    func testEverySheetIsInThePDFFromTopToBottom() async throws {
        let made = try await converted(workbook(["Alpha", "Empty", "Beta"], rows: 150))
        let text = made.string ?? ""
        for word in ["Alpha1c0", "Alpha150c1", "Empty150c1", "Beta1c0", "Beta150c1"] { XCTAssertTrue(text.contains(word), "\(word) is missing") }
        XCTAssertTrue((made.page(at: 0)?.string ?? "").hasPrefix("Alpha"), "the sheet's name is on top")
        XCTAssertLessThan(made.pageCount, 16, "no empty paper between the sheets")
    }

    @MainActor
    func testWideSheetsLoseNoColumns() async throws {
        let text = try await converted(workbook(["Alpha", "Beta"], rows: 5, columns: 16)).string ?? ""
        for word in ["Alpha5c0", "Alpha5c15", "Beta5c15"] { XCTAssertTrue(text.contains(word), "\(word) is missing") }
        let single = try await converted(workbook(["Only"], rows: 5, columns: 16)).string ?? ""
        XCTAssertTrue(single.contains("Only5c15"), "the last column of a single wide sheet is missing")
    }

    @MainActor
    func testEmptySheetsAreLeftOut() async throws {
        let made = try await converted(workbook(["Alpha", "Beta"], rows: 0))
        XCTAssertGreaterThanOrEqual(made.pageCount, 1, "an empty workbook still opens")
    }

    @MainActor
    func testOneSheetStaysAsItWas() async throws {
        let text = try await converted(workbook(["Only"], rows: 150)).string ?? ""
        XCTAssertTrue(text.contains("Only150c1"))
    }

    @MainActor
    func testOnlyEmptyPagesAtTheEndAreLeftOut() throws {
        func pages(_ drawn: [String]) -> Data {
            UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
                for kind in drawn {
                    ctx.beginPage()
                    if kind == "text" { ("Hello" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.systemFont(ofSize: 14)]) }
                    if kind == "picture" { UIColor.gray.setFill(); ctx.fill(CGRect(x: 300, y: 400, width: 40, height: 40)) }
                }
            }
        }
        func left(_ drawn: [String]) -> Int? { PDFDocument(data: DocumentPrinter.withoutBlankEnd(pages(drawn)))?.pageCount }
        XCTAssertEqual(left(["text", "empty"]), 1)
        XCTAssertEqual(left(["text", "empty", "empty"]), 1)
        XCTAssertEqual(left(["text", "empty", "text"]), 3, "an empty page in the middle stays")
        XCTAssertEqual(left(["text", "picture"]), 2, "a page with only a picture stays")
        XCTAssertEqual(left(["empty"]), 1, "never without any page")
    }

    @MainActor
    func testATextFileBecomesAPDF() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("Shopping list\nMilk\nBread".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let converted = await Converters.pdf(fromDocument: file)
        let made = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(converted)))
        XCTAssertGreaterThan(made.pageCount, 0)
        XCTAssertTrue((made.string ?? "").contains("Shopping list"), made.string ?? "no text")
    }
}
