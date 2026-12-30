import XCTest
import PDFKit
import UIKit
@testable import DocumentViewer

/// Ordinary documents (Word articles, a 99-page notice, a locked PDF, Excel, PowerPoint, text files, pictures,
/// old Office files) put through every way the app opens, edits and converts files. The files are not in the
/// repository: on CI they are copied into `DocumentViewerTests/RealDocs/` together with realdocs.json, which says
/// what each file contains according to other software. Without them these tests are skipped.
enum RealDocs {
    struct Word: Decodable {
        let file: String
        let characters: Int
        let phrases: [String]
        let images, tables, notes, links, headerFooter, pageWidth: Int
    }

    struct PageWords: Decodable {
        let page: Int
        let words: [String]
    }

    struct PDF: Decodable {
        let file: String
        let locked: Bool
        let pages: Int
        let words: [PageWords]
    }

    struct Manifest: Decodable {
        let docx: [Word]
        let pdf: [PDF]
    }

    private final class Token {}

    static func manifest() throws -> Manifest {
        guard let url = Bundle(for: Token.self).url(forResource: "realdocs", withExtension: "json") else {
            throw XCTSkip("Real documents are only added on CI")
        }
        return try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
    }

    static func url(_ file: String) throws -> URL {
        let name = file as NSString
        return try XCTUnwrap(Bundle(for: Token.self).url(forResource: name.deletingPathExtension, withExtension: name.pathExtension),
                             "\(file) is missing from the test bundle")
    }

    static func plain(_ text: String) -> String { TestText.plain(text) }

    static func missing(_ phrases: [String], in text: String) -> [String] {
        let all = plain(text)
        return phrases.filter { !all.contains($0) }
    }

    /// The Android reader (Apache POI) writes "[footnoteRef:1]" where a footnote is marked. Other software
    /// does not, so the marks are taken out before the text is compared with what other software read.
    static func withoutNoteMarks(_ text: String) -> String {
        guard let marks = try? NSRegularExpression(pattern: "\\[(footnote|endnote)Ref:-?[0-9]+\\]") else { return text }
        return marks.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
    }

    /// The same for text that came out of a PDF, where a line break can fall inside a mark:
    /// the marks are removed after spacing and punctuation are gone.
    static func missingIgnoringNoteMarks(_ phrases: [String], in text: String) -> [String] {
        var all = plain(text)
        if let marks = try? NSRegularExpression(pattern: "(footnote|endnote)ref[0-9]+") {
            all = marks.stringByReplacingMatches(in: all, range: NSRange(location: 0, length: (all as NSString).length), withTemplate: "")
        }
        return phrases.filter { !all.contains($0) }
    }

    /// Everything the Word reader found: the paragraphs, then the table cells.
    static func allText(_ content: DocxContent) -> String {
        var text = DocumentTextLoader.wordText(content)
        for table in content.tables {
            for row in table.rows { text += "\n" + row.joined(separator: "\t") }
        }
        return withoutNoteMarks(text)
    }
}

extension XCTestCase {
    /// Keeps a file in the results, so it can be opened in Word or a PDF reader afterwards.
    @nonobjc func keep(_ data: Data, _ name: String) {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: name.hasSuffix(".pdf") ? "com.adobe.pdf" : "public.data")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor
final class RealDocumentTests: XCTestCase {
    private static let pictures = ["Tall photo.jpg", "Wide photo.jpg", "Form page.jpg", "Drawing.png",
                                   "Small picture.webp", "Chart.gif", "Old scan.bmp", "Fax.tiff"]
    private static let oldOffice: [(String, DocFileType)] = [("Old letter.doc", .doc), ("Old budget.xls", .xls), ("Old plan.ppt", .ppt)]

    /// Imports a real file into a fresh store, as the Files picker does.
    private func imported(_ file: String, into store: DocumentStore) throws -> DocItem {
        try store.importFile(from: try RealDocs.url(file))
    }

    // MARK: Opening

    func testWordFilesOpenWithTheirTextAndTables() throws {
        let store = try TestFolder.store()
        for doc in try RealDocs.manifest().docx {
            let item = try imported(doc.file, into: store)
            XCTAssertEqual(item.fileType, .docx, doc.file)
            let content = DocxParser.parse(url: store.url(for: item))
            XCTAssertFalse(content.paragraphs.isEmpty, doc.file)
            XCTAssertEqual(RealDocs.missing(doc.phrases, in: RealDocs.allText(content)), [], "\(doc.file): text")
            XCTAssertEqual(content.tables.count, doc.tables, "\(doc.file): tables")
            // What the viewer and the editor show: the body paragraphs, one per line.
            let shown = DocumentTextLoader.viewerText(url: store.url(for: item), type: item.fileType)
            XCTAssertEqual(shown.components(separatedBy: "\n").count >= content.paragraphs.count, true, doc.file)
            XCTAssertEqual(DocumentTextLoader.editorText(url: store.url(for: item), type: item.fileType), shown, doc.file)
            XCTAssertGreaterThanOrEqual(DocumentTextLoader.pageCount(shown), 1)
            print("REAL: \(doc.file) | \(content.paragraphs.count) paragraphs, \(content.tables.count) tables")
        }
    }

/// What the reader finds in every Word file, checked against what other software found (realdocs.json)
    /// and against the reader's own writer. Nothing here depends on the wording of one set of files.
    func testWordFormattingIsRead() throws {
        for doc in try RealDocs.manifest().docx {
            let content = DocxParser.parse(url: try RealDocs.url(doc.file))
            let body = RealDocs.withoutNoteMarks(DocumentTextLoader.wordText(content))

            // The amount of text: not less than other software counted (nothing lost), and not much more
            // (nothing read twice). Footnotes are added after their paragraph, so files with notes may have more.
            let letters = RealDocs.allText(content).unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
            XCTAssertGreaterThanOrEqual(letters, doc.characters, "\(doc.file): text is missing")
            let most = Double(doc.characters) * (doc.notes > 0 ? 1.6 : 1.1)
            XCTAssertLessThanOrEqual(Double(letters), most, "\(doc.file): more text than the file has")

            // The document starts with the first sentence other software read (when that one is not in a table).
            let first = try XCTUnwrap(doc.phrases.first, doc.file)
            let plainBody = RealDocs.plain(body)
            if plainBody.contains(first) {
                XCTAssertTrue(plainBody.hasPrefix(first), "\(doc.file) does not start with its first sentence: \(body.prefix(80))")
                let opening = try XCTUnwrap(content.paragraphs.first { !$0.text.isEmpty }, doc.file)
                let plainOpening = RealDocs.plain(RealDocs.withoutNoteMarks(opening.text))
                XCTAssertTrue(plainOpening.hasPrefix(first) || first.hasPrefix(plainOpening), "\(doc.file): first paragraph is \(opening.text.prefix(80))")
            } else {
                XCTAssertGreaterThan(doc.tables, 0, "\(doc.file): the first sentence is neither in the text nor can it be in a table")
            }

            // Tables: as many as other software found, each with rows and cells.
            XCTAssertEqual(content.tables.count, doc.tables, "\(doc.file): tables")
            for table in content.tables {
                XCTAssertFalse(table.rows.isEmpty, "\(doc.file): a table without rows")
                XCTAssertFalse(table.rows.contains { $0.isEmpty }, "\(doc.file): a table row without cells")
            }

            // Footnotes and endnotes: the mark in the text and the note after it, as Apache POI gives them.
            let raw = DocumentTextLoader.wordText(content) + content.tables.map { $0.rows.map { $0.joined() }.joined() }.joined()
            if doc.notes > 0 {
                XCTAssertTrue(raw.contains("[footnoteRef:") || raw.contains("[endnoteRef:"), "\(doc.file): no note mark although the file has \(doc.notes) notes")
            } else {
                XCTAssertFalse(raw.contains("noteRef:"), "\(doc.file): a note mark although the file has no notes")
            }

            // Paragraph values make sense.
            for paragraph in content.paragraphs {
                XCTAssertTrue(paragraph.fontSize > 0 && paragraph.fontSize < 200, "\(doc.file): font size \(paragraph.fontSize)")
                XCTAssertEqual(paragraph.isHeading, paragraph.headingLevel > 0, "\(doc.file): heading level \(paragraph.headingLevel)")
                if paragraph.text.isEmpty {
                    XCTAssertEqual(paragraph, DocxParagraph(text: ""), "\(doc.file): a blank paragraph with formatting")
                }
            }
            XCTAssertEqual(content.totalPages, max(content.paragraphs.count / 30, 1), doc.file)

            // The formatting the reader found survives the app's own writer and reader.
            let again = DocxParser.parse(data: DocxWriter.data(paragraphs: content.paragraphs))
            XCTAssertEqual(again.paragraphs.count, content.paragraphs.count, "\(doc.file): paragraphs after writing")
            for (index, pair) in zip(content.paragraphs, again.paragraphs).enumerated() {
                let (before, after) = pair
                // The writer puts a paragraph on one line: a line break inside it becomes a space.
                let oneLine = before.text.replacingOccurrences(of: "\n", with: " ")
                XCTAssertEqual(after.text, oneLine, "\(doc.file) paragraph \(index + 1): text")
                XCTAssertEqual(after.isBold, before.isBold, "\(doc.file) paragraph \(index + 1): bold")
                XCTAssertEqual(after.isItalic, before.isItalic, "\(doc.file) paragraph \(index + 1): italic")
                XCTAssertEqual(after.isUnderline, before.isUnderline, "\(doc.file) paragraph \(index + 1): underline")
                XCTAssertEqual(after.fontSize, before.fontSize, "\(doc.file) paragraph \(index + 1): size")
            }
            let bold = content.paragraphs.filter { $0.isBold }.count
            let headings = content.paragraphs.filter { $0.isHeading }.count
            print("REAL: \(doc.file) | \(content.paragraphs.count) paragraphs, \(headings) headings, \(bold) bold, \(letters) letters (other software: \(doc.characters))")
        }
    }

    func testPDFsOpenAndALockedOneIsReportedAsLocked() throws {
        let store = try TestFolder.store()
        for file in try RealDocs.manifest().pdf {
            let item = try imported(file.file, into: store)
            XCTAssertEqual(item.fileType, .pdf, file.file)
            let state = PdfInfo.state(of: store.url(for: item))
            if file.locked {
                XCTAssertEqual(state, .locked, file.file)
                continue
            }
            XCTAssertEqual(state, .open(pages: file.pages), file.file)
            let document = try XCTUnwrap(PDFDocument(url: store.url(for: item)), file.file)
            for page in file.words {
                let text = RealDocs.plain(document.page(at: page.page)?.string ?? "")
                XCTAssertEqual(page.words.filter { !text.contains($0) }, [], "\(file.file) page \(page.page + 1)")
            }
            print("REAL: \(file.file) | \(document.pageCount) pages")
        }
    }

    func testExcelFileOpens() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        let item = try imported("Workshop budget.xlsx", into: store)
        XCTAssertEqual(item.fileType, .xlsx)
        let content = XlsxParser.parse(url: store.url(for: item))
        XCTAssertEqual(content.sheets.map { $0.name }, ["Budget", "Summary"])
        let budget = content.sheets[0]
        XCTAssertEqual(budget.headers, ["Item", "Quantity", "Unit price", "Total"])
        XCTAssertEqual(budget.rowCount, 12)
        XCTAssertEqual(budget.columnCount, 4)
        XCTAssertEqual(budget.rows[0], ["Oak shelf", "2", "12.5", "25.0"], "a formula result is printed as a Java double")
        XCTAssertEqual(budget.rows[9].first, "Step ladder")
        XCTAssertEqual(budget.rows[10], ["Grand total", "", "1937.5"], "the empty cell B12 is not stored in the file")
        XCTAssertEqual(budget.rows[11], ["Average price", "26.0", ""])
        let summary = content.sheets[1]
        XCTAssertEqual(summary.headers, ["Workshop summary"])
        XCTAssertEqual(summary.rows[0], ["Budget total", "1937.5"])
        XCTAssertEqual(summary.rows[1], ["Items", "10.0"])
        XCTAssertEqual(summary.rows[2].first, "Opened")
        let opened = summary.rows[2].last ?? ""
        XCTAssertTrue(opened.hasPrefix("Sat Mar 14 00:00:00 "), opened)
        XCTAssertTrue(opened.hasSuffix(" 2026"), opened)
        XCTAssertEqual(summary.rows[3], ["Share", "0.125"])
        let shown = DocumentTextLoader.viewerText(url: store.url(for: item), type: .xlsx)
        XCTAssertTrue(shown.hasPrefix("=== Budget ===\nItem\tQuantity\tUnit price\tTotal\nOak shelf\t2\t12.5\t25.0\n"), shown)
        XCTAssertTrue(shown.contains("\n=== Summary ===\nWorkshop summary\nBudget total\t1937.5\n"), shown)
    }

    func testPowerPointFileOpens() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        let item = try imported("Workshop plan.pptx", into: store)
        XCTAssertEqual(item.fileType, .pptx)
        let content = PptxParser.parse(url: store.url(for: item))
        XCTAssertEqual(content.totalSlides, 6)
        XCTAssertEqual(content.slides.map { $0.slideNumber }, [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(content.slides[0], PptxSlide(slideNumber: 1, title: "Workshop plan, slide 1",
                                                    content: ["Finish the pine bench\nCheck the timetable\nShare notes with the market"]))
        XCTAssertEqual(content.slides[5].title, "Workshop plan, slide 6")
        XCTAssertEqual(content.slides[5].content.first?.hasPrefix("Finish the bread board"), true)
        let shown = DocumentTextLoader.viewerText(url: store.url(for: item), type: .pptx)
        XCTAssertTrue(shown.hasPrefix("--- Slide 1 ---\nWorkshop plan, slide 1\n• Finish the pine bench\n"), shown)
        XCTAssertTrue(shown.contains("--- Slide 6 ---\nWorkshop plan, slide 6\n"), shown)
    }

    func testTextFilesOfEveryKindOpen() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        let files: [(String, DocFileType, String)] = [
            ("Workshop log.txt", .txt, "Workshop log for the spring season"),
            ("Windows note.txt", .txt, "Saved by Notepad as Unicode."),
            ("Price list.csv", .unknown, "Item,Quantity,Unit price,Total"),
            ("Semicolon list.csv", .unknown, "Town 3"),
            ("Reading notes.md", .unknown, "## Chapter one"),
            ("Garden page.html", .unknown, "<h1>The community garden</h1>"),
            ("Settings.json", .unknown, "\"workshop\": \"Spring\""),
            ("Open letter.rtf", .unknown, "An open letter to the workshop"),
        ]
        for (name, type, phrase) in files {
            let item = try imported(name, into: store)
            XCTAssertEqual(item.fileType, type, name)
            XCTAssertGreaterThan(item.size, 0, name)
            let shown = DocumentTextLoader.viewerText(url: store.url(for: item), type: item.fileType)
            XCTAssertTrue(shown.lowercased().contains(phrase.lowercased()), "\(name): \(shown.prefix(200))")
            XCTAssertEqual(DocumentTextLoader.editorText(url: store.url(for: item), type: item.fileType), shown, name)
        }
        let log = DocumentTextLoader.viewerText(url: try RealDocs.url("Workshop log.txt"), type: .txt)
        XCTAssertEqual(log.components(separatedBy: "\n").count, 122)
        // A Windows "Unicode" (UTF-16) file is read in its own encoding.
        let note = DocumentTextLoader.viewerText(url: try RealDocs.url("Windows note.txt"), type: .txt)
        XCTAssertTrue(note.contains("Café prices – 5 € per cup"), note)
        XCTAssertTrue(note.contains("परीक्षण"), note)
    }

    /// The Android app accepts DOC, XLS and PPT files but its readers only know the new formats:
    /// the viewer shows "No content to display". The same here.
    func testOldOfficeFilesAreListedButHaveNoText() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        for (name, type) in Self.oldOffice {
            let item = try imported(name, into: store)
            XCTAssertEqual(item.fileType, type, name)
            let shown = DocumentTextLoader.viewerText(url: store.url(for: item), type: item.fileType)
            XCTAssertTrue(shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(name): \(shown.prefix(80))")
        }
        XCTAssertEqual(DocxParser.parse(url: try RealDocs.url("Old letter.doc")).paragraphs.count, 0)
        XCTAssertEqual(XlsxParser.parse(url: try RealDocs.url("Old budget.xls")).sheets.count, 0)
        XCTAssertEqual(PptxParser.parse(url: try RealDocs.url("Old plan.ppt")).totalSlides, 0)
    }

    /// Pictures are accepted (JPEG and PNG in the picker) and kept as UNKNOWN; the viewer shows the picture.
    func testPicturesAreListedAsUnknown() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        for name in Self.pictures {
            let item = try imported(name, into: store)
            XCTAssertEqual(item.fileType, .unknown, name)
            XCTAssertGreaterThan(item.size, 1000, name)
            XCTAssertEqual(item.kindName, "IMG", name)
            let full = try XCTUnwrap(UIImage(contentsOfFile: store.url(for: item).path), name)
            let shown = try XCTUnwrap(PictureLoader.load(store.url(for: item)), name)
            XCTAssertEqual(shown.size.width / shown.size.height, full.size.width / full.size.height, accuracy: 0.02, "shape of \(name)")
            XCTAssertLessThanOrEqual(max(shown.size.width, shown.size.height), CGFloat(PictureLoader.maxPixels), name)
        }
        XCTAssertNil(PictureLoader.load(try RealDocs.url("Dogs article.docx")), "no picture")
        XCTAssertEqual(store.documents.count, Self.pictures.count)
    }

    // MARK: Editing

    /// Edit a real Word file in the rich text model, save it, open it again: the text and the formatting are there.
    func testRealWordFileEditedInTheRichTextModelAndSaved() throws {
        let folder = try TestFolder.make()
        for doc in try RealDocs.manifest().docx {
            let original = DocxParser.parse(url: try RealDocs.url(doc.file))
            let state = RichTextState()
            state.setInitialParagraphs(original.paragraphs)
            let text = state.textFieldValue.text
            let length = text.utf16.count
            let lines = text.components(separatedBy: "\n")

            // Type a bold line at the end.
            state.select(length, length)
            if !state.activeBold { state.toggleBold() }
            let added = "\nEdited on the phone"
            let newLength = length + added.utf16.count
            state.onTextChange(RichTextValue(text + added, selectionStart: newLength, selectionEnd: newLength))

            // Make the first line with text italic and underlined... the Android class keeps one change per range,
            // so the last toggle wins: underline.
            let index = try XCTUnwrap(lines.firstIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty }, doc.file)
            var start = 0
            for line in lines[0..<index] { start += line.utf16.count + 1 }
            let end = start + lines[index].utf16.count
            state.select(start, end)
            state.toggleItalic()
            state.toggleUnderline()

            // Undo the underline, the italic comes back; redo.
            state.undo()
            XCTAssertEqual(state.toDocxParagraphs()[index].isItalic, true, doc.file)
            state.redo()

            let saved = folder.appendingPathComponent("edited " + doc.file)
            XCTAssertTrue(DocxWriter.write(url: saved, paragraphs: state.toDocxParagraphs()), doc.file)
            let reopened = DocxParser.parse(url: saved)
            XCTAssertEqual(reopened.paragraphs.count, lines.count + 1, doc.file)
            XCTAssertEqual(reopened.paragraphs.last?.text, "Edited on the phone", doc.file)
            XCTAssertEqual(reopened.paragraphs.last?.isBold, true, doc.file)
            XCTAssertEqual(reopened.paragraphs[index].text, lines[index], doc.file)
            XCTAssertEqual(reopened.paragraphs[index].isUnderline, true, doc.file)
            XCTAssertEqual(reopened.paragraphs[index].isItalic, false, doc.file)
            // Every paragraph of the original is still there, in order.
            XCTAssertEqual(Array(reopened.paragraphs.map { $0.text }.dropLast()), lines.map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? "" : $0 }, doc.file)
            let bodyPhrases = RealDocs.missing(doc.phrases, in: RealDocs.withoutNoteMarks(text))
            XCTAssertEqual(RealDocs.missing(doc.phrases, in: RealDocs.allText(reopened)), bodyPhrases,
                           "\(doc.file): only text that was outside the body paragraphs (tables) may be missing")
            keep(try Data(contentsOf: saved), "edited " + doc.file)
        }
    }

    /// The editor screen: load a real Word file, change the text, save with the format bar set, open again.
    func testRealWordFileEditedInTheEditorAndSaved() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        let item = try imported("Dogs article.docx", into: store)
        let url = store.url(for: item)
        let original = DocxParser.parse(url: url)
        let phrases = try XCTUnwrap(try RealDocs.manifest().docx.first { $0.file == "Dogs article.docx" }).phrases
        let loaded = DocumentTextLoader.editorText(url: url, type: .docx)
        XCTAssertEqual(loaded, original.paragraphs.map { $0.text }.joined(separator: "\n"), "the editor loads the body paragraphs")
        XCTAssertEqual(RealDocs.missing(phrases, in: loaded), [], "the editor text lacks sentences of the file")
        let parts = try ZipReader.entries(try Data(contentsOf: url))
        let edited = loaded + "\nA new closing line."
        XCTAssertTrue(EditorSaver.save(text: edited, to: url, type: .docx, bold: true, italic: false, underline: true,
                                       fontSize: 16, alignment: .center))
        let reopened = DocxParser.parse(url: url)
        XCTAssertEqual(reopened.paragraphs.count, original.paragraphs.count + 1, "the paragraphs of the file, plus the new one")
        XCTAssertEqual(reopened.paragraphs.last?.text, "A new closing line.")
        XCTAssertEqual(reopened.tables, original.tables, "tables stay")
        let after = try ZipReader.entries(try Data(contentsOf: url))
        for (name, data) in parts where name != "word/document.xml" { XCTAssertEqual(after[name], data, "changed or lost: \(name)") }
        // Every line with text carries the format bar's choices.
        for paragraph in reopened.paragraphs where !paragraph.text.isEmpty {
            XCTAssertTrue(paragraph.isBold && paragraph.isUnderline && !paragraph.isItalic, "format of: \(paragraph.text.prefix(40))")
            XCTAssertEqual(paragraph.fontSize, 16, "size of: \(paragraph.text.prefix(40))")
            XCTAssertEqual(paragraph.alignment, "CENTER", "alignment of: \(paragraph.text.prefix(40))")
        }
        XCTAssertEqual(RealDocs.missing(phrases, in: DocumentTextLoader.wordText(reopened)), [], "sentences lost by the save")
        XCTAssertEqual(DocumentTextLoader.editorText(url: url, type: .docx), edited)
        XCTAssertEqual(DocumentTextLoader.viewerText(url: url, type: .docx), edited)
        keep(try Data(contentsOf: url), "editor saved Dogs article.docx")
    }

    // MARK: Converting

    func testWordFilesConvertToPDFAndText() throws {
        let store = try TestFolder.store()
        for doc in try RealDocs.manifest().docx {
            let item = try imported(doc.file, into: store)
            let url = store.url(for: item)
            XCTAssertEqual(ConversionEngine.availableFormats(for: item.fileType), ["PDF", "TXT"])

            let data = try ConversionEngine.convert(url: url, type: item.fileType, targetFormat: "PDF")
            let pdf = try XCTUnwrap(PDFDocument(data: data), doc.file)
            XCTAssertGreaterThan(pdf.pageCount, 0, doc.file)
            if !doc.file.hasPrefix("Hindi") {
                XCTAssertEqual(RealDocs.missingIgnoringNoteMarks(doc.phrases, in: pdf.string ?? ""), [], "\(doc.file): PDF text")
            }
            keep(data, "converted " + (doc.file as NSString).deletingPathExtension + ".pdf")

            let text = String(decoding: try ConversionEngine.convert(url: url, type: item.fileType, targetFormat: "TXT"), as: UTF8.self)
            let content = DocxParser.parse(url: url)
            XCTAssertEqual(text, DocumentTextLoader.wordText(content), doc.file)
            let bodyOnly = RealDocs.missing(doc.phrases, in: RealDocs.withoutNoteMarks(text))
            XCTAssertTrue(bodyOnly.count <= (doc.tables > 0 ? doc.phrases.count : 0),
                          "\(doc.file): TXT lacks \(bodyOnly) although the file has no table")
            print("REAL: \(doc.file) | \(pdf.pageCount) PDF pages, \(text.count) characters of text")
        }
    }

    func testExcelAndPowerPointConvert() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        let sheet = try imported("Workshop budget.xlsx", into: store)
        let sheetPDFData = try ConversionEngine.convert(url: store.url(for: sheet), type: .xlsx, targetFormat: "PDF")
        let sheetPDF = try XCTUnwrap(PDFDocument(data: sheetPDFData))
        XCTAssertGreaterThan(sheetPDF.pageCount, 0)
        XCTAssertEqual(RealDocs.missing(["oakshelf", "stepladder", "grandtotal", "workshopsummary"], in: sheetPDF.string ?? ""), [])
        keep(sheetPDFData, "converted Workshop budget.pdf")
        let csv = String(decoding: try ConversionEngine.convert(url: store.url(for: sheet), type: .xlsx, targetFormat: "CSV"), as: UTF8.self)
        let csvLines = csv.components(separatedBy: "\n")
        XCTAssertEqual(csvLines.first, "Item,Quantity,Unit price,Total")
        XCTAssertEqual(csvLines[1], "Oak shelf,2,12.5,25.0")
        XCTAssertEqual(csvLines.count, 14, "13 rows and the end of the last line")
        XCTAssertFalse(csv.contains("Workshop summary"), "only the first sheet")

        let slides = try imported("Workshop plan.pptx", into: store)
        XCTAssertEqual(ConversionEngine.availableFormats(for: slides.fileType), ["PDF"])
        let slidesData = try ConversionEngine.convert(url: store.url(for: slides), type: .pptx, targetFormat: "PDF")
        let slidesPDF = try XCTUnwrap(PDFDocument(data: slidesData))
        XCTAssertEqual(RealDocs.missing(["workshopplanslide1", "finishthebreadboard", "slide6"], in: slidesPDF.string ?? ""), [])
        keep(slidesData, "converted Workshop plan.pdf")
    }

    func testTextAndOtherFilesConvert() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        let log = try imported("Workshop log.txt", into: store)
        XCTAssertEqual(ConversionEngine.availableFormats(for: log.fileType), ["PDF", "DOCX"])
        let logPDF = try XCTUnwrap(PDFDocument(data: try ConversionEngine.convert(url: store.url(for: log), type: .txt, targetFormat: "PDF")))
        XCTAssertGreaterThan(logPDF.pageCount, 1)
        XCTAssertEqual(RealDocs.missing(["workshoplogforthespringseason", "line1theworkshopfinishedoakshelfnumber1"], in: logPDF.string ?? ""), [])
        let logDocxData = try ConversionEngine.convert(url: store.url(for: log), type: .txt, targetFormat: "DOCX")
        let logDocx = DocxParser.parse(data: logDocxData)
        XCTAssertEqual(logDocx.paragraphs.count, 122)
        XCTAssertEqual(logDocx.paragraphs.first?.text, "Workshop log for the spring season")
        keep(logDocxData, "converted Workshop log.docx")

        let note = try imported("Windows note.txt", into: store)
        let noteDocx = DocxParser.parse(data: try ConversionEngine.convert(url: store.url(for: note), type: .txt, targetFormat: "DOCX"))
        XCTAssertTrue(DocumentTextLoader.wordText(noteDocx).contains("Café prices – 5 € per cup"))

        // Other text kinds are listed as UNKNOWN and can only become a PDF.
        let others: [(String, String)] = [
            ("Price list.csv", "oakshelf"), ("Semicolon list.csv", "town3"), ("Reading notes.md", "chapterone"),
            ("Settings.json", "spring"), ("Open letter.rtf", "anopenlettertotheworkshop"), ("Garden page.html", "communitygarden"),
        ]
        for (name, phrase) in others {
            let item = try imported(name, into: store)
            XCTAssertEqual(ConversionEngine.availableFormats(for: item.fileType), ["PDF"], name)
            let data = try ConversionEngine.convert(url: store.url(for: item), type: item.fileType, targetFormat: "PDF")
            let pdf = try XCTUnwrap(PDFDocument(data: data), name)
            XCTAssertGreaterThan(pdf.pageCount, 0, name)
            XCTAssertEqual(RealDocs.missing([phrase], in: pdf.string ?? ""), [], "\(name): PDF text")
            keep(data, "converted " + name + ".pdf")
        }
    }

    func testPicturesConvertToAOnePagePDF() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        for name in Self.pictures {
            let item = try imported(name, into: store)
            let data = try ConversionEngine.convert(url: store.url(for: item), type: item.fileType, targetFormat: "PDF")
            let pdf = try XCTUnwrap(PDFDocument(data: data), name)
            XCTAssertEqual(pdf.pageCount, 1, name)
            let box = try XCTUnwrap(pdf.page(at: 0)).bounds(for: .mediaBox).size
            XCTAssertEqual(box.width, 595, accuracy: 1, name)
            XCTAssertEqual(box.height, 842, accuracy: 1, name)
        }
    }

    func testPDFsConvertToTextAndWord() throws {
        let store = try TestFolder.store()
        for file in try RealDocs.manifest().pdf {
            let item = try imported(file.file, into: store)
            let url = store.url(for: item)
            XCTAssertEqual(ConversionEngine.availableFormats(for: item.fileType), ["DOCX", "TXT"])
            if file.locked {
                // A locked PDF is reported as locked, by both conversions.
                XCTAssertThrowsError(try ConversionEngine.convert(url: url, type: .pdf, targetFormat: "TXT"), file.file) { error in
                    XCTAssertEqual(error as? ConversionError, .locked, file.file)
                }
                XCTAssertThrowsError(try ConversionEngine.convert(url: url, type: .pdf, targetFormat: "DOCX"), file.file) { error in
                    XCTAssertEqual(error as? ConversionError, .locked, file.file)
                }
                continue
            }
            if file.words.isEmpty {
                // Photos of receipts: there are no letters to take out. Either the PDF has no text at all,
                // which is reported, or the little text it has comes out.
                do {
                    let text = String(decoding: try ConversionEngine.convert(url: url, type: .pdf, targetFormat: "TXT"), as: UTF8.self)
                    XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, file.file)
                } catch {
                    XCTAssertEqual(error as? ConversionError, .empty, file.file)
                }
                continue
            }
            let text = String(decoding: try ConversionEngine.convert(url: url, type: .pdf, targetFormat: "TXT"), as: UTF8.self)
            let plainText = RealDocs.plain(text)
            for page in file.words {
                XCTAssertEqual(page.words.filter { !plainText.contains($0) }, [], "\(file.file): TXT, words of page \(page.page + 1)")
            }
            let docxData = try ConversionEngine.convert(url: url, type: .pdf, targetFormat: "DOCX")
            let docx = DocxParser.parse(data: docxData)
            XCTAssertGreaterThanOrEqual(docx.paragraphs.count, file.pages, file.file)
            let docxText = RealDocs.plain(DocumentTextLoader.wordText(docx))
            for page in file.words {
                XCTAssertEqual(page.words.filter { !docxText.contains($0) }, [], "\(file.file): DOCX, words of page \(page.page + 1)")
            }
            keep(docxData, "converted " + (file.file as NSString).deletingPathExtension + ".docx")
            print("REAL: \(file.file) | \(text.count) characters, \(docx.paragraphs.count) Word paragraphs")
        }
    }

    func testOldOfficeFilesCannotBeConverted() throws {
        _ = try RealDocs.manifest()
        let store = try TestFolder.store()
        for (name, type) in Self.oldOffice {
            let item = try imported(name, into: store)
            XCTAssertThrowsError(try ConversionEngine.convert(url: store.url(for: item), type: type, targetFormat: "PDF"), name) { error in
                XCTAssertEqual(error as? ConversionError, .unreadable, name)
            }
        }
    }
}
