import XCTest
import UIKit
@testable import DocumentViewer

/// Saving an edited Word file must not lose what the editor does not show.
final class DocxPatcherTests: XCTestCase {
    private let picture = Data([0x89, 0x50, 0x4E, 0x47, 0, 1, 2, 3])

    /// Heading, mixed paragraph with a note, table, picture, two lines in one paragraph, last line, section.
    private func wordFile() -> Data {
        let body = "<w:p><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr><w:r><w:t>Report</w:t></w:r></w:p>"
            + "<w:p><w:r><w:t xml:space=\"preserve\">Plain &amp; </w:t></w:r><w:r><w:rPr><w:b/><w:color w:val=\"FF0000\"/></w:rPr><w:t>red</w:t></w:r>"
            + "<w:r><w:t xml:space=\"preserve\"> words</w:t></w:r><w:r><w:footnoteReference w:id=\"2\"/></w:r><w:r><w:t xml:space=\"preserve\"> here</w:t></w:r></w:p>"
            + "<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Oak</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>42</w:t></w:r></w:p></w:tc></w:tr></w:tbl>"
            + "<w:p><w:r><w:t>Photo:</w:t></w:r><w:r><w:drawing><a:blip r:embed=\"rId9\"/></w:drawing></w:r></w:p>"
            + "<w:p><w:r><w:t>one</w:t><w:br/><w:t>two</w:t></w:r></w:p>"
            + "<w:p/>"
            + "<w:p><w:r><w:t>End</w:t></w:r></w:p><w:sectPr><w:pgSz w:w=\"1\"/></w:sectPr>"
        let document = "<?xml version=\"1.0\"?><w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" "
            + "xmlns:r=\"urn:r\" xmlns:a=\"urn:a\"><w:body>" + body + "</w:body></w:document>"
        let notes = "<w:footnotes xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">"
            + "<w:footnote w:id=\"2\"><w:p><w:r><w:t>See B.</w:t></w:r></w:p></w:footnote></w:footnotes>"
        var zip = ZipWriter()
        zip.add("[Content_Types].xml", Data("<Types/>".utf8))
        zip.add("word/document.xml", Data(document.utf8), method: .deflated)
        zip.add("word/footnotes.xml", Data(notes.utf8))
        zip.add("word/media/image1.png", picture)
        return zip.finish()
    }

    private func shown(_ data: Data) -> String { DocumentTextLoader.wordText(DocxParser.parse(data: data)) }

    private func xml(_ data: Data) throws -> String {
        String(decoding: try XCTUnwrap(try ZipReader.entries(data)["word/document.xml"]), as: UTF8.self)
    }

    private func patch(_ data: Data, _ change: (String) -> String, format: DocxPatcher.Format = .init()) throws -> Data {
        let wanted = change(shown(data))
        let out = try XCTUnwrap(DocxPatcher.patched(data, text: wanted, format: format))
        XCTAssertEqual(shown(out), wanted, "the editor shows what was saved")
        let xml = try self.xml(out)
        XCTAssertTrue(xml.contains("<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Oak</w:t>"), "the table is lost")
        XCTAssertTrue(xml.contains("<w:drawing><a:blip r:embed=\"rId9\"/></w:drawing>"), "the picture is lost")
        XCTAssertTrue(xml.contains("<w:sectPr><w:pgSz w:w=\"1\"/></w:sectPr></w:body>"), "the page setup is lost")
        let parts = try ZipReader.entries(out)
        XCTAssertEqual(parts["word/media/image1.png"], picture)
        XCTAssertEqual(parts.count, 4)
        return out
    }

    func testNothingChangedKeepsTheText() throws {
        let data = wordFile()
        XCTAssertEqual(shown(data), "Report\nPlain & red words[footnoteRef:2] here[2: See B.] \nPhoto:\none\ntwo\n\nEnd")
        let out = try patch(data) { $0 }
        XCTAssertEqual(DocxParser.parse(data: out), DocxParser.parse(data: data))
    }

    func testAChangedWordKeepsTheFormatAroundIt() throws {
        let out = try patch(wordFile()) { $0.replacingOccurrences(of: "red words", with: "redder new words") }
        let xml = try self.xml(out)
        XCTAssertTrue(xml.contains("<w:rPr><w:b/><w:color w:val=\"FF0000\"/></w:rPr><w:t xml:space=\"preserve\">redder"), xml)
        XCTAssertTrue(xml.contains("Plain &amp; "), xml)
        XCTAssertTrue(xml.contains("<w:footnoteReference w:id=\"2\"/>"), xml)
    }

    func testNewLinesAtTheTopInTheMiddleAndAtTheEnd() throws {
        let out = try patch(wordFile()) { "First\n" + $0.replacingOccurrences(of: "Photo:", with: "Photo:\nBelow it") + "\nLast" }
        let content = DocxParser.parse(data: out)
        XCTAssertEqual(content.paragraphs.count, 9, "three more paragraphs; the two lines of one paragraph stay together")
        XCTAssertEqual(try xml(out).components(separatedBy: "<w:sectPr>").count, 2)
    }

    func testALineBetweenTwoLinesOfOneParagraphStaysInIt() throws {
        let out = try patch(wordFile()) { $0.replacingOccurrences(of: "one\ntwo", with: "one\nand\ntwo") }
        XCTAssertEqual(DocxParser.parse(data: out).paragraphs.count, 6)
    }

    func testRemovedLinesAndAnEmptyLineTypedInto() throws {
        let removed = try patch(wordFile()) { $0.replacingOccurrences(of: "Report\n", with: "") }
        XCTAssertFalse(try xml(removed).contains("Heading1"))
        _ = try patch(wordFile()) { $0.replacingOccurrences(of: "two\n\nEnd", with: "two\nfilled\nEnd") }
        _ = try patch(wordFile()) { $0.replacingOccurrences(of: "Report\nPlain", with: "Report Plain") }
    }

    func testTheLineOfAPictureCannotTakeThePictureAway() throws {
        let data = wordFile()
        let wanted = shown(data).replacingOccurrences(of: "Photo:\n", with: "")
        let out = try XCTUnwrap(DocxPatcher.patched(data, text: wanted, format: .init()))
        XCTAssertTrue(try xml(out).contains("<w:drawing>"))
        XCTAssertFalse(shown(out).contains("Photo:"))
    }

    func testAParagraphSplitBeforeItsNoteKeepsTheNote() throws {
        let out = try patch(wordFile()) { $0.replacingOccurrences(of: "red words", with: "red\nwords") }
        XCTAssertEqual(try xml(out).components(separatedBy: "footnoteReference w:id=\"2\"").count, 2, "exactly one reference")
    }

    func testAllTextDeleted() throws {
        let out = try XCTUnwrap(DocxPatcher.patched(wordFile(), text: "", format: .init()))
        XCTAssertEqual(shown(out).trimmingCharacters(in: .newlines), "")
        XCTAssertTrue(try xml(out).contains("Oak"))
    }

    func testOnlyChosenFormatIsWritten() throws {
        let out = try patch(wordFile(), { $0 }, format: .init(italic: true, fontSize: 18, justify: "center"))
        let xml = try self.xml(out)
        XCTAssertTrue(xml.contains("<w:rPr><w:b/><w:i/><w:color w:val=\"FF0000\"/><w:sz w:val=\"36\"/></w:rPr>"), xml)
        XCTAssertTrue(xml.contains("<w:pStyle w:val=\"Heading1\"/><w:jc w:val=\"center\"/>"), xml)
        let content = DocxParser.parse(data: out)
        XCTAssertFalse(content.paragraphs[0].isBold)
        XCTAssertTrue(content.paragraphs[1].isBold)
    }

    func testTheEditorSavesOnlyWhatChangedOnItsBar() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        defer { try? FileManager.default.removeItem(at: url) }
        try wordFile().write(to: url)
        let before = EditorState(text: "", isBold: false, isItalic: false, isUnderline: false, fontSize: 14, alignment: .left)
        XCTAssertTrue(EditorSaver.save(text: shown(wordFile()) + " now", to: url, type: .docx, bold: false, italic: false,
                                       underline: false, fontSize: 14, alignment: .left, since: before))
        let content = DocxParser.parse(url: url)
        XCTAssertEqual(content.paragraphs.last?.text, "End now")
        XCTAssertEqual(content.paragraphs[1].isBold, true, "bold words stay bold")
        XCTAssertEqual(content.tables, [DocxTable(rows: [["Oak", "42"]])])
    }

    func testAPageOfThisAppShowsItsOwnLookAgain() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(DocxWriter.write(url: url, paragraphs: [DocxParagraph(text: "Hi", isBold: true, fontSize: 20)]))
        let read = EditorContent.read(url: url, type: .docx, notepadPage: false)
        XCTAssertEqual(read.style?.isBold, true)
        XCTAssertEqual(read.style?.fontSize, 20)
        XCTAssertFalse(read.canAutosave)
    }

    func testFilesThatTextWouldDestroyAreRefusedAndUntouched() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zip = wordFile()
        let files: [(String, Data)] = [("a.xlsx", zip), ("a.pptx", zip), ("a.xls", zip), ("a.doc", zip), ("a.ppt", zip),
                                       ("a.pdf", Data("%PDF-1.4".utf8)), ("a.png", picture),
                                       ("a.jpg", Data([0xFF, 0xD8, 0xFF, 0xE1, 9])), ("broken.docx", Data("broken".utf8))]
        for (name, data) in files {
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            XCTAssertFalse(EditorSaver.save(text: "text", to: url, type: .detect(name), bold: false, italic: false,
                                            underline: false, fontSize: 14, alignment: .left), name)
            XCTAssertEqual(try Data(contentsOf: url), data, name)
            if name != "broken.docx" { XCTAssertFalse(DocumentTextLoader.canEdit(url: url, type: .detect(name)), name) }
        }
        for name in ["a.csv", "a.md"] {
            let url = folder.appendingPathComponent(name)
            try Data("x,y ✓".utf8).write(to: url)
            XCTAssertTrue(DocumentTextLoader.canEdit(url: url, type: .detect(name)), name)
            XCTAssertTrue(EditorSaver.save(text: "z", to: url, type: .detect(name), bold: false, italic: false,
                                           underline: false, fontSize: 14, alignment: .left), name)
        }
    }

    /// Every real Word file: one word typed at the end of the first line. Everything else stays.
    func testEveryRealWordFileKeepsItsPartsAndTables() throws {
        for doc in try RealDocs.manifest().docx {
            let data = try Data(contentsOf: try RealDocs.url(doc.file))
            let before = DocxParser.parse(data: data)
            var lines = DocumentTextLoader.wordText(before).components(separatedBy: "\n")
            lines.append("One more line")
            let out = try XCTUnwrap(DocxPatcher.patched(data, text: lines.joined(separator: "\n"), format: .init()), doc.file)
            let after = DocxParser.parse(data: out)
            XCTAssertEqual(after.tables, before.tables, doc.file)
            XCTAssertEqual(Array(after.paragraphs.dropLast()), before.paragraphs, doc.file)
            XCTAssertEqual(after.paragraphs.last?.text, "One more line", doc.file)
            let old = try ZipReader.entries(data)
            let new = try ZipReader.entries(out)
            XCTAssertEqual(old.count, new.count, doc.file)
            for (name, part) in old where name != "word/document.xml" { XCTAssertEqual(new[name], part, "\(doc.file): \(name)") }
        }
    }
}
