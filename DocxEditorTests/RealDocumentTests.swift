import XCTest
import PDFKit
import UIKit
@testable import DocxEditor

/// Ordinary documents that people really made (Word articles, a 99-page public notice, a brochure, a locked PDF…)
/// put through every operation of the app. The files are not in the repository: `push-ci.sh` adds them to the CI
/// copy together with realdocs.json, which says what each file contains according to other software. Without them
/// the tests are skipped.
enum RealDocs {
    struct Word: Decodable {
        let file: String
        let characters: Int
        let phrases: [String]
        let images, tables, links, headerFooter, pageWidth, notes, comments: Int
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

    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RealDocs-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Letters, digits and vowel signs only, so spacing and punctuation don't matter.
    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    static func missing(_ phrases: [String], in text: String) -> [String] {
        let all = plain(text)
        return phrases.filter { !all.contains($0) }
    }

    /// Words other software reads on a page but PDFKit's text of our page doesn't have.
    static func missing(_ expected: PageWords, in document: PDFDocument) -> [String] {
        let text = plain(document.page(at: expected.page)?.string ?? "")
        return expected.words.filter { !text.contains($0) }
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

    @nonobjc func keep(_ image: UIImage, _ name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor
final class RealDocumentTests: XCTestCase {
    private func text(_ model: DocxModel) -> String {
        // "1. " typed by hand is shown as a list, but it is text of the document.
        model.allParagraphs.map { ($0.origin.value?.hasTypedMarker == true ? $0.marker.value ?? "" : "") + $0.text }.joined(separator: "\n")
    }

    private func images(_ model: DocxModel) -> Int {
        model.allParagraphs.reduce(0) { sum, p in sum + p.inlines.filter { if case .image = $0 { return true } else { return false } }.count }
    }

    private func links(_ model: DocxModel) -> Set<String> {
        Set(model.allParagraphs.flatMap { $0.runs.compactMap(\.link) })
    }

    private func notes(_ model: DocxModel) -> [String] {
        model.allParagraphs.flatMap(\.inlines).compactMap { inline -> String? in
            if case .note(let note) = inline { return note.key } else { return nil }
        }
    }

    private func comments(_ model: DocxModel) -> Set<String> {
        Set(model.allParagraphs.flatMap { $0.runs.flatMap(\.comments) })
    }

    /// Open, change something, save, open again: nothing may be lost.
    func testOpenEditSaveReopen() throws {
        let library = DocumentLibrary(directory: try RealDocs.folder())
        for doc in try RealDocs.manifest().docx {
            let url = try XCTUnwrap(library.importFile(try RealDocs.url(doc.file)), "\(doc.file) did not import")
            let opened = try library.load(url)
            let before = DocxAttributed.model(from: opened)
            XCTAssertEqual(RealDocs.plain(text(before)).unicodeScalars.count, doc.characters, "\(doc.file): letters after opening")
            XCTAssertEqual(RealDocs.missing(doc.phrases, in: text(before)), [], "\(doc.file): text after opening")
            XCTAssertEqual(images(before), doc.images, "\(doc.file): pictures")
            XCTAssertEqual(before.tables.count, doc.tables, "\(doc.file): tables")
            XCTAssertEqual(notes(before).count, doc.notes, "\(doc.file): footnotes and endnotes")
            XCTAssertEqual(comments(before).count, doc.comments, "\(doc.file): comments")
            XCTAssertEqual(links(before).isEmpty, doc.links == 0, "\(doc.file): links")

            let edited = NSMutableAttributedString(attributedString: opened)
            edited.append(NSAttributedString(string: "\nQA edit 2026", attributes: DocxStyle.bodyAttributes))
            XCTAssertTrue(library.save(edited, to: url), "\(doc.file): save")

            let data = try Data(contentsOf: url)
            let after = DocxAttributed.model(from: try library.load(url))
            XCTAssertEqual(RealDocs.plain(text(after)).unicodeScalars.count, doc.characters + 10, "\(doc.file): letters after saving")
            XCTAssertEqual(images(after), doc.images, "\(doc.file): pictures after saving")
            XCTAssertEqual(after.tables.count, doc.tables, "\(doc.file): tables after saving")
            XCTAssertEqual(notes(after), notes(before), "\(doc.file): notes after saving")
            XCTAssertEqual(comments(after), comments(before), "\(doc.file): comments after saving")
            XCTAssertEqual(links(after), links(before), "\(doc.file): links after saving")
            // The file's empty last paragraph has no character in the editor, so `before` can't show its heading or
            // alignment. After saving it has them again, as in the file: it is left out here and checked in
            // testUntouchedFormattingStaysInTheFile.
            var same = before.blocks.count
            if case .paragraph(let end)? = before.blocks.last, end.inlines.isEmpty { same -= 1 }
            XCTAssertEqual(Array(after.blocks.prefix(same)), Array(before.blocks.prefix(same)), "\(doc.file): formatting after saving")
            XCTAssertGreaterThanOrEqual(after.blocks.count, before.blocks.count, "\(doc.file): paragraphs after saving")

            let parts = try DocxReader.unzip(data)
            let xml = String(decoding: try XCTUnwrap(parts["word/document.xml"]), as: UTF8.self)
            XCTAssertTrue(xml.contains("w:w=\"\(doc.pageWidth)\""), "\(doc.file): page size after saving")
            let kept = parts.keys.filter { $0.hasPrefix("word/header") || $0.hasPrefix("word/footer") }
            XCTAssertEqual(kept.count, doc.headerFooter, "\(doc.file): header and footer after saving")

            // A second save must not pile up or drop anything either.
            XCTAssertTrue(library.save(try library.load(url), to: url))
            XCTAssertEqual(DocxAttributed.model(from: try library.load(url)), after, "\(doc.file): second save")
            keep(data, "saved " + doc.file)
            print("REAL: \(doc.file) | \(doc.characters) letters, \(doc.images) pictures, \(doc.tables) tables, \(links(after).count) links")
        }
    }

    /// Fonts, spacing, indents, styles, table borders: whatever the app doesn't show must still be in the file.
    func testUntouchedFormattingStaysInTheFile() throws {
        let library = DocumentLibrary(directory: try RealDocs.folder())
        func body(_ data: Data) throws -> [String] {
            let xml = try XCTUnwrap(try DocxReader.unzip(data)["word/document.xml"])
            return try XCTUnwrap(XMLTree.parse(xml)?.child("body")).children.map(\.xml)
        }
        for doc in try RealDocs.manifest().docx {
            let original = try Data(contentsOf: RealDocs.url(doc.file))
            var url = try XCTUnwrap(library.importFile(try RealDocs.url(doc.file)), doc.file)
            let text = NSMutableAttributedString(attributedString: try library.load(url))
            // Renaming an open document must not lose its formatting.
            if let item = library.docs.first(where: { $0.url.lastPathComponent == url.lastPathComponent }) {
                url = library.rename(item, to: "Renamed " + item.name) ?? url
            }
            text.append(NSAttributedString(string: "\nQA edit 2026", attributes: DocxStyle.bodyAttributes))
            XCTAssertTrue(library.save(text, to: url), doc.file)
            let saved = try Data(contentsOf: url)
            let was = try body(original), now = try body(saved)
            for (i, xml) in was.dropLast().enumerated() where i >= now.count || now[i] != xml {
                XCTFail("\(doc.file): part \(i) changed: \(xml.prefix(300)) => \(i < now.count ? String(now[i].prefix(300)) : "gone")")
                break
            }
            XCTAssertEqual(now.last, was.last, "\(doc.file): page settings")
            let before = try DocxReader.unzip(original), after = try DocxReader.unzip(saved)
            for name in ["word/styles.xml", "word/fontTable.xml", "word/numbering.xml", "word/settings.xml"] {
                XCTAssertEqual(after[name], before[name], "\(doc.file): \(name)")
            }
        }
    }

    /// Text pasted from another document must not bring that document's page setup and styles along.
    func testPastingFromAnotherDocument() throws {
        _ = try RealDocs.manifest()
        let library = DocumentLibrary(directory: try RealDocs.folder())
        let from = try library.load(try XCTUnwrap(library.importFile(try RealDocs.url("Worst colleges.docx"))))
        let url = try XCTUnwrap(library.importFile(try RealDocs.url("Notes and comments.docx")))
        let text = NSMutableAttributedString(attributedString: from)
        text.append(NSAttributedString(string: "\n", attributes: DocxStyle.bodyAttributes))
        text.append(try library.load(url))
        XCTAssertTrue(library.save(text, to: url))
        let saved = try DocxReader.unzip(Data(contentsOf: url))
        let own = try DocxReader.unzip(Data(contentsOf: RealDocs.url("Notes and comments.docx")))
        XCTAssertEqual(saved["word/styles.xml"], own["word/styles.xml"])
        XCTAssertEqual(saved["word/comments.xml"], own["word/comments.xml"])
        let model = DocxAttributed.model(from: try library.load(url))
        XCTAssertTrue(self.text(model).hasPrefix(String(from.string.prefix(20))))
        XCTAssertEqual(comments(model).count, 2)
    }

    /// The text of notes and comments is still in the file, and deleting a note leaves the others alone.
    func testNotesAndComments() throws {
        _ = try RealDocs.manifest()
        let library = DocumentLibrary(directory: try RealDocs.folder())
        let url = try XCTUnwrap(library.importFile(try RealDocs.url("Notes and comments.docx")))
        let text = NSMutableAttributedString(attributedString: try library.load(url))
        XCTAssertTrue(library.save(text, to: url))

        func part(_ name: String) throws -> String {
            let parts = try DocxReader.unzip(Data(contentsOf: url))
            return String(decoding: try XCTUnwrap(parts["word/\(name).xml"], "\(name) is gone"), as: UTF8.self)
        }
        XCTAssertTrue(try part("footnotes").contains("Measured on a clear summer day."))
        XCTAssertTrue(try part("footnotes").contains("Sandy soil improves faster."))
        XCTAssertTrue(try part("endnotes").contains("Pick every second day."))
        XCTAssertTrue(try part("comments").contains("Check this with the gardener."))
        let body = try part("document")
        for tag in ["commentRangeStart", "commentRangeEnd", "commentReference"] {
            XCTAssertEqual(body.components(separatedBy: "<w:\(tag) ").count - 1, 2, tag)
        }
        XCTAssertEqual(body.components(separatedBy: "<w:footnoteReference ").count - 1, 2)
        XCTAssertEqual(body.components(separatedBy: "<w:endnoteReference ").count - 1, 1)

        var first: NSRange?
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: []) { value, range, stop in
            if value is NoteAttachment {
                first = range
                stop.pointee = true
            }
        }
        text.deleteCharacters(in: try XCTUnwrap(first))
        XCTAssertTrue(library.save(text, to: url))
        let after = DocxAttributed.model(from: try library.load(url))
        XCTAssertEqual(notes(after).count, 2)
        XCTAssertEqual(comments(after).count, 2)
    }

    /// Word splits Hindi text anywhere, even inside a syllable. Editing must not scramble it.
    func testEditCellWithSplitSyllables() {
        var cell = DocxCell(paragraphs: [DocxParagraph(inlines: [
            .run(DocxRun(text: "नमस्", bold: true)), .run(DocxRun(text: "ते दुनि")), .run(DocxRun(text: "या", link: "https://example.com"))
        ])])
        XCTAssertEqual(cell.text, "नमस्ते दुनिया")
        for text in ["नमस्ते नई दुनिया", "नमस्ते दुनिया!", "नमस्कार दुनिया", "", "फिर से", "e\u{301}क", "👨‍👩‍👧 घर"] {
            cell.setText(text)
            XCTAssertEqual(cell.text, text)
        }
    }

    /// Changing words in a cell keeps the notes, comments, link, picture and formatting of the table.
    func testEditTableCells() throws {
        _ = try RealDocs.manifest()
        let library = DocumentLibrary(directory: try RealDocs.folder())
        let url = try XCTUnwrap(library.importFile(try RealDocs.url("Table with notes.docx")))
        let text = NSMutableAttributedString(attributedString: try library.load(url))
        let before = DocxAttributed.model(from: text)
        var table = try XCTUnwrap(before.tables.first)
        XCTAssertEqual(table.cells.count, 5)
        XCTAssertEqual(table.cells[1][1].displayText, "Six hours¹")
        XCTAssertEqual(table.cells[4][1].span, 2, "merged cell")

        table.setText("About six hours", row: 1, cell: 1)
        table.setText("Water very early in the morning", row: 1, cell: 2)
        table.setText("Tomato\nCherry tomato", row: 1, cell: 0)
        table.addRow()
        table.setText("Parsley", row: 5, cell: 0)
        var place: Int?
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
            if value is TableAttachment { place = range.location }
        }
        text.addAttribute(.attachment, value: TableAttachment(table: table), range: NSRange(location: try XCTUnwrap(place), length: 1))
        XCTAssertTrue(library.save(text, to: url))

        let after = DocxAttributed.model(from: try library.load(url))
        let saved = try XCTUnwrap(after.tables.first)
        XCTAssertEqual(saved.cells, table.cells)
        XCTAssertEqual(saved.columnWidths, before.tables.first?.columnWidths)
        XCTAssertEqual(saved.columnWidths.count, 3)
        XCTAssertEqual(saved.rows[1], ["Tomato\nCherry tomato", "About six hours", "Water very early in the morning"])
        XCTAssertEqual(saved.rows[5][0], "Parsley")
        XCTAssertEqual(notes(after), notes(before))
        XCTAssertEqual(comments(after), comments(before))
        XCTAssertEqual(links(after), links(before))
        XCTAssertEqual(images(after), images(before))
        keep(try Data(contentsOf: url), "saved edited table.docx")
    }

    /// "1. Marie Curie", a few paragraphs, "2. Leonardo da Vinci" …: numbers carry on.
    func testNumbersCarryOnAfterOtherText() throws {
        _ = try RealDocs.manifest()
        let library = DocumentLibrary(directory: try RealDocs.folder())
        let url = try XCTUnwrap(library.importFile(try RealDocs.url("Ten people.docx")))
        func numbers() throws -> [Int] {
            try library.load(url).string.components(separatedBy: "\n")
                .filter { DocxAttributed.listPrefix($0)?.kind == .numbered }
                .compactMap { Int(String($0.prefix { $0.isNumber })) }
        }
        XCTAssertEqual(try numbers(), Array(1...10))
        XCTAssertTrue(library.save(try library.load(url), to: url))
        XCTAssertEqual(try numbers(), Array(1...10), "after saving")
    }

    func testExports() throws {
        for doc in try RealDocs.manifest().docx {
            let attr = DocxAttributed.attributedString(from: try DocxReader.read(Data(contentsOf: RealDocs.url(doc.file))))
            let data = Exporter.pdf(attr)
            let pdf = try XCTUnwrap(PDFDocument(data: data), doc.file)
            XCTAssertGreaterThan(pdf.pageCount, 0, doc.file)
            // Table text is drawn as a picture, and text extraction can reorder Hindi vowel signs.
            if doc.tables == 0 && !doc.file.hasPrefix("Hindi") {
                XCTAssertEqual(RealDocs.missing(doc.phrases, in: pdf.string ?? ""), [], "\(doc.file): PDF text")
            }
            XCTAssertEqual(RealDocs.missing(doc.phrases, in: String(decoding: Exporter.plainText(attr), as: UTF8.self)), [], "\(doc.file): plain text")
            let rtf = try XCTUnwrap(Exporter.rtf(attr), "\(doc.file): rich text")
            let back = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
            // Rich text shows the number of a note in the middle of the sentence.
            if doc.notes == 0 { XCTAssertEqual(RealDocs.missing(doc.phrases, in: back.string), [], "\(doc.file): rich text") }
            keep(data, "export " + (doc.file as NSString).deletingPathExtension + ".pdf")
        }
    }
}
