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
        let xml = Converters.wordXML([[Converters.WordLine(text: "Title", size: 22, bold: true)],
                                      [Converters.WordLine(text: "A & B", size: 10.5, gapBefore: true)]])
        XCTAssertTrue(xml.contains("<w:b/><w:sz w:val=\"44\"/>"))
        XCTAssertTrue(xml.contains("<w:br w:type=\"page\"/>"))
        XCTAssertTrue(xml.contains("<w:p/><w:p>"))
        XCTAssertTrue(xml.contains("<w:sz w:val=\"21\"/></w:rPr><w:t xml:space=\"preserve\">A &amp; B</w:t>"))
        XCTAssertTrue(XMLParser(data: Data(xml.utf8)).parse(), "the XML must be well formed")
    }

    func testPDFBecomesAWordFile() throws {
        let d = doc(pages: 2)
        let lines = Converters.wordLines(of: d)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].first?.text, "Quarterly Report 1")
        XCTAssertGreaterThan(lines[0][0].size, lines[0][1].size)
        XCTAssertTrue(lines[0][1].gapBefore, "the body is set apart from the title")
        let word = try XCTUnwrap(Converters.wordFile(from: d))
        // The files are stored as they are, so the words can be found in the bytes.
        for part in ["[Content_Types].xml", "_rels/.rels", "word/document.xml", "Quarterly Report 2", "Sales grew &amp; costs fell &lt;fast&gt;"] {
            XCTAssertNotNil(word.range(of: Data(part.utf8)), part)
        }
        XCTAssertNil(Converters.wordFile(from: PDFDocument()), "nothing to convert in an empty PDF")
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
        XCTAssertGreaterThan(made.pageCount, 0)
        XCTAssertTrue((made.string ?? "").contains("Quarterly Report"), made.string ?? "no text")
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
