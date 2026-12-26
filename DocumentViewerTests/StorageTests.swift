import XCTest
import PDFKit
import UIKit
@testable import DocumentViewer

/// "Saved on the phone properly": after every save, import, conversion, rename and delete the file is where the
/// list says it is, inside the app's documents folder, and a fresh store reads the same list from disk.
@MainActor
final class StorageTests: XCTestCase {
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    private var database = URL(fileURLWithPath: NSTemporaryDirectory())

    /// A new folder for the test that calls it.
    private func begin() throws {
        folder = try TestFolder.make()
        database = folder.appendingPathComponent("document_viewer.json")
    }

    private func freshStore() -> DocumentStore {
        DocumentStore(filesRoot: folder, databaseURL: database)
    }

    /// The file of a row: in `documents/`, not empty (unless told), and listed by a store that starts from disk.
    private func assertSaved(_ item: DocItem, in store: DocumentStore, allowEmpty: Bool = false,
                             file: StaticString = #filePath, line: UInt = #line) {
        let url = store.url(for: item)
        let documents = folder.appendingPathComponent("documents", isDirectory: true).standardizedFileURL.path
        XCTAssertTrue(url.standardizedFileURL.path.hasPrefix(documents + "/"), "\(url.path) is outside the documents folder", file: file, line: line)
        XCTAssertEqual(item.filePath, "documents/" + item.fileName, file: file, line: line)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(item.fileName) is not on disk", file: file, line: line)
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? -1
        if !allowEmpty { XCTAssertGreaterThan(size, 0, item.fileName, file: file, line: line) }
        let reloaded = freshStore()
        XCTAssertEqual(reloaded.documents, store.documents, "the list on disk differs", file: file, line: line)
        XCTAssertNotNil(reloaded.getDocument(item.id), file: file, line: line)
    }

    private func leftovers() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("documents").path)) ?? []
        return names.filter { $0.hasPrefix(".") }
    }

    func testCreatedEditedAndSavedDocumentsAreOnDisk() throws {
        try begin()
        let store = freshStore()
        let text = try store.createDocument(name: "Diary", type: .txt)
        assertSaved(text, in: store, allowEmpty: true)
        XCTAssertTrue(EditorSaver.save(text: "Monday: planed the oak shelf.", to: store.url(for: text), type: .txt, bold: false,
                                       italic: false, underline: false, fontSize: 14, alignment: .left))
        assertSaved(text, in: store)
        let word = try store.createDocument(name: "Letter", type: .docx)
        assertSaved(word, in: store)
        XCTAssertTrue(EditorSaver.save(text: "Dear neighbours\nSee you on Friday", to: store.url(for: word), type: .docx, bold: true,
                                       italic: false, underline: false, fontSize: 14, alignment: .left))
        assertSaved(word, in: store)

        // A store that starts from disk, as after closing the app: the same rows, the same content.
        let later = freshStore()
        XCTAssertEqual(Set(later.documents.map { $0.fileName }), ["Diary.txt", "Letter.docx"])
        let diary = try XCTUnwrap(later.getDocument(text.id))
        XCTAssertEqual(DocumentTextLoader.viewerText(url: later.url(for: diary), type: diary.fileType), "Monday: planed the oak shelf.")
        let letter = try XCTUnwrap(later.getDocument(word.id))
        XCTAssertEqual(DocumentTextLoader.editorText(url: later.url(for: letter), type: letter.fileType), "Dear neighbours\nSee you on Friday")
        XCTAssertEqual(DocxParser.parse(url: later.url(for: letter)).paragraphs.first?.isBold, true)
        XCTAssertEqual(leftovers(), [])
    }

    func testImportedScannedAndConvertedFilesAreOnDisk() async throws {
        try begin()
        let store = freshStore()
        let files = FileListModel(store: store, session: SessionStore(defaults: TestFolder.defaults()), api: BackendAPI(transport: MockBackend()))
        let outside = try TestFolder.make().appendingPathComponent("Report.txt")
        try Data("quarterly numbers".utf8).write(to: outside)
        await files.importFile(outside)
        let imported = try XCTUnwrap(store.documents.first { $0.fileName == "Report.txt" })
        assertSaved(imported, in: store)
        XCTAssertEqual(imported.size, 17)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path), "the picked file itself is left alone")

        await files.addScan(SampleOfficeFiles.scanImage())
        let scan = try XCTUnwrap(store.documents.first { $0.fileName.hasPrefix("scan_") })
        assertSaved(scan, in: store)
        XCTAssertNotNil(UIImage(contentsOfFile: store.url(for: scan).path))

        let model = ConversionModel(store: store)
        for target in ["PDF", "DOCX"] {
            await model.convert(documentId: imported.id, targetFormat: target)
            guard case .success(_, let name) = model.state else { return XCTFail("\(target): \(model.state)") }
            let made = try XCTUnwrap(store.documents.first { $0.fileName == name }, target)
            assertSaved(made, in: store)
            XCTAssertEqual(made.size, Int64((try Data(contentsOf: store.url(for: made))).count), target)
        }
        let later = freshStore()
        XCTAssertEqual(later.documents.count, 4)
        let pdf = try XCTUnwrap(later.documents.first { $0.fileName == "Report.pdf" })
        XCTAssertEqual(PDFDocument(url: later.url(for: pdf))?.pageCount, 1)
        let docx = try XCTUnwrap(later.documents.first { $0.fileName == "Report.docx" })
        XCTAssertEqual(DocumentTextLoader.viewerText(url: later.url(for: docx), type: .docx), "quarterly numbers")
        XCTAssertEqual(leftovers(), [])
    }

    func testRenameAndDeleteStayAfterARestart() throws {
        try begin()
        let store = freshStore()
        let first = try store.addFile(data: Data("one".utf8), fileName: "One.txt")
        let second = try store.addFile(data: Data("two".utf8), fileName: "Two.txt")
        XCTAssertTrue(store.renameDocument(first.id, to: "First.txt"))
        let renamed = try XCTUnwrap(store.getDocument(first.id))
        assertSaved(renamed, in: store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("documents/One.txt").path))
        // A name that is taken: nothing is overwritten, nothing changes.
        XCTAssertFalse(store.renameDocument(first.id, to: "Two.txt"))
        XCTAssertEqual(try String(contentsOf: store.url(for: second), encoding: .utf8), "two")
        XCTAssertEqual(try String(contentsOf: store.url(for: renamed), encoding: .utf8), "one")

        store.deleteDocumentAndFile(second.id)
        let later = freshStore()
        XCTAssertEqual(later.documents.map { $0.fileName }, ["First.txt"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("documents/Two.txt").path))
        XCTAssertEqual(try String(contentsOf: later.url(for: later.documents[0]), encoding: .utf8), "one")
    }

    /// A save or an import that fails leaves the old file whole and no half file behind.
    func testFailedWritesKeepTheOldFile() throws {
        try begin()
        let store = freshStore()
        let outside = try TestFolder.make()
        let source = outside.appendingPathComponent("Plan.txt")
        try Data("version one".utf8).write(to: source)
        let item = try store.importFile(from: source)
        XCTAssertEqual(try String(contentsOf: store.url(for: item), encoding: .utf8), "version one")

        // The same name again, but the source is gone: the import fails, version one stays.
        try FileManager.default.removeItem(at: source)
        XCTAssertThrowsError(try store.importFile(from: source))
        XCTAssertEqual(try String(contentsOf: store.url(for: item), encoding: .utf8), "version one")
        XCTAssertEqual(store.documents, [item])
        XCTAssertEqual(leftovers(), [], "no half-copied file is left")

        // The same name with new content replaces the file in one step.
        try Data("version two, longer".utf8).write(to: source)
        let again = try store.importFile(from: source)
        XCTAssertEqual(again.id, item.id)
        XCTAssertEqual(try String(contentsOf: store.url(for: again), encoding: .utf8), "version two, longer")
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(again.size, 19)
        XCTAssertEqual(leftovers(), [])

        // A save that cannot be written (the place is a folder) reports it and creates nothing else.
        let blocked = folder.appendingPathComponent("documents/blocked.docx", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data("inside".utf8).write(to: blocked.appendingPathComponent("kept.txt"))
        XCTAssertFalse(EditorSaver.save(text: "new text", to: blocked, type: .docx, bold: false, italic: false, underline: false,
                                        fontSize: 14, alignment: .left))
        XCTAssertFalse(EditorSaver.save(text: "new text", to: blocked, type: .txt, bold: false, italic: false, underline: false,
                                        fontSize: 14, alignment: .left))
        XCTAssertEqual(try String(contentsOf: blocked.appendingPathComponent("kept.txt"), encoding: .utf8), "inside")
        XCTAssertFalse(DocxWriter.write(url: folder.appendingPathComponent("no-such-folder/x.docx"), paragraphs: [DocxParagraph(text: "x")]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("no-such-folder").path))
    }

    func testABrokenListFileStartsEmptyAndIsWrittenAgain() throws {
        try begin()
        try Data("{ not json".utf8).write(to: database)
        let store = freshStore()
        XCTAssertTrue(store.documents.isEmpty)
        let item = try store.addFile(data: Data("x".utf8), fileName: "x.txt")
        XCTAssertEqual(freshStore().documents, [item])
    }

    func testSavedLoginSurvivesARestart() {
        let defaults = TestFolder.defaults()
        SessionStore(defaults: defaults).setGuestMode(true)
        XCTAssertTrue(SessionStore(defaults: defaults).isGuest())
        SessionStore(defaults: defaults).saveAuth(token: "t", userId: "u", email: "sam@example.com")
        let later = SessionStore(defaults: defaults)
        XCTAssertTrue(later.hasServerAccess())
        XCTAssertEqual(later.email, "sam@example.com")
        later.clearAuth()
        XCTAssertFalse(SessionStore(defaults: defaults).isLoggedIn())
    }

    func testBundledTestDocumentsFilter() throws {
        try begin()
        for name in ["a.pdf", "a.DOCX", "a.doc", "a.xls", "a.xlsx", "a.ppt", "a.pptx", "a.txt", "a.csv", "a.html", "a.jpg", "a.jpeg", "a.png"] {
            XCTAssertTrue(RealDocsFolder.accepts(name), name)
        }
        for name in ["a.md", "a.json", "a.rtf", "a.gif", "a.bmp", "a.tiff", "a.webp", "realdocs.json", "noending", "AppIcon60x60@2x.png"] {
            XCTAssertFalse(RealDocsFolder.accepts(name), name)
        }
        // No test documents: nothing is found, in a folder without them and without a folder at all.
        XCTAssertEqual(RealDocsFolder.files(in: folder), [])
        XCTAssertEqual(RealDocsFolder.files(in: nil), [])
        // Flat, or inside "RealDocs".
        try Data("a".utf8).write(to: folder.appendingPathComponent("b.txt"))
        try Data("a".utf8).write(to: folder.appendingPathComponent("a.pdf"))
        try Data("a".utf8).write(to: folder.appendingPathComponent("notes.md"))
        XCTAssertEqual(RealDocsFolder.files(in: folder).map { $0.lastPathComponent }, ["a.pdf", "b.txt"])
        let inside = folder.appendingPathComponent("RealDocs", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: inside.appendingPathComponent("c.docx"))
        XCTAssertEqual(RealDocsFolder.files(in: inside.deletingLastPathComponent()).map { $0.lastPathComponent }, ["c.docx"])

        let store = freshStore()
        let files = FileListModel(store: store, session: SessionStore(defaults: TestFolder.defaults()), api: BackendAPI(transport: MockBackend()))
        files.importBundled(RealDocsFolder.files(in: folder))
        XCTAssertEqual(files.files.map { $0.fileName }, ["c.docx"])
        XCTAssertNil(files.message)
        files.importBundled([])
        XCTAssertEqual(store.documents.count, 1)
    }

    /// Every real test document through the import of the Files picker, then a restart.
    func testEveryRealDocumentIsImportedAndStillThereAfterARestart() async throws {
        try begin()
        let manifest = try RealDocs.manifest()
        var names = manifest.docx.map { $0.file } + manifest.pdf.map { $0.file }
        names += ["Workshop budget.xlsx", "Workshop plan.pptx", "Workshop log.txt", "Windows note.txt", "Price list.csv",
                  "Semicolon list.csv", "Garden page.html", "Old letter.doc", "Old budget.xls", "Old plan.ppt",
                  "Tall photo.jpg", "Wide photo.jpg", "Form page.jpg", "Drawing.png"]
        let store = freshStore()
        let files = FileListModel(store: store, session: SessionStore(defaults: TestFolder.defaults()), api: BackendAPI(transport: MockBackend()))
        for name in names {
            XCTAssertTrue(RealDocsFolder.accepts(name), name)
            let source = try RealDocs.url(name)
            await files.importFile(source)
            XCTAssertEqual(files.message, "Imported \(name)", name)
            let item = try XCTUnwrap(store.documents.first { $0.fileName == name }, name)
            assertSaved(item, in: store)
            XCTAssertEqual(try Data(contentsOf: store.url(for: item)), try Data(contentsOf: source), "\(name): the copy differs")
            XCTAssertEqual(item.size, Int64(try Data(contentsOf: source).count), name)
        }
        let later = freshStore()
        XCTAssertEqual(later.documents.count, names.count)
        XCTAssertEqual(Set(later.documents.map { $0.fileName }), Set(names))
        XCTAssertEqual(leftovers(), [])
    }
}
