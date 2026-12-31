import XCTest
import PDFKit
import UIKit
@testable import AllDocReader

/// Ordinary documents that people really made (Word articles, a 99-page public notice, a brochure, a locked PDF,
/// a workbook, a deck, old Office files, text files, pictures) put through every operation of the app.
/// The files are not in the repository: CI adds them to the test bundle together with realdocs.json, which says
/// what each file contains according to other software. Without them the tests are skipped.
enum RealDocs {
    struct Word: Decodable {
        let file: String
        let characters: Int
        let phrases: [String]
        let images, tables, links: Int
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

    /// A copy of the file in the app's `Opened` folder, as if the user had picked it.
    static func imported(_ file: String) throws -> URL {
        try FileStore.importFile(from: try url(file))
    }

    /// Letters, digits and marks of a text: what `characters` in realdocs.json counts.
    static func characters(_ text: String) -> Int {
        text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
    }

    static func missing(_ phrases: [String], in text: String) -> [String] {
        let all = TestSupport.plain(text)
        return phrases.filter { !all.contains($0) }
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

final class RealDocumentTests: RootedTestCase {
    private let stroke: [[CGPoint]] = [[CGPoint(x: 10, y: 40), CGPoint(x: 80, y: 10), CGPoint(x: 150, y: 50), CGPoint(x: 190, y: 20)]]

    // MARK: Word

    func testWordFilesOpenEditSignAndSave() throws {
        for doc in try RealDocs.manifest().docx {
            let url = try RealDocs.imported(doc.file)
            XCTAssertEqual(DocFormat.fromName(doc.file), .docx, "\(doc.file) is a Word file for the app")
            let data = try Data(contentsOf: url)

            // Viewer: the text other software reads is there.
            guard case .content(let content) = try DocumentLoader.load(url).document else { XCTFail("\(doc.file): not Word content"); continue }
            XCTAssertEqual(RealDocs.missing(doc.phrases, in: DocxReader.plainText(content)), [], "\(doc.file): viewer text")
            XCTAssertEqual(RealDocs.characters(DocxReader.plainText(content)), doc.characters,
                           "\(doc.file): the viewer shows every letter and digit of the text, and nothing twice")
            let pictures = DocxBuilder.pictureCount(data)
            if doc.images > 0 { XCTAssertGreaterThan(pictures, 0, "\(doc.file): the list says \(doc.images) pictures, the package has none") }
            let tableCount = content.blocks.filter { if case .table = $0 { return true } else { return false } }.count
            XCTAssertGreaterThanOrEqual(tableCount, doc.tables, "\(doc.file): tables in the viewer")
            if doc.tables > 0 {
                XCTAssertTrue(content.blocks.contains { if case .table = $0 { return true } else { return false } }, "\(doc.file): table")
            }

            // Editor: change a paragraph, add one, save, and read the saved file again.
            let editor = DocxEditor()
            let paras = try editor.load(url: url)
            XCTAssertFalse(paras.isEmpty, doc.file)
            var first = try XCTUnwrap(paras.first { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }, doc.file)
            first.text += " EDITED BY TEST"
            first.bold = true
            editor.update(first)
            var added = editor.insertAfter(first.id)
            added.text = "Inserted by the test"
            editor.update(added)
            let saved = try editor.save(mode: .copy).bytes
            let again = DocxReader.plainText(try DocxReader.read(saved))
            XCTAssertEqual(RealDocs.missing(doc.phrases + ["editedbytest", "insertedbythetest"], in: again), [], "\(doc.file): saved text")
            XCTAssertEqual(try DocxEditor().load(data: saved).count, paras.count + 1, "\(doc.file): one paragraph more")
            XCTAssertEqual(RealDocs.characters(again), doc.characters + RealDocs.characters("EDITED BY TEST" + "Inserted by the test"),
                           "\(doc.file): the saved file has the old text and the two additions, nothing lost")
            XCTAssertEqual(DocxBuilder.pictureCount(saved), pictures, "\(doc.file): the pictures stay in the saved file")
            XCTAssertEqual(try Data(contentsOf: url), data, "\(doc.file): a copy leaves the file alone")
            keep(saved, "edited " + doc.file)

            // Signature: one picture more, the text is kept.
            let png = SignatureRaster.toPNG(strokes: stroke, width: 200, height: 60)
            let signed = try DocxSignatureStamper.stamp(docx: data, png: png)
            XCTAssertEqual(DocxBuilder.pictureCount(signed), pictures + 1, "\(doc.file): signature picture")
            XCTAssertEqual(RealDocs.missing(doc.phrases + ["signed"], in: DocxReader.plainText(try DocxReader.read(signed))), [], "\(doc.file): signed text")
            print("REAL: \(doc.file) | \(content.blocks.count) blocks, \(paras.count) paragraphs")
        }
    }

    @MainActor
    func testWordFilesConvertToPDF() async throws {
        for doc in try RealDocs.manifest().docx {
            let url = try RealDocs.imported(doc.file)
            let result = await ConversionEngine.convert(url: url, displayName: doc.file, target: .pdf)
            guard case .success(let file) = result else { XCTFail("\(doc.file) → PDF failed: \(result)"); continue }
            let data = try Data(contentsOf: file)
            let pdf = try XCTUnwrap(PDFDocument(data: data), doc.file)
            XCTAssertGreaterThan(pdf.pageCount, 0, doc.file)
            // PDFKit does not give back Devanagari text in reading order, so the Hindi file is only checked for pages.
            if !doc.file.hasPrefix("Hindi") {
                XCTAssertEqual(RealDocs.missing(doc.phrases, in: pdf.string ?? ""), [], "\(doc.file): PDF text")
            }
            keep(data, "converted " + PDFTools.baseName(doc.file) + ".pdf")
            print("REAL: \(doc.file) | \(pdf.pageCount) PDF pages, \(data.count / 1024) KB")
        }
    }

    // MARK: PDF

    func testPDFsOpenSearchSplitMergeCompressAndSign() throws {
        for file in try RealDocs.manifest().pdf where !file.locked {
            let url = try RealDocs.imported(file.file)
            let loaded = try DocumentLoader.load(url)
            guard case .pdf(let document) = loaded.document else { XCTFail(file.file); continue }
            XCTAssertEqual(document.pageCount, file.pages, file.file)

            // Search finds a word of each listed page on that page.
            let searcher = PDFTextSearcher()
            XCTAssertEqual(try searcher.open(url), file.pages, file.file)
            // Search: every word the list names for a page, and that PDFKit itself reads on that page in one
            // piece, must be found there by the app's search, with a count and a snippet.
            for page in file.words {
                let raw: String = (document.page(at: page.page)?.string ?? "").lowercased()
                let readable = page.words.filter { raw.contains($0.lowercased()) }
                XCTAssertFalse(readable.isEmpty, "\(file.file) page \(page.page + 1): none of the listed words is in the page text")
                for word in readable {
                    let hit = searcher.search(word).first { $0.page == page.page }
                    XCTAssertNotNil(hit, "\(file.file): \"\(word)\" not found on page \(page.page + 1)")
                    XCTAssertGreaterThan(hit?.count ?? 0, 0, "\(file.file): \"\(word)\" has no match count")
                    XCTAssertTrue(TestSupport.plain(hit?.snippet ?? "").contains(TestSupport.plain(word)), "\(file.file): the snippet does not show \"\(word)\"")
                }
            }

            // Split: the first two pages.
            let wanted: [Int] = Array(0..<min(2, file.pages))
            let extracted = try PDFTools.split(url, pageIndices: wanted, outName: "extracted.pdf")
            XCTAssertEqual(try PDFTools.pageCount(extracted), wanted.count, "\(file.file): split")

            // Merge: the file with itself (the long notice is left out to keep the run short).
            if file.pages <= 20 {
                let merged = try PDFTools.merge([url, url], outName: "merged.pdf")
                XCTAssertEqual(try PDFTools.pageCount(merged), file.pages * 2, "\(file.file): merge")
            }

            // Compress: a valid PDF with every page, never larger than before.
            let compressed = try PDFTools.compress(url, outName: "compressed.pdf")
            XCTAssertEqual(try PDFTools.pageCount(compressed.file), file.pages, "\(file.file): compress")
            XCTAssertLessThanOrEqual(compressed.afterBytes, compressed.beforeBytes, file.file)
            print("REAL: \(file.file) | \(PDFTools.compressNote(before: compressed.beforeBytes, after: compressed.afterBytes))")

            // Sign: an ink annotation on the first page, all pages kept.
            let signed = try SignatureStamper.stampFile(pdfURL: url, pageIndex: 0, strokes: stroke, canvas: CGSize(width: 200, height: 60),
                                                        xFrac: 0.3, yFrac: 0.2, widthFrac: 0.38)
            let reopened = try PDFOpen.document(signed)
            XCTAssertEqual(reopened.pageCount, file.pages, "\(file.file): signed")
            XCTAssertTrue(reopened.page(at: 0)?.annotations.contains { $0.type == "Ink" } ?? false, "\(file.file): signature")
            if file.pages <= 20 { keep(try Data(contentsOf: signed), "signed " + file.file) }
        }
    }

    @MainActor
    func testPDFsConvertToWord() async throws {
        for file in try RealDocs.manifest().pdf where !file.locked {
            let url = try RealDocs.imported(file.file)
            let result = await ConversionEngine.convert(url: url, displayName: file.file, target: .docx)
            guard case .success(let docx) = result else { XCTFail("\(file.file) → Word failed: \(result)"); continue }
            XCTAssertEqual(docx.lastPathComponent, PDFTools.baseName(file.file) + ".docx")
            let data = try Data(contentsOf: docx)
            let content = try DocxReader.read(data)
            let text = DocxReader.plainText(content)
            if !file.words.isEmpty {
                // Every listed word that PDFKit reads on its page must be in the Word file.
                let source = try PDFOpen.document(url)
                var expected: [String] = []
                for page in file.words {
                    let pageText = TestSupport.plain(source.page(at: page.page)?.string ?? "")
                    expected.append(contentsOf: page.words.filter { pageText.contains(TestSupport.plain($0)) }.map { TestSupport.plain($0) })
                }
                XCTAssertFalse(expected.isEmpty, "\(file.file): none of the listed words is in the PDF text")
                XCTAssertEqual(RealDocs.missing(expected, in: text), [], "\(file.file): words missing in the Word file")
            } else {
                // Pages that are pictures: recognised text or the page pictures, never an empty file.
                XCTAssertTrue(!content.blocks.isEmpty || DocxBuilder.pictureCount(data) > 0, "\(file.file): empty Word file")
            }
            XCTAssertFalse(try DocxEditor().load(data: data).isEmpty, "\(file.file): opens in the editor")
            if file.pages <= 20 { keep(data, PDFTools.baseName(file.file) + ".docx") }
            print("REAL: \(file.file) | \(content.blocks.count) blocks in Word")
        }
    }

    @MainActor
    func testLockedPDFIsReportedAsLocked() async throws {
        let locked = try XCTUnwrap(try RealDocs.manifest().pdf.first { $0.locked }, "no locked PDF in the list")
        let url = try RealDocs.imported(locked.file)
        XCTAssertThrowsError(try DocumentLoader.load(url)) { error in
            XCTAssertEqual(error as? PDFOpenError, .locked, "the loader reports the locked state")
        }
        let vm = DocumentViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()), bookmarks: BookmarkStore(defaults: TestSupport.defaults()))
        await vm.open(url)
        XCTAssertEqual(vm.state, .error("This PDF is locked with a password."))
        XCTAssertThrowsError(try PDFTools.pageCount(url), "page count of a locked PDF")
        XCTAssertThrowsError(try PDFTools.merge([url, url], outName: "merged.pdf"))
        XCTAssertThrowsError(try PDFTools.split(url, pageIndices: [0], outName: "extracted.pdf"))
        XCTAssertThrowsError(try PDFTools.compress(url, outName: "compressed.pdf"))
        XCTAssertThrowsError(try SignatureStamper.stampFile(pdfURL: url, pageIndex: 0, strokes: stroke, canvas: CGSize(width: 200, height: 60)), "signing a locked PDF")
        let result = await ConversionEngine.convert(url: url, displayName: locked.file, target: .docx)
        guard case .failure(let message) = result else { return XCTFail("a locked PDF must not convert") }
        XCTAssertEqual(message, "This PDF is locked with a password.")
    }

    // MARK: Excel

    @MainActor
    func testSpreadsheetOpensEditsAndConverts() async throws {
        _ = try RealDocs.manifest()
        let url = try RealDocs.imported("Workshop budget.xlsx")
        let data = try Data(contentsOf: url)
        let workbook = try XlsxReader.read(data)
        XCTAssertEqual(workbook.sheets.map { $0.name }, ["Budget", "Summary"])
        let budget = workbook.sheets[0]
        XCTAssertEqual(budget.rows.count, 13, "rows of the Budget sheet")
        XCTAssertEqual(budget.rows[0].map { $0.value }, ["Item", "Quantity", "Unit price", "Total"])
        XCTAssertEqual(budget.rows[1].map { $0.value }, ["Oak shelf", "2", "$12.50", "$25.00"])
        XCTAssertEqual(budget.rows[1][3].formula, "=B2*C2")
        XCTAssertEqual(budget.rows[2][3].formula, "=B3*C3", "a formula Excel stored once for the column")
        XCTAssertEqual(budget.rows[11].map { $0.value }, ["Grand total", "", "", "$1,937.50"])
        XCTAssertEqual(budget.rows[11][3].formula, "=SUM(D2:D11)")
        XCTAssertEqual(budget.rows[12][2].value, "$26.00")
        let summary = workbook.sheets[1]
        XCTAssertEqual(summary.rows[0][0].value, "Workshop summary")
        XCTAssertEqual(summary.rows[1][1].value, "1937.5")
        XCTAssertEqual(summary.rows[1][1].formula, "=Budget!D12")
        XCTAssertEqual(summary.rows[2][1].value, "10")
        XCTAssertEqual(summary.rows[3][1].value, "3/14/26", "a date cell")
        XCTAssertEqual(summary.rows[4][1].value, "12.5%", "a percent cell")

        // Editor: a number, a text, and a formula cell that must stay.
        let edits: [XlsxEditor.CellKey: String] = [
            XlsxEditor.CellKey(sheet: 0, row: 1, col: 1): "10",
            XlsxEditor.CellKey(sheet: 0, row: 1, col: 0): "Oak shelf (large)",
            XlsxEditor.CellKey(sheet: 0, row: 1, col: 3): "0",
        ]
        let saved = try XlsxEditor.apply(edits: edits, to: data)
        let again = try XlsxReader.read(saved).sheets[0]
        XCTAssertEqual(again.rows[1][1].value, "10")
        XCTAssertEqual(again.rows[1][0].value, "Oak shelf (large)")
        XCTAssertEqual(again.rows[1][3].formula, "=B2*C2", "the formula cell is not overwritten")
        XCTAssertEqual(again.rows[2].map { $0.value }, budget.rows[2].map { $0.value }, "other rows are kept")
        XCTAssertEqual(try XlsxReader.read(saved).sheets[1].rows[3][1].value, "3/14/26", "styles are kept")
        keep(saved, "edited Workshop budget.xlsx")

        // Excel → PDF, from the edited workbook.
        let edited = try TestSupport.write(saved, "Edited budget.xlsx", in: AppPaths.openedDir)
        let result = await ConversionEngine.convert(url: edited, displayName: "Edited budget.xlsx", target: .pdf)
        guard case .success(let file) = result else { return XCTFail("Excel → PDF failed: \(result)") }
        let pdf = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertGreaterThan(pdf.pageCount, 0, "pages of the converted workbook")
        XCTAssertEqual(RealDocs.missing(["pinebench", "grandtotal"], in: pdf.string ?? ""), [], "text of the PDF")
        keep(try Data(contentsOf: file), "converted Workshop budget.pdf")
    }

    // MARK: PowerPoint

    @MainActor
    func testPresentationOpensEditsAndConverts() async throws {
        _ = try RealDocs.manifest()
        let url = try RealDocs.imported("Workshop plan.pptx")
        let data = try Data(contentsOf: url)
        let slides = try PptxReader.read(data).slides
        XCTAssertEqual(slides.count, 6, "slides of the deck")
        XCTAssertEqual(slides[0].title, "Workshop plan, slide 1")
        XCTAssertEqual(slides[0].body, ["Finish the pine bench\nCheck the timetable\nShare notes with the market"])
        XCTAssertEqual(slides[5].title, "Workshop plan, slide 6")

        let editor = PptxEditor()
        let items = try editor.load(url: url)
        XCTAssertEqual(items.count, 12, "a title and a text box on each slide")
        var title = try XCTUnwrap(items.first { $0.id == "1:0" })
        title.text = "Changed by the test"
        editor.update(title)
        let saved = try editor.save(asCopy: true).bytes
        let again = try PptxReader.read(saved).slides
        XCTAssertEqual(again[1].title, "Changed by the test")
        XCTAssertEqual(again[1].body, slides[1].body, "the other text box is kept")
        XCTAssertEqual(again[0], slides[0], "the other slides are kept")
        keep(saved, "edited Workshop plan.pptx")

        // PPT → PDF: one page per slide, also what the slide show uses.
        let result = await ConversionEngine.convert(url: url, displayName: "Workshop plan.pptx", target: .pdf)
        guard case .success(let file) = result else { return XCTFail("PPT → PDF failed: \(result)") }
        let pdf = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertEqual(pdf.pageCount, 6, "one page per slide")
        XCTAssertEqual(RealDocs.missing(["workshopplan", "finishthepinebench"], in: pdf.string ?? ""), [], "text of the PDF")
        keep(try Data(contentsOf: file), "converted Workshop plan.pdf")

        let show = PresentationViewModel()
        await show.present(url: url, name: "Workshop plan.pptx")
        XCTAssertEqual(show.state, .ready(6), "the slide show has one picture per slide")
        let first = try XCTUnwrap(show.page(0, width: 900))
        XCTAssertGreaterThan(first.size.width, first.size.height, "a slide is landscape")
    }

    // MARK: Old Office files

    @MainActor
    func testOldOfficeFilesOpenAsPagesAndConvert() async throws {
        _ = try RealDocs.manifest()
        let files: [(String, DocFormat, String)] = [
            ("Old letter.doc", .docx, "oldwordformat"), ("Old budget.xls", .xlsx, "oakshelf"), ("Old plan.ppt", .pptx, "workshopplan"),
        ]
        for (name, format, phrase) in files {
            let url = try RealDocs.imported(name)
            XCTAssertEqual(DocFormat.fromName(name), format, name)
            guard case .legacy = try DocumentLoader.load(url).document else { XCTFail("\(name): not recognised as an old Office file"); continue }

            let store = RecentFilesStore(defaults: TestSupport.defaults())
            let vm = DocumentViewModel(recents: store, bookmarks: BookmarkStore(defaults: TestSupport.defaults()))
            await vm.open(url)
            guard case .ready(let doc) = vm.state else { XCTFail("\(name) did not open: \(vm.state)"); continue }
            XCTAssertEqual(doc.displayName, name, "the viewer shows the file name")
            XCTAssertEqual(doc.format, .pdf, "\(name) is shown as pages")
            XCTAssertGreaterThan(doc.pageCount, 0, name)
            if format == .pptx { XCTAssertEqual(doc.pageCount, 6, "\(name): one page per slide") }
            XCTAssertEqual(RealDocs.missing([phrase], in: vm.pdfDocument?.string ?? ""), [], "\(name): text of the pages")
            XCTAssertEqual(store.all().first?.name, name, "\(name): recorded under its own name")

            let result = await ConversionEngine.convert(url: url, displayName: name, target: .pdf)
            guard case .success(let file) = result else { XCTFail("\(name) → PDF failed: \(result)"); continue }
            XCTAssertEqual(file.lastPathComponent, PDFTools.baseName(name) + ".pdf")
            let data = try Data(contentsOf: file)
            XCTAssertGreaterThan(PDFDocument(data: data)?.pageCount ?? 0, 0, name)
            keep(data, "converted " + name + ".pdf")
            print("REAL: \(name) | \(doc.pageCount) pages")
        }
    }

    // MARK: Text files

    @MainActor
    func testTextFilesOpen() async throws {
        _ = try RealDocs.manifest()
        let files: [(String, String)] = [
            ("Workshop log.txt", "morningmarket"), ("Windows note.txt", "savedbynotepad"), ("Price list.csv", "oakshelf"),
            ("Semicolon list.csv", "town3"), ("Reading notes.md", "chapterone"),
        ]
        let vm = DocumentViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()), bookmarks: BookmarkStore(defaults: TestSupport.defaults()))
        for (name, phrase) in files {
            let url = try RealDocs.imported(name)
            XCTAssertEqual(DocFormat.fromName(name), .txt, name)
            await vm.open(url)
            guard case .readyContent(let doc, let content) = vm.state else { XCTFail("\(name) did not open: \(vm.state)"); continue }
            XCTAssertEqual(doc.displayName, name, "the viewer shows the file name")
            XCTAssertFalse(content.blocks.isEmpty, name)
            XCTAssertEqual(RealDocs.missing([phrase], in: DocxReader.plainText(content)), [], "\(name): text")
        }
        let log = TextReader.decode(try Data(contentsOf: try RealDocs.url("Workshop log.txt")))
        XCTAssertEqual(log.components(separatedBy: "\n").count, 122)
        // A file saved by Notepad as "Unicode" (UTF-16) is read in its own encoding.
        let note = TextReader.decode(try Data(contentsOf: try RealDocs.url("Windows note.txt")))
        XCTAssertTrue(note.contains("Café prices – 5 € per cup"), note)
        XCTAssertTrue(note.contains("परीक्षण"), note)
    }

    // MARK: Kinds the app does not claim

    func testKindsTheAppDoesNotOpen() throws {
        _ = try RealDocs.manifest()
        for name in ["Open letter.rtf", "Garden page.html", "Settings.json", "Tall photo.jpg"] {
            let url = try RealDocs.imported(name)
            XCTAssertEqual(DocFormat.fromName(name), .unknown, name)
            XCTAssertThrowsError(try DocumentLoader.load(url), name) { error in
                XCTAssertEqual(error.localizedDescription, "No renderer for UNKNOWN yet", name)
            }
            XCTAssertFalse(FileStore.scan().contains { $0.name == name }, "\(name) is not listed among the documents")
        }
    }

    // MARK: Pictures

    func testEightPictureFormatsBecomePDF() throws {
        _ = try RealDocs.manifest()
        let names = ["Tall photo.jpg", "Wide photo.jpg", "Form page.jpg", "Drawing.png", "Small picture.webp", "Chart.gif", "Old scan.bmp", "Fax.tiff"]
        var urls: [URL] = []
        for name in names {
            let url = try RealDocs.url(name)
            let image = try XCTUnwrap(UIImage(contentsOfFile: url.path), "\(name) could not be read")
            XCTAssertGreaterThan(image.size.width, 0, name)
            XCTAssertGreaterThan(image.size.height, 0, name)
            // Each picture alone: one A4 page.
            let single = try ImageToPDF.data(images: [image])
            XCTAssertEqual(PDFDocument(data: single)?.pageCount, 1, "\(name): one page")
            // The picture keeps its shape on the page: the placement has the picture's own proportions.
            let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
            let placed = ImageToPDF.fitRect(imageSize: pixels, page: ImageToPDF.a4)
            XCTAssertEqual(placed.width / placed.height, pixels.width / pixels.height, accuracy: 0.01, "\(name): proportions")
            XCTAssertTrue(abs(placed.width - ImageToPDF.a4.width) < 0.5 || abs(placed.height - ImageToPDF.a4.height) < 0.5, "\(name): fills the page in one direction")
            let prepared = ImageToPDF.prepared(image)
            XCTAssertLessThanOrEqual(max(prepared.size.width * prepared.scale, prepared.size.height * prepared.scale), 2000, "\(name): scaled to 2000 pixels at most")
            XCTAssertEqual((prepared.size.width / prepared.size.height) / (pixels.width / pixels.height), 1, accuracy: 0.02, "\(name): proportions after scaling")
            urls.append(url)
        }
        let file = try ImageToPDF.create(imageURLs: urls, outName: "images_test.pdf")
        let document = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertEqual(document.pageCount, names.count, "one page per picture")
        for index in 0..<document.pageCount {
            let size = try XCTUnwrap(document.page(at: index)?.bounds(for: .mediaBox).size)
            XCTAssertEqual(size.width, 595.28, accuracy: 1, "page \(index + 1)")
            XCTAssertEqual(size.height, 841.89, accuracy: 1, "page \(index + 1)")
        }
        let data = try Data(contentsOf: file)
        XCTAssertLessThan(data.count, 8 * 1024 * 1024, "pictures are scaled down and stored as JPEG")
        keep(data, "eight pictures.pdf")
        // The result opens in the viewer and goes through the PDF tools.
        XCTAssertEqual(try PDFTools.pageCount(file), names.count, "pages of the picture PDF")
        XCTAssertEqual(try PDFTools.pageCount(try PDFTools.split(file, pageIndices: [7, 0], outName: "extracted.pdf")), 2)
    }
}
