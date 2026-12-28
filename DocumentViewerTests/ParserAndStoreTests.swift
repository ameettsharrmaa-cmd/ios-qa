import XCTest
import PDFKit
import UIKit
@testable import DocumentViewer

final class OfficeParserTests: XCTestCase {
    func testWordWriterAndReaderAgree() {
        let paragraphs = SampleContent.wordParagraphs
        let content = DocxParser.parse(data: DocxWriter.data(paragraphs: paragraphs))
        XCTAssertEqual(content.paragraphs, paragraphs)
        XCTAssertEqual(content.tables.count, 0)
        XCTAssertEqual(content.totalPages, 1)
        XCTAssertEqual(DocumentTextLoader.wordText(content),
                       "Team notes\nThe workshop opens at eight and closes at five.\nBring the oak shelf drawings on Monday.\n"
                       + "Deadline: the pine bench is due on Friday.\n\nThank you for keeping the benches clear.")
    }

    func testWordWriterKeepsSpecialCharacters() {
        let text = "Tom & Jerry <tag> \"quoted\" it's\tfine — café ₹ 😀"
        let content = DocxParser.parse(data: DocxWriter.data(paragraphs: [DocxParagraph(text: text, alignment: "BOTH")]))
        XCTAssertEqual(content.paragraphs.first?.text, text)
        XCTAssertEqual(content.paragraphs.first?.alignment, "BOTH")
    }

    /// A Word file as Word writes it: styles, runs with mixed formatting, a link, a table, a footnote.
    func testWordReaderFollowsTheAndroidRules() throws {
        let document = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
            + "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><w:body>"
            + "<w:p><w:pPr><w:pStyle w:val=\"Heading2\"/><w:jc w:val=\"center\"/></w:pPr><w:r><w:t>Chapter</w:t></w:r></w:p>"
            + "<w:p><w:r><w:rPr><w:rFonts w:ascii=\"Georgia\"/><w:sz w:val=\"28\"/></w:rPr><w:t xml:space=\"preserve\">Plain </w:t></w:r>"
            + "<w:r><w:rPr><w:b/><w:i w:val=\"0\"/><w:u w:val=\"single\"/></w:rPr><w:t>strong</w:t></w:r>"
            + "<w:hyperlink r:id=\"rId5\"><w:r><w:t xml:space=\"preserve\"> link</w:t></w:r></w:hyperlink>"
            + "<w:r><w:tab/><w:t>end</w:t><w:footnoteReference w:id=\"2\"/></w:r></w:p>"
            + "<w:p><w:r><w:t xml:space=\"preserve\">   </w:t></w:r></w:p>"
            + "<w:tbl><w:tr><w:tc><w:p><w:r><w:t>A1</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>B1</w:t></w:r></w:p><w:p><w:r><w:t>more</w:t></w:r></w:p></w:tc></w:tr>"
            + "<w:tr><w:tc><w:p><w:r><w:t>A2</w:t></w:r></w:p></w:tc><w:tc><w:p/></w:tc></w:tr></w:tbl>"
            + "<w:p><w:pPr><w:jc w:val=\"right\"/></w:pPr><w:r><w:rPr><w:i/></w:rPr><w:t>Signed</w:t></w:r></w:p>"
            + "<w:sectPr/></w:body></w:document>"
        let footnotes = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
            + "<w:footnotes xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">"
            + "<w:footnote w:id=\"2\"><w:p><w:r><w:t>See the appendix.</w:t></w:r></w:p></w:footnote></w:footnotes>"
        var zip = ZipWriter()
        zip.add("word/document.xml", Data(document.utf8), method: .deflated)
        zip.add("word/footnotes.xml", Data(footnotes.utf8), method: .deflated)
        let content = DocxParser.parse(data: zip.finish())

        XCTAssertEqual(content.paragraphs.count, 4, "the table's paragraphs are not body paragraphs")
        let heading = content.paragraphs[0]
        XCTAssertEqual(heading.text, "Chapter")
        XCTAssertTrue(heading.isHeading)
        XCTAssertEqual(heading.headingLevel, 2)
        XCTAssertEqual(heading.alignment, "CENTER")
        XCTAssertEqual(heading.fontSize, 12)

        let mixed = content.paragraphs[1]
        XCTAssertEqual(mixed.text, "Plain strong link\tend[footnoteRef:2][2: See the appendix.] ")
        XCTAssertTrue(mixed.isBold, "one bold run makes the paragraph bold")
        XCTAssertFalse(mixed.isItalic, "w:i with val 0 is off")
        XCTAssertTrue(mixed.isUnderline)
        XCTAssertEqual(mixed.fontSize, 14, "half points of the first run")
        XCTAssertEqual(mixed.fontFamily, "Georgia")
        XCTAssertEqual(mixed.alignment, "LEFT")
        XCTAssertFalse(mixed.isHeading)

        XCTAssertEqual(content.paragraphs[2], DocxParagraph(text: ""), "a blank paragraph loses its formatting")
        XCTAssertEqual(content.paragraphs[3].alignment, "RIGHT")
        XCTAssertTrue(content.paragraphs[3].isItalic)

        XCTAssertEqual(content.tables, [DocxTable(rows: [["A1", "B1more"], ["A2", ""]])])
    }

    func testBrokenFilesGiveEmptyResults() throws {
        let junk = Data("this is not a zip archive at all, just text".utf8)
        XCTAssertEqual(DocxParser.parse(data: junk), DocxContent(paragraphs: []))
        XCTAssertEqual(XlsxParser.parse(data: junk), XlsxContent(sheets: []))
        XCTAssertEqual(PptxParser.parse(data: junk), PptxContent(slides: [], totalSlides: 0))
        let missing = try TestFolder.make().appendingPathComponent("missing.docx")
        XCTAssertEqual(DocxParser.parse(url: missing).paragraphs.count, 0)
        XCTAssertEqual(XlsxParser.parse(url: missing).sheets.count, 0)
        XCTAssertEqual(PptxParser.parse(url: missing).totalSlides, 0)
        // A Word file is not a spreadsheet.
        let word = DocxWriter.data(paragraphs: [DocxParagraph(text: "x")])
        XCTAssertEqual(XlsxParser.parse(data: word).sheets.count, 0)
        XCTAssertEqual(PptxParser.parse(data: word).totalSlides, 0)
    }

    func testSpreadsheetReader() {
        let content = XlsxParser.parse(data: SampleOfficeFiles.xlsx(sheets: SampleContent.sheets))
        XCTAssertEqual(content.sheets.map { $0.name }, ["Budget", "Summary"])
        let budget = content.sheets[0]
        XCTAssertEqual(budget.headers, ["Item", "Quantity", "Unit price", "Total"])
        XCTAssertEqual(budget.rows, [["Oak shelf", "2", "12.5", "25"], ["Pine bench", "3", "15.5", "46.5"], ["Maple tray", "4", "18.5", "74"]])
        XCTAssertEqual(budget.columnCount, 4)
        XCTAssertEqual(budget.rowCount, 3)
        XCTAssertEqual(content.sheets[1].rows.last, ["Grand total", "145.5"])
        XCTAssertEqual(DocumentTextLoader.sheetText(content),
                       "=== Budget ===\nItem\tQuantity\tUnit price\tTotal\nOak shelf\t2\t12.5\t25\nPine bench\t3\t15.5\t46.5\nMaple tray\t4\t18.5\t74\n\n"
                       + "=== Summary ===\nLabel\tValue\nItems\t3\nGrand total\t145.5\n\n")
    }

    /// Cells as Excel writes them: shared strings, formulas, booleans, errors, dates, gaps.
    func testSpreadsheetCellKinds() {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        let workbook = head + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">"
            + "<sheets><sheet name=\"Data\" sheetId=\"7\" r:id=\"rId3\"/></sheets></workbook>"
        let relations = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + "<Relationship Id=\"rId3\" Type=\"x/worksheet\" Target=\"worksheets/data.xml\"/></Relationships>"
        let shared = head + "<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
            + "<si><t>Name</t></si><si><r><t>Rich </t></r><r><t>text</t></r><rPh><t>skip</t></rPh></si></sst>"
        let styles = head + "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
            + "<numFmts count=\"2\"><numFmt numFmtId=\"164\" formatCode=\"&quot;$&quot;#,##0.00\"/><numFmt numFmtId=\"165\" formatCode=\"dd/mm/yyyy\"/></numFmts>"
            + "<cellXfs count=\"4\"><xf numFmtId=\"0\"/><xf numFmtId=\"14\"/><xf numFmtId=\"164\"/><xf numFmtId=\"165\"/></cellXfs></styleSheet>"
        let sheet = head + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
            + "<row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"C1\" t=\"s\"><v>1</v></c></row>"
            + "<row r=\"3\"><c r=\"A3\"><v>7</v></c><c r=\"B3\"><v>2.75</v></c><c r=\"C3\"><f>A3*2</f><v>14</v></c>"
            + "<c r=\"D3\" t=\"str\"><f>\"a\"&amp;\"b\"</f><v>ab</v></c><c r=\"E3\" t=\"b\"><v>1</v></c><c r=\"F3\" t=\"e\"><v>#DIV/0!</v></c>"
            + "<c r=\"G3\" s=\"2\"/><c r=\"H3\" t=\"inlineStr\"><is><t>inline</t></is></c><c r=\"I3\" s=\"2\"><v>9.5</v></c></row>"
            + "<row r=\"4\"><c r=\"A4\" s=\"1\"><v>46095</v></c><c r=\"B4\" s=\"3\"><v>46095.5</v></c><c r=\"C4\" t=\"b\"><v>0</v></c></row>"
            + "</sheetData></worksheet>"
        var zip = ZipWriter()
        zip.add("xl/workbook.xml", Data(workbook.utf8))
        zip.add("xl/_rels/workbook.xml.rels", Data(relations.utf8))
        zip.add("xl/sharedStrings.xml", Data(shared.utf8))
        zip.add("xl/styles.xml", Data(styles.utf8))
        zip.add("xl/worksheets/data.xml", Data(sheet.utf8), method: .deflated)
        let content = XlsxParser.parse(data: zip.finish())

        XCTAssertEqual(content.sheets.count, 1)
        let data = content.sheets[0]
        XCTAssertEqual(data.name, "Data")
        XCTAssertEqual(data.headers, ["Name", "Rich text"], "the empty cell B1 is not stored, so it is not listed")
        XCTAssertEqual(data.rows.count, 2)
        XCTAssertEqual(data.rows[0], ["7", "2.75", "14.0", "ab", "true", "", "", "inline", "9.5"])
        XCTAssertEqual(data.columnCount, 9)
        let dates = data.rows[1]
        XCTAssertTrue(dates[0].hasPrefix("Sat Mar 14 00:00:00 "), dates[0])
        XCTAssertTrue(dates[0].hasSuffix(" 2026"), dates[0])
        XCTAssertTrue(dates[1].hasPrefix("Sat Mar 14 12:00:00 "), dates[1])
        XCTAssertEqual(dates[2], "false")
    }

    func testDateFormatsAndDayNumbers() {
        XCTAssertTrue(XlsxParser.StyleTable.isDateFormat("dd/mm/yyyy"))
        XCTAssertTrue(XlsxParser.StyleTable.isDateFormat("h:mm AM/PM"))
        XCTAssertTrue(XlsxParser.StyleTable.isDateFormat("[$-409]mmmm d, yyyy"))
        XCTAssertFalse(XlsxParser.StyleTable.isDateFormat("General"))
        XCTAssertFalse(XlsxParser.StyleTable.isDateFormat("#,##0.00"))
        XCTAssertFalse(XlsxParser.StyleTable.isDateFormat("\"days\" 0"))
        XCTAssertFalse(XlsxParser.StyleTable.isDateFormat("0.0%"))
        let utc = TimeZone(secondsFromGMT: 0) ?? .current
        // Java prints "Sat Mar 14 00:00:00 GMT 2026"; the name of the zone in the middle depends on the device.
        func check(_ serial: Double, _ start: String, _ year: String, line: UInt = #line) {
            let text = XlsxParser.javaDateString(serial: serial, date1904: false, timeZone: utc)
            XCTAssertTrue(text.hasPrefix(start + " "), text, line: line)
            XCTAssertTrue(text.hasSuffix(" " + year), text, line: line)
        }
        check(46095, "Sat Mar 14 00:00:00", "2026")
        check(1, "Mon Jan 01 00:00:00", "1900")
        check(61, "Thu Mar 01 00:00:00", "1900")
        check(45658.75, "Wed Jan 01 18:00:00", "2025")
        XCTAssertTrue(XlsxParser.javaDateString(serial: 1, date1904: true, timeZone: utc).hasPrefix("Sat Jan 02 00:00:00 "))
    }

    func testSlideReader() {
        let content = PptxParser.parse(data: SampleOfficeFiles.pptx(slides: SampleContent.slides))
        XCTAssertEqual(content.totalSlides, 3)
        XCTAssertEqual(content.slides[0], PptxSlide(slideNumber: 1, title: "Project plan", content: ["Finish the pine bench\nCheck the timetable"]))
        XCTAssertEqual(content.slides[2], PptxSlide(slideNumber: 3, title: "Questions", content: ["Ask at the front desk"]))
        XCTAssertEqual(DocumentTextLoader.slideText(content),
                       "--- Slide 1 ---\nProject plan\n• Finish the pine bench\nCheck the timetable\n\n"
                       + "--- Slide 2 ---\nNext steps\n• Order more oak\nShare notes with the market\n\n"
                       + "--- Slide 3 ---\nQuestions\n• Ask at the front desk\n\n")
    }

    /// The slide order comes from the presentation, a slide without a title shape takes its first text as title.
    func testSlideOrderAndTitleRules() {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        let namespaces = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
        func shape(_ name: String, _ paragraphs: String) -> String {
            "<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"\(name)\"/></p:nvSpPr><p:txBody>\(paragraphs)</p:txBody></p:sp>"
        }
        func slide(_ shapes: String) -> String {
            head + "<p:sld \(namespaces)><p:cSld><p:spTree>\(shapes)</p:spTree></p:cSld></p:sld>"
        }
        let presentation = head + "<p:presentation \(namespaces)><p:sldIdLst><p:sldId id=\"256\" r:id=\"rId7\"/><p:sldId id=\"257\" r:id=\"rId2\"/></p:sldIdLst></p:presentation>"
        let relations = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + "<Relationship Id=\"rId2\" Type=\"x/slide\" Target=\"slides/slide1.xml\"/><Relationship Id=\"rId7\" Type=\"x/slide\" Target=\"/ppt/slides/slide2.xml\"/></Relationships>"
        let first = slide(shape("TextBox 3", "<a:p><a:r><a:t>Body before</a:t></a:r></a:p>")
            + shape("Subtitle 2", "<a:p><a:r><a:t>Sub</a:t></a:r><a:br/><a:fld><a:t>7</a:t></a:fld></a:p>")
            + shape("Title 1", "<a:p><a:r><a:t>Late title</a:t></a:r></a:p>")
            + shape("Empty 9", "<a:p><a:endParaRPr/></a:p>"))
        let second = slide(shape("TextBox 1", "<a:p><a:r><a:t>Only text</a:t></a:r></a:p>") + shape("TextBox 2", "<a:p><a:r><a:t>Second</a:t></a:r></a:p>"))
        var zip = ZipWriter()
        zip.add("ppt/presentation.xml", Data(presentation.utf8))
        zip.add("ppt/_rels/presentation.xml.rels", Data(relations.utf8))
        zip.add("ppt/slides/slide1.xml", Data(first.utf8))
        zip.add("ppt/slides/slide2.xml", Data(second.utf8))
        let content = PptxParser.parse(data: zip.finish())
        XCTAssertEqual(content.totalSlides, 2)
        XCTAssertEqual(content.slides[0], PptxSlide(slideNumber: 1, title: "Only text", content: ["Second"]), "rId7 is the first slide")
        // "Subtitle 2" contains the word title and comes first, so it becomes the title.
        XCTAssertEqual(content.slides[1], PptxSlide(slideNumber: 2, title: "Sub\n7", content: ["Body before", "Late title"]))
    }

    func testZipRoundTrip() throws {
        var zip = ZipWriter()
        let long = Data(String(repeating: "abcdefghij", count: 5000).utf8)
        zip.add("a.txt", Data("hello".utf8))
        zip.add("folder/b.txt", long, method: .deflated)
        let archive = zip.finish()
        XCTAssertLessThan(archive.count, long.count / 4)
        let entries = try ZipReader.entries(archive)
        XCTAssertEqual(entries["a.txt"], Data("hello".utf8))
        XCTAssertEqual(entries["folder/b.txt"], long)
        XCTAssertThrowsError(try ZipReader.read(Data("no".utf8)))
    }
}

@MainActor
final class StoreTests: XCTestCase {
    func testInsertGetUpdateDelete() throws {
        let store = try TestFolder.store()
        XCTAssertTrue(store.getAllDocuments().isEmpty)
        let older = DocItem(id: "1", fileName: "Old.txt", fileType: .txt, size: 5, lastModified: 100, filePath: "documents/Old.txt")
        let newer = DocItem(id: "2", fileName: "New report.docx", fileType: .docx, size: 50, lastModified: 200, filePath: "documents/New report.docx")
        store.insertDocument(older)
        store.insertDocument(newer)
        XCTAssertEqual(store.getAllDocuments().map { $0.id }, ["2", "1"], "newest first")
        XCTAssertEqual(store.getDocument("1"), older)
        XCTAssertNil(store.getDocument("9"))
        XCTAssertEqual(store.searchDocuments("REPORT").map { $0.id }, ["2"], "search ignores case")
        XCTAssertEqual(store.searchDocuments("o").count, 2)
        XCTAssertEqual(store.getDocumentsByType(.txt).map { $0.id }, ["1"])

        var changed = older
        changed.isStarred = true
        store.insertDocument(changed)
        XCTAssertEqual(store.documents.count, 2, "the same id replaces the row")
        XCTAssertEqual(store.getDocument("1")?.isStarred, true)

        store.updateLastAccessed("1", now: 999)
        XCTAssertEqual(store.getAllDocuments().first?.id, "1")
        store.deleteDocument("2")
        XCTAssertEqual(store.documents.map { $0.id }, ["1"])
        store.deleteAllDocuments()
        XCTAssertTrue(store.documents.isEmpty)
    }

    func testListSurvivesARestart() throws {
        let folder = try TestFolder.make()
        let database = folder.appendingPathComponent("document_viewer.json")
        let store = DocumentStore(filesRoot: folder, databaseURL: database)
        let item = try store.addFile(data: Data("hello".utf8), fileName: "note.txt")
        XCTAssertEqual(item.id, JavaHash.id(forPath: "documents/note.txt"))
        XCTAssertEqual(item.fileType, .txt)
        XCTAssertEqual(item.size, 5)
        XCTAssertEqual(item.filePath, "documents/note.txt")
        let again = DocumentStore(filesRoot: folder, databaseURL: database)
        XCTAssertEqual(again.documents, [item])
        XCTAssertEqual(try String(contentsOf: again.url(for: item), encoding: .utf8), "hello")
    }

    func testImportRenameDelete() throws {
        let store = try TestFolder.store()
        let outside = try TestFolder.make().appendingPathComponent("Letter.docx")
        try DocxWriter.data(paragraphs: [DocxParagraph(text: "Dear neighbours")]).write(to: outside)
        let item = try store.importFile(from: outside)
        XCTAssertEqual(item.fileName, "Letter.docx")
        XCTAssertEqual(item.fileType, .docx)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: item).path))
        XCTAssertGreaterThan(item.size, 100)
        // Importing the same name again replaces the row, as the same id is built from the path.
        _ = try store.importFile(from: outside)
        XCTAssertEqual(store.documents.count, 1)

        XCTAssertTrue(store.renameDocument(item.id, to: "Renamed.docx"))
        let renamed = try XCTUnwrap(store.getDocument(item.id))
        XCTAssertEqual(renamed.fileName, "Renamed.docx")
        XCTAssertEqual(renamed.filePath, "documents/Renamed.docx")
        XCTAssertEqual(renamed.fileType, .docx)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: renamed).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: item).path))
        XCTAssertFalse(store.renameDocument("nope", to: "x.txt"))

        store.deleteDocumentAndFile(item.id)
        XCTAssertTrue(store.documents.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: renamed).path))
        XCTAssertThrowsError(try store.importFile(from: outside.deletingLastPathComponent().appendingPathComponent("gone.pdf")))
    }

    func testCreateDocument() throws {
        let store = try TestFolder.store()
        let word = try store.createDocument(name: "Plan", type: .docx)
        XCTAssertEqual(word.fileName, "Plan.docx")
        XCTAssertEqual(word.fileType, .docx)
        XCTAssertEqual(DocxParser.parse(url: store.url(for: word)).paragraphs, [DocxParagraph(text: "")])
        XCTAssertEqual(DocumentTextLoader.editorText(url: store.url(for: word), type: .docx), "")
        let text = try store.createDocument(name: "notes.TXT", type: .txt)
        XCTAssertEqual(text.fileName, "notes.TXT", "an ending that is already there is kept")
        XCTAssertEqual(text.size, 0)
        XCTAssertThrowsError(try store.createDocument(name: "Plan", type: .docx)) { error in
            XCTAssertEqual(error.localizedDescription, "A document with that name already exists")
        }
        XCTAssertEqual(store.freeFileName(base: "Plan", ending: "docx"), "Plan (1).docx")
        XCTAssertEqual(store.freeFileName(base: "Other", ending: "pdf"), "Other.pdf")
    }

    func testOpeningMovesADocumentToTheTop() throws {
        let store = try TestFolder.store()
        store.insertDocument(DocItem(id: "1", fileName: "a.txt", fileType: .txt, size: 1, lastModified: 100, filePath: "documents/a.txt"))
        store.insertDocument(DocItem(id: "2", fileName: "b.txt", fileType: .txt, size: 1, lastModified: 200, filePath: "documents/b.txt"))
        let opened = try XCTUnwrap(store.openDocument("1"))
        XCTAssertGreaterThan(opened.lastModified, 200)
        XCTAssertEqual(store.getAllDocuments().first?.id, "1")
        XCTAssertNil(store.openDocument("missing"))
    }

    func testSampleDocumentsAreTheAndroidOnes() throws {
        let store = try TestFolder.store()
        let samples = SampleDocumentGenerator.generateSampleDocuments(in: store)
        XCTAssertEqual(samples.map { $0.fileName }, ["sample_text.txt", "sample_data.csv", "sample_report.html", "README.md"])
        XCTAssertEqual(samples.map { $0.fileType }, [.txt, .unknown, .unknown, .txt])
        XCTAssertTrue(store.documents.isEmpty, "the generator only writes files")
        let text = DocumentTextLoader.viewerText(url: store.url(for: samples[0]), type: .txt)
        XCTAssertEqual(text, "Welcome to DocumentViewer!\n\nThis is a sample text document.\nYou can edit this content using the editor.\n"
                       + "Format text with bold, italic, and underline.\nUse undo/redo to manage your changes.\n")
        XCTAssertTrue(DocumentTextLoader.viewerText(url: store.url(for: samples[1]), type: .unknown).hasPrefix("Name,Age,City,Department\nJohn Doe,30,New York,Engineering\n"))
        let html = DocumentTextLoader.viewerText(url: store.url(for: samples[2]), type: .unknown)
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>\n<html>\n<head><title>Quarterly Report</title></head>"))
        XCTAssertTrue(html.contains("        <tr><td>Q4</td><td>$25,000</td><td>25%</td></tr>\n    </table>\n</body>\n</html>"))
        XCTAssertEqual(DocumentTextLoader.viewerText(url: store.url(for: samples[3]), type: .txt),
                       "# DocumentViewer Sample\n\n## Features\n- View multiple document formats\n- Edit documents\n- Cloud sync\n- Document conversion\n")

        SampleContent.fill(store)
        XCTAssertEqual(store.getAllDocuments().map { $0.fileName },
                       ["Team notes.docx", "Workshop budget.xlsx", "Project plan.pptx", "User guide.pdf",
                        "sample_text.txt", "sample_data.csv", "sample_report.html", "README.md"])
        XCTAssertEqual(DocumentTextLoader.viewerText(url: store.documentsDir.appendingPathComponent("missing.txt"), type: .txt).hasPrefix("File not found: "), true)
    }

    func testSessionStore() {
        let defaults = TestFolder.defaults()
        let session = SessionStore(defaults: defaults)
        XCTAssertFalse(session.isLoggedIn())
        XCTAssertFalse(session.hasServerAccess())
        XCTAssertNil(session.bearer())
        session.setGuestMode(true)
        XCTAssertTrue(session.isLoggedIn())
        XCTAssertTrue(session.isGuest())
        XCTAssertFalse(session.hasServerAccess())
        session.saveAuth(token: "abc", userId: "u1", email: "sam@example.com")
        XCTAssertFalse(session.isGuest(), "a login ends guest mode")
        XCTAssertTrue(session.hasServerAccess())
        XCTAssertEqual(session.bearer(), "Bearer abc")
        XCTAssertEqual(defaults.string(forKey: "jwt_token"), "abc")
        XCTAssertEqual(defaults.string(forKey: "user_id"), "u1")
        XCTAssertEqual(defaults.string(forKey: "user_email"), "sam@example.com")
        // A new object reads what was saved.
        XCTAssertEqual(SessionStore(defaults: defaults).getToken(), "abc")
        session.setGuestMode(true)
        XCTAssertNil(session.getToken(), "guest mode removes the login")
        XCTAssertNil(defaults.string(forKey: "user_email"))
        session.clearAuth()
        XCTAssertFalse(session.isLoggedIn())
    }
}
