import XCTest
import UIKit
import PDFKit
@testable import DocxEditor

final class CRC32Tests: XCTestCase {
    func testKnownValues() {
        XCTAssertEqual(CRC32.checksum(Data()), 0x0000_0000)
        XCTAssertEqual(CRC32.checksum(Data("a".utf8)), 0xE8B7_BE43)
        XCTAssertEqual(CRC32.checksum(Data("abc".utf8)), 0x3524_41C2)
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(CRC32.checksum(Data("The quick brown fox jumps over the lazy dog".utf8)), 0x414F_A339)
    }

    func testTableFirstEntries() {
        XCTAssertEqual(CRC32.table[0], 0)
        XCTAssertEqual(CRC32.table[1], 0x7707_3096)
        XCTAssertEqual(CRC32.table[255], 0x2D02_EF8D)
    }
}

final class ZipTests: XCTestCase {
    func testStoredRoundTrip() throws {
        let binary = Data((0...255).map { UInt8($0) })
        var zip = ZipWriter(date: Date(timeIntervalSince1970: 1_700_000_000))
        zip.add("hello.txt", Data("Hello, ZIP!".utf8))
        zip.add("folder/empty.bin", Data())
        zip.add("folder/bytes.bin", binary)
        zip.add("unicodé/naïve.xml", Data("<a>ü</a>".utf8))
        XCTAssertEqual(zip.entryCount, 4)
        let archive = zip.finish()

        let entries = try ZipReader.read(archive)
        XCTAssertEqual(entries.map(\.name), ["hello.txt", "folder/empty.bin", "folder/bytes.bin", "unicodé/naïve.xml"])
        let map = try ZipReader.entries(archive)
        XCTAssertEqual(map["hello.txt"], Data("Hello, ZIP!".utf8))
        XCTAssertEqual(map["folder/empty.bin"], Data())
        XCTAssertEqual(map["folder/bytes.bin"], binary)
        XCTAssertEqual(map["unicodé/naïve.xml"], Data("<a>ü</a>".utf8))
    }

    func testStoredHeaderCarriesCRC() {
        let payload = Data("123456789".utf8)
        var zip = ZipWriter()
        zip.add("a.txt", payload)
        let bytes = [UInt8](zip.finish())
        XCTAssertEqual(Array(bytes[0..<4]), [0x50, 0x4B, 0x03, 0x04])
        XCTAssertEqual(bytes[8], 0, "stored method")
        let crc = UInt32(bytes[14]) | UInt32(bytes[15]) << 8 | UInt32(bytes[16]) << 16 | UInt32(bytes[17]) << 24
        XCTAssertEqual(crc, 0xCBF4_3926)
    }

    func testDeflateRoundTrip() throws {
        let text = String(repeating: "Docx Editor writes Word documents. ", count: 400)
        var zip = ZipWriter()
        zip.add("word/document.xml", Data(text.utf8), method: .deflated)
        zip.add("small.txt", Data("x".utf8), method: .deflated) // not worth compressing: stays stored
        let archive = zip.finish()
        XCTAssertLessThan(archive.count, text.utf8.count / 4, "entry should actually be deflated")
        let map = try ZipReader.entries(archive)
        XCTAssertEqual(map["word/document.xml"].map { String(decoding: $0, as: UTF8.self) }, text)
        XCTAssertEqual(map["small.txt"], Data("x".utf8))
    }

    func testRejectsNonZip() {
        XCTAssertThrowsError(try ZipReader.read(Data("definitely not a zip file".utf8)))
        XCTAssertThrowsError(try ZipReader.read(Data()))
    }
}

final class DocxRoundTripTests: XCTestCase {
    private func sampleModel() -> DocxModel {
        var b = DocBuilder()
        b.heading("Project Plan", level: 1)
        b.runs([
            DocxRun(text: "Plain, "),
            DocxRun(text: "bold", bold: true),
            DocxRun(text: ", "),
            DocxRun(text: "italic", italic: true),
            DocxRun(text: " and "),
            DocxRun(text: "both", bold: true, italic: true, underline: true),
            DocxRun(text: "."),
        ])
        b.heading("Details", level: 2)
        b.runs([DocxRun(text: "Red 18 pt", size: 18, color: "DC2626"), DocxRun(text: " highlighted", highlight: "FFFF00")])
        b.text("Centered & <escaped> \"text\"", align: .center)
        b.bullets(["First bullet", "Second bullet"])
        b.numbered(["Step one", "Step two"])
        b.heading("Numbers", level: 3)
        b.table([["Name", "Value"], ["Alpha", "1"], ["Beta", ""]])
        b.text("Tab\there and a\u{2028}line break")
        return b.model
    }

    func testWriteParseRoundTripPreservesFormatting() throws {
        let model = sampleModel()
        let parsed = try DocxReader.read(DocxWriter.write(model))

        let paragraphs = parsed.paragraphs
        XCTAssertEqual(paragraphs.map(\.heading).filter { $0 > 0 }, [1, 2, 3])
        XCTAssertEqual(paragraphs.first?.text, "Project Plan")
        XCTAssertEqual(paragraphs.first?.heading, 1)

        let mixed = paragraphs[1].runs
        XCTAssertEqual(mixed.map(\.text).joined(), "Plain, bold, italic and both.")
        XCTAssertEqual(mixed.first { $0.text == "bold" }?.bold, true)
        XCTAssertEqual(mixed.first { $0.text == "bold" }?.italic, false)
        XCTAssertEqual(mixed.first { $0.text == "italic" }?.italic, true)
        XCTAssertEqual(mixed.first { $0.text == "italic" }?.bold, false)
        let both = try XCTUnwrap(mixed.first { $0.text == "both" })
        XCTAssertTrue(both.bold && both.italic && both.underline)
        XCTAssertEqual(mixed.first { $0.text == "Plain, " }?.bold, false)

        let colored = paragraphs[3].runs
        XCTAssertEqual(colored.first?.size, 18)
        XCTAssertEqual(colored.first?.color, "DC2626")
        XCTAssertEqual(colored.last?.highlight, "FFFF00")

        XCTAssertEqual(paragraphs[4].alignment, .center)
        XCTAssertEqual(paragraphs[4].text, "Centered & <escaped> \"text\"")
        XCTAssertEqual(paragraphs.filter { $0.list == .bullet }.map(\.text), ["First bullet", "Second bullet"])
        XCTAssertEqual(paragraphs.filter { $0.list == .numbered }.map(\.text), ["Step one", "Step two"])
        XCTAssertEqual(parsed.tables, [DocxTable(rows: [["Name", "Value"], ["Alpha", "1"], ["Beta", ""]])])
        XCTAssertTrue(paragraphs.contains { $0.text == "Tab\there and a\u{2028}line break" })
    }

    func testModelIsStableThroughWriteAndRead() throws {
        let model = sampleModel()
        let once = try DocxReader.read(DocxWriter.write(model))
        let twice = try DocxReader.read(DocxWriter.write(once))
        XCTAssertEqual(once, twice)
    }

    func testAttributedStringRoundTrip() throws {
        let model = sampleModel()
        let attributed = DocxAttributed.attributedString(from: model)
        XCTAssertTrue(attributed.string.contains("• First bullet"))
        XCTAssertTrue(attributed.string.contains("2. Step two"))

        let back = DocxAttributed.model(from: attributed)
        XCTAssertEqual(back.paragraphs.map(\.heading), model.paragraphs.map(\.heading))
        XCTAssertEqual(back.paragraphs.map(\.list), model.paragraphs.map(\.list))
        XCTAssertEqual(back.paragraphs.map(\.text), model.paragraphs.map(\.text))
        XCTAssertEqual(back.tables, model.tables)

        // Editor text -> .docx -> parsed keeps bold, italic and headings.
        let parsed = try DocxReader.read(DocxWriter.write(back))
        XCTAssertEqual(parsed.paragraphs.first?.heading, 1)
        XCTAssertEqual(parsed.paragraphs[1].runs.first { $0.text == "bold" }?.bold, true)
        XCTAssertEqual(parsed.paragraphs[1].runs.first { $0.text == "italic" }?.italic, true)
        XCTAssertEqual(parsed.paragraphs[3].runs.first?.size, 18)
    }

    func testImageRoundTrip() throws {
        let png = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }.pngData()!
        var model = DocxModel.empty
        model.blocks = [.paragraph(DocxParagraph(inlines: [.run(DocxRun(text: "Logo: ")),
                                                           .image(DocxImage(data: png, ext: "png", width: 80, height: 40))]))]
        let data = DocxWriter.write(model)
        let entries = try ZipReader.entries(data)
        XCTAssertEqual(entries["word/media/image1.png"], png)

        let parsed = try DocxReader.read(data)
        guard case .image(let img)? = parsed.paragraphs.first?.inlines.last else { return XCTFail("image missing") }
        XCTAssertEqual(img.data, png)
        XCTAssertEqual(img.width, 80, accuracy: 0.01)
        XCTAssertEqual(img.height, 40, accuracy: 0.01)
    }

    func testPackagePartsAreWellFormed() throws {
        let entries = try ZipReader.entries(DocxWriter.write(sampleModel()))
        for name in ["[Content_Types].xml", "_rels/.rels", "docProps/core.xml", "word/document.xml",
                     "word/styles.xml", "word/numbering.xml", "word/_rels/document.xml.rels"] {
            let part = try XCTUnwrap(entries[name], "missing \(name)")
            XCTAssertNotNil(XMLTree.parse(part), "\(name) is not well-formed XML")
        }
        let types = String(decoding: entries["[Content_Types].xml"]!, as: UTF8.self)
        XCTAssertTrue(types.contains("wordprocessingml.document.main+xml"))
    }

    func testReadsDeflatedPackagesLikeWordWrites() throws {
        let stored = try ZipReader.read(DocxWriter.write(sampleModel()))
        var zip = ZipWriter()
        for entry in stored { zip.add(entry.name, entry.data, method: .deflated) }
        let parsed = try DocxReader.read(zip.finish())
        XCTAssertEqual(parsed.paragraphs.first?.text, "Project Plan")
        XCTAssertEqual(parsed.paragraphs.first?.heading, 1)
    }

    func testReadsHandWrittenWordXML() throws {
        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
        <w:p><w:pPr><w:pStyle w:val="Title"/></w:pPr><w:r><w:t>Hello</w:t></w:r></w:p>
        <w:p><w:r><w:rPr><w:b/></w:rPr><w:t xml:space="preserve">Bold </w:t></w:r><w:r><w:rPr><w:b w:val="0"/><w:i/></w:rPr><w:t>italic</w:t></w:r></w:p>
        <w:p><w:hyperlink><w:r><w:rPr><w:u w:val="single"/></w:rPr><w:t>link</w:t></w:r></w:hyperlink></w:p>
        </w:body></w:document>
        """
        var zip = ZipWriter()
        zip.add("word/document.xml", Data(document.utf8), method: .deflated)
        let parsed = try DocxReader.read(zip.finish())
        XCTAssertEqual(parsed.paragraphs.count, 3)
        XCTAssertEqual(parsed.paragraphs[0].heading, 1)
        XCTAssertEqual(parsed.paragraphs[1].runs.map(\.bold), [true, false])
        XCTAssertEqual(parsed.paragraphs[1].runs.map(\.italic), [false, true])
        XCTAssertEqual(parsed.paragraphs[2].runs.first?.underline, true)
    }

    func testTemplatesSurviveRoundTrip() throws {
        for template in DocTemplate.allCases {
            let model = template.model(date: Date(timeIntervalSince1970: 0))
            let parsed = try DocxReader.read(DocxWriter.write(model))
            XCTAssertEqual(parsed.paragraphs.map(\.text), model.paragraphs.map(\.text), template.title)
            XCTAssertEqual(parsed.tables, model.tables, template.title)
        }
    }

    func testRejectsNonDocx() {
        XCTAssertThrowsError(try DocxReader.read(Data("nope".utf8)))
        var zip = ZipWriter()
        zip.add("readme.txt", Data("no document here".utf8))
        XCTAssertThrowsError(try DocxReader.read(zip.finish()))
    }

    func testListPrefixAndResolve() {
        XCTAssertEqual(DocxAttributed.listPrefix("• Item")?.kind, .bullet)
        XCTAssertEqual(DocxAttributed.listPrefix("12. Item")?.length, 4)
        XCTAssertEqual(DocxAttributed.listPrefix("3) Item")?.kind, .numbered)
        XCTAssertNil(DocxAttributed.listPrefix("2024. was a year"))
        XCTAssertNil(DocxAttributed.listPrefix("Plain text"))
        XCTAssertEqual(DocxReader.resolve(base: "word", target: "media/image1.png"), "word/media/image1.png")
        XCTAssertEqual(DocxReader.resolve(base: "word", target: "../customXml/item1.xml"), "customXml/item1.xml")
        XCTAssertEqual(DocxReader.resolve(base: "word", target: "/word/document.xml"), "word/document.xml")
    }
}

final class TextToolsTests: XCTestCase {
    func testWordCountAndStats() {
        XCTAssertEqual(TextTools.wordCount(""), 0)
        XCTAssertEqual(TextTools.wordCount("Hello, world! It's a test."), 5)
        let stats = TextTools.stats("One two\n\nThree")
        XCTAssertEqual(stats.words, 3)
        XCTAssertEqual(stats.paragraphs, 2)
        XCTAssertEqual(stats.readingMinutes, 1)
    }

    func testFindAndReplaceAll() {
        XCTAssertEqual(TextTools.ranges(of: "cat", in: "Cat cat CAT", caseSensitive: false).count, 3)
        XCTAssertEqual(TextTools.ranges(of: "cat", in: "Cat cat CAT", caseSensitive: true).count, 1)
        XCTAssertTrue(TextTools.ranges(of: "", in: "abc", caseSensitive: false).isEmpty)

        let bold = UIFont.boldSystemFont(ofSize: 14)
        let text = NSMutableAttributedString(string: "red fox, red hen", attributes: [.font: bold])
        let n = TextTools.replaceAll("red", with: "blue", in: text, caseSensitive: true)
        XCTAssertEqual(n, 2)
        XCTAssertEqual(text.string, "blue fox, blue hen")
        XCTAssertEqual(text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont, bold)
    }
}

@MainActor
final class LibraryTests: XCTestCase {
    func testSafeName() {
        XCTAssertEqual(DocumentLibrary.safeName("a/b:c"), "a-b-c")
        XCTAssertEqual(DocumentLibrary.safeName("  Report.DOCX "), "Report")
        XCTAssertEqual(DocumentLibrary.safeName("   "), "Document")
    }

    func testCreateSaveRenameDelete() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("docx-\(UUID().uuidString)")
        let library = DocumentLibrary(directory: dir)
        let a = try XCTUnwrap(library.create(name: "Notes", model: DocTemplate.report.model()))
        let b = try XCTUnwrap(library.create(name: "Notes", model: .empty))
        XCTAssertEqual(b.lastPathComponent, "Notes 2.docx")
        XCTAssertEqual(library.docs.count, 2)

        let text = try library.load(a)
        XCTAssertTrue(text.string.contains("Quarterly Performance Report"))
        let edited = NSMutableAttributedString(attributedString: text)
        edited.append(NSAttributedString(string: "\nAppendix", attributes: DocxStyle.bodyAttributes))
        XCTAssertTrue(library.save(edited, to: a))
        XCTAssertTrue(try library.load(a).string.hasSuffix("Appendix"))
        XCTAssertGreaterThan(DocumentLibrary.summary(of: a)?.words ?? 0, 10)

        let item = try XCTUnwrap(library.docs.first { $0.url == b })
        XCTAssertNotNil(library.rename(item, to: "Ideas"))
        XCTAssertTrue(library.docs.contains { $0.name == "Ideas" })
        library.delete(try XCTUnwrap(library.docs.first { $0.name == "Ideas" }))
        XCTAssertEqual(library.docs.count, 1)
        try? FileManager.default.removeItem(at: dir)
    }

    func testFailedSaveIsKeptUntilItWorks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("docx-\(UUID().uuidString)")
        let library = DocumentLibrary(directory: dir)
        let url = try XCTUnwrap(library.create(name: "Notes", model: DocBuilder.plain("Before")))
        _ = try library.load(url)
        try FileManager.default.removeItem(at: dir)
        XCTAssertFalse(library.save(NSAttributedString(string: "After", attributes: DocxStyle.bodyAttributes), to: url))
        XCTAssertEqual(try library.load(url).string, "After", "opening again shows the newest words")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        library.retrySave()
        XCTAssertTrue(library.unsaved.isEmpty)
        XCTAssertEqual(try library.load(url).string, "After")
        try? FileManager.default.removeItem(at: dir)
    }

    func testEditorWithoutTextIsNeverSavedAsEmpty() {
        XCTAssertNil(EditorController().snapshot())
    }

    func testTextFileFromWindows() throws {
        let text = "H\u{E9}llo"
        let bytes = try XCTUnwrap(text.data(using: .utf16LittleEndian))
        XCTAssertEqual(DocumentLibrary.plainText(Data([0xFF, 0xFE]) + bytes), text)
        XCTAssertEqual(DocumentLibrary.plainText(Data(text.utf8)), text)
    }

    func testTableLongerThanAPageDoesNotEndThePDF() throws {
        let rows = (1...120).map { ["Row \($0)", "Value"] }
        let model = DocxModel(blocks: [.table(DocxTable(rows: rows))] + DocBuilder.plain("After the table").blocks)
        let pdf = try XCTUnwrap(PDFDocument(data: Exporter.pdf(DocxAttributed.attributedString(from: model))))
        XCTAssertGreaterThan(pdf.pageCount, 2)
        XCTAssertTrue(pdf.string?.contains("After the table") == true)
    }
}

final class DesignLogicTests: XCTestCase {
    private func doc(_ name: String, age: TimeInterval, bytes: Int64) -> DocItem {
        DocItem(url: URL(fileURLWithPath: "/tmp/\(name).docx"), modified: Date(timeIntervalSince1970: 1_000_000 - age), bytes: bytes)
    }

    func testSortAndSearch() {
        let docs = [doc("Beta", age: 10, bytes: 5), doc("alpha 10", age: 0, bytes: 1), doc("alpha 2", age: 20, bytes: 9)]
        XCTAssertEqual(LibrarySort.modified.apply(to: docs).map(\.name), ["alpha 10", "Beta", "alpha 2"])
        XCTAssertEqual(LibrarySort.name.apply(to: docs).map(\.name), ["alpha 2", "alpha 10", "Beta"])
        XCTAssertEqual(LibrarySort.size.apply(to: docs).map(\.name), ["alpha 2", "Beta", "alpha 10"])
        XCTAssertEqual(LibrarySort.name.apply(to: docs, search: " ALPHA ").count, 2)
        XCTAssertTrue(LibrarySort.name.apply(to: docs, search: "zzz").isEmpty)
    }

    func testEveryTemplateIsInTheGallery() {
        XCTAssertEqual(Set(DocTemplate.gallery(nil)), Set(DocTemplate.allCases))
        for category in TemplateCategory.allCases {
            XCTAssertFalse(DocTemplate.gallery(category).isEmpty, "\(category) chip shows nothing")
        }
        let reachable = Set(TemplateCategory.allCases.flatMap { DocTemplate.gallery($0) })
        XCTAssertEqual(reachable.count, DocTemplate.designCount)
    }

    func testSketchFollowsTheDocument() {
        var b = DocBuilder()
        b.heading("Title", level: 1, align: .center)
        b.text(String(repeating: "x", count: SketchRow.charactersPerLine + 23))
        b.bullets(["One"])
        b.numbered(["Two"])
        b.table([["A", "B"], ["1", "2"]])
        let rows = SketchRow.rows(for: b.model.blocks)
        XCTAssertEqual(rows.map(\.kind), [.heading(1), .line, .line, .bullet, .number,
                                          .tableRow(columns: 2, header: true), .tableRow(columns: 2, header: false), .gap])
        XCTAssertEqual(rows[0].alignment, .center)
        XCTAssertEqual(rows[1].width, 1, accuracy: 0.001)
        XCTAssertEqual(rows[2].width, 0.5, accuracy: 0.001)
        XCTAssertEqual(SketchRow.rows(for: b.model.blocks, limit: 3).count, 3)
    }

    func testOnlyPDFExportIsPro() {
        XCTAssertEqual(ExportFormat.allCases.filter(\.isPro), [.pdf])
        XCTAssertEqual(ExportFormat.allCases.map(\.ext), ["docx", "pdf", "rtf", "txt"])
    }
}
