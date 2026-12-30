import XCTest
import PDFKit
import UIKit
@testable import DocumentViewer

@MainActor
final class AuthModelTests: XCTestCase {
    private func model(_ transport: BackendTransport = MockBackend()) -> (AuthModel, SessionStore) {
        let session = SessionStore(defaults: TestFolder.defaults())
        return (AuthModel(api: BackendAPI(transport: transport), session: session), session)
    }

    func testLoginNeedsBothFields() async {
        let (auth, session) = model()
        await auth.login(email: "", password: "secret1")
        XCTAssertEqual(auth.state, .error("Email and password are required"))
        await auth.login(email: "sam@example.com", password: "   ")
        XCTAssertEqual(auth.state, .error("Email and password are required"))
        XCTAssertFalse(session.isLoggedIn())
        auth.clearError()
        XCTAssertEqual(auth.state, .idle)
    }

    func testLoginSavesTheToken() async {
        let (auth, session) = model()
        await auth.login(email: "  sam@example.com ", password: "secret1")
        XCTAssertEqual(auth.state, .success(isGuest: false))
        XCTAssertEqual(session.getToken(), MockBackend.token)
        XCTAssertEqual(session.email, "sam@example.com", "the email is trimmed before it is sent")
        XCTAssertTrue(session.hasServerAccess())
        auth.checkAuthState()
        XCTAssertEqual(auth.state, .success(isGuest: false))
        auth.logout()
        XCTAssertEqual(auth.state, .loggedOut)
        XCTAssertFalse(session.isLoggedIn())
    }

    func testLoginErrors() async {
        let (auth, _) = model()
        await auth.login(email: "wrong@example.com", password: "secret1")
        XCTAssertEqual(auth.state, .error("Invalid email or password"))
        let (bad, _) = model(StatusTransport(code: 400))
        await bad.login(email: "a@example.com", password: "secret1")
        XCTAssertEqual(bad.state, .error("Bad request"))
        let (down, _) = model(StatusTransport(code: 503))
        await down.login(email: "a@example.com", password: "secret1")
        XCTAssertEqual(down.state, .error("Login failed (503)"))
        let (empty, _) = model(StatusTransport(code: 200))
        await empty.login(email: "a@example.com", password: "secret1")
        XCTAssertEqual(empty.state, .error("Empty response from server"))
        let (offline, session) = model(OfflineTransport())
        await offline.login(email: "a@example.com", password: "secret1")
        guard case .error(let message) = offline.state else { return XCTFail("no error shown") }
        XCTAssertTrue(message.hasPrefix("Cannot reach server: "), message)
        XCTAssertFalse(session.isLoggedIn())
    }

    func testRegisterRules() async {
        let (auth, session) = model()
        await auth.register(email: "sam@example.com", password: "secret1", username: "")
        XCTAssertEqual(auth.state, .error("All fields are required"))
        await auth.register(email: "sam@example.com", password: "12345", username: "sam")
        XCTAssertEqual(auth.state, .error("Password must be at least 6 characters"))
        await auth.register(email: "taken@example.com", password: "secret1", username: "sam")
        XCTAssertEqual(auth.state, .error("Email already registered or invalid input"))
        XCTAssertFalse(session.isLoggedIn())
        await auth.register(email: "sam@example.com", password: "secret1", username: "sam")
        XCTAssertEqual(auth.state, .success(isGuest: false))
        XCTAssertEqual(session.userId, "user-1")
        let (down, _) = model(StatusTransport(code: 500))
        await down.register(email: "sam@example.com", password: "secret1", username: "sam")
        XCTAssertEqual(down.state, .error("Registration failed (500)"))
    }

    func testSkipIsGuestMode() {
        let (auth, session) = model()
        auth.skipLogin()
        XCTAssertEqual(auth.state, .success(isGuest: true))
        XCTAssertTrue(session.isGuest())
        XCTAssertTrue(session.isLoggedIn())
        XCTAssertFalse(session.hasServerAccess())
        auth.checkAuthState()
        XCTAssertEqual(auth.state, .success(isGuest: true))
    }

    func testRequestsGoToTheAndroidPaths() async throws {
        let api = BackendAPI()
        let login = api.makeRequest("auth/login", method: "POST", token: nil)
        XCTAssertEqual(login.url?.absoluteString, "http://178.105.240.223/api/auth/login")
        XCTAssertEqual(login.httpMethod, "POST")
        XCTAssertNil(login.value(forHTTPHeaderField: "Authorization"))
        let list = api.makeRequest("documents", method: "GET", token: "Bearer abc")
        XCTAssertEqual(list.url?.absoluteString, "http://178.105.240.223/api/documents")
        XCTAssertEqual(list.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        let body = BackendAPI.multipartBody(boundary: "B", fileName: "a.txt", data: Data("hi".utf8))
        XCTAssertEqual(String(decoding: body, as: UTF8.self),
                       "--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.txt\"\r\nContent-Type: application/octet-stream\r\n\r\nhi\r\n--B--\r\n")
        let encoded = try JSONEncoder().encode(ConversionRequest(documentId: "42", targetFormat: "PDF"))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: String])
        XCTAssertEqual(fields, ["documentId": "42", "targetFormat": "PDF"])
        // The mock server knows the same calls.
        let mock = BackendAPI(transport: MockBackend())
        let documents = try await mock.getDocuments(token: "Bearer " + MockBackend.token)
        XCTAssertEqual(documents.body?.count, 3)
        let refused = try await mock.getDocuments(token: "Bearer other")
        XCTAssertEqual(refused.code, 403)
        XCTAssertFalse(refused.isSuccessful)
        let upload = try await mock.uploadDocument(token: "Bearer " + MockBackend.token, fileName: "a.txt", data: Data("hi".utf8))
        XCTAssertTrue(upload.isSuccessful)
    }
}

@MainActor
final class FileListModelTests: XCTestCase {
    private func make(_ transport: BackendTransport = MockBackend()) throws -> (FileListModel, DocumentStore, SessionStore) {
        let store = try TestFolder.store()
        let session = SessionStore(defaults: TestFolder.defaults())
        return (FileListModel(store: store, session: session, api: BackendAPI(transport: transport)), store, session)
    }

    private func outsideFile(_ name: String, _ text: String) throws -> URL {
        let url = try TestFolder.make().appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testEmptyListThenImport() async throws {
        let (files, store, _) = try make()
        XCTAssertEqual(files.uiState, .success([]))
        await files.importFile(try outsideFile("Notes.txt", "hello"))
        XCTAssertEqual(files.message, "Imported Notes.txt")
        XCTAssertEqual(files.files.map { $0.fileName }, ["Notes.txt"])
        XCTAssertEqual(store.documents.count, 1)
        files.consumeMessage()
        XCTAssertNil(files.message)
        await files.importFile(URL(fileURLWithPath: "/nowhere/missing.pdf"))
        XCTAssertEqual(files.message, "Import failed: Cannot open URI")
    }

    func testImportSeveralFiles() async throws {
        let (files, _, _) = try make()
        let urls = [try outsideFile("a.txt", "a"), URL(fileURLWithPath: "/nowhere/b.txt"), try outsideFile("c.csv", "x,y")]
        await files.importMultipleFiles(urls)
        XCTAssertEqual(files.message, "Imported 2 of 3 files")
        XCTAssertEqual(Set(files.files.map { $0.fileName }), ["a.txt", "c.csv"])
        XCTAssertEqual(files.files.first { $0.fileName == "c.csv" }?.fileType, .unknown)
    }

    func testSearchSortRenameDelete() async throws {
        let (files, store, _) = try make()
        store.insertDocument(DocItem(id: "1", fileName: "Budget.xlsx", fileType: .xlsx, size: 900, lastModified: 100, filePath: "documents/Budget.xlsx"))
        store.insertDocument(DocItem(id: "2", fileName: "Annual report.pdf", fileType: .pdf, size: 100, lastModified: 300, filePath: "documents/Annual report.pdf"))
        store.insertDocument(DocItem(id: "3", fileName: "Clean notes.txt", fileType: .txt, size: 500, lastModified: 200, filePath: "documents/Clean notes.txt"))
        files.loadFiles()
        XCTAssertEqual(files.files.map { $0.id }, ["2", "3", "1"])
        files.onSortChanged(.name)
        XCTAssertEqual(files.files.map { $0.id }, ["2", "1", "3"])
        files.onSortChanged(.size)
        XCTAssertEqual(files.files.map { $0.id }, ["1", "3", "2"])

        files.onSearchQueryChanged("NOTES")
        XCTAssertEqual(files.files.count, 3, "the list waits 300 ms before it follows the search text")
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(files.files.map { $0.id }, ["3"])
        files.onSearchQueryChanged("")
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(files.files.count, 3)

        files.renameDocument("3", newName: "Other.txt")
        XCTAssertEqual(files.message, "Rename failed", "there is no file behind this row")
        try Data("x".utf8).write(to: store.documentsDir.appendingPathComponent("Clean notes.txt"))
        files.consumeMessage()
        files.renameDocument("3", newName: "Other.txt")
        XCTAssertNil(files.message)
        XCTAssertEqual(store.getDocument("3")?.fileName, "Other.txt")

        files.deleteDocument("3")
        XCTAssertEqual(Set(files.files.map { $0.id }), ["1", "2"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.documentsDir.appendingPathComponent("Other.txt").path))
    }

    func testGuestBadgeAndSyncMessages() async throws {
        let (files, _, session) = try make()
        session.setGuestMode(true)
        files.loadFiles()
        XCTAssertTrue(files.isGuest)
        await files.syncWithServer()
        XCTAssertEqual(files.message, "Login required for cloud sync")
        XCTAssertFalse(files.isRefreshing)

        session.saveAuth(token: MockBackend.token, userId: "user-1", email: "sam@example.com")
        files.loadFiles()
        XCTAssertFalse(files.isGuest)
        await files.syncWithServer()
        XCTAssertEqual(files.message, "Server reports 3 documents")

        files.logout()
        XCTAssertFalse(session.isLoggedIn())
    }

    func testSyncFailures() async throws {
        let (failing, _, session) = try make(StatusTransport(code: 500))
        session.saveAuth(token: "t", userId: "u", email: "sam@example.com")
        await failing.syncWithServer()
        XCTAssertEqual(failing.message, "Sync failed (500)")
        let (offline, _, offlineSession) = try make(OfflineTransport())
        offlineSession.saveAuth(token: "t", userId: "u", email: "sam@example.com")
        await offline.syncWithServer()
        XCTAssertEqual(offline.message?.hasPrefix("Sync error: "), true)
        // An import still works when the upload fails.
        await offline.importFile(try outsideFile("Kept.txt", "kept"))
        XCTAssertEqual(offline.message, "Imported Kept.txt")
        XCTAssertEqual(offline.files.map { $0.fileName }, ["Kept.txt"])
    }

    func testScanIsSavedAsAJpeg() async throws {
        let (files, store, _) = try make()
        await files.addScan(SampleOfficeFiles.scanImage())
        let scan = try XCTUnwrap(files.files.first)
        XCTAssertTrue(scan.fileName.hasPrefix("scan_"), scan.fileName)
        XCTAssertTrue(scan.fileName.hasSuffix(".jpg"), scan.fileName)
        XCTAssertEqual(scan.fileType, .unknown)
        XCTAssertEqual(files.message, "Added \(scan.fileName)")
        let image = try XCTUnwrap(UIImage(contentsOfFile: store.url(for: scan).path))
        XCTAssertEqual(image.size, CGSize(width: 600, height: 800))
        await files.registerLocalFile(named: "not-there.jpg")
        XCTAssertEqual(files.message, "File not found")
        await files.importImageData(Data([0x89, 0x50, 0x4E, 0x47]), ending: "png")
        XCTAssertEqual(files.files.count, 2)
        XCTAssertEqual(files.message?.hasPrefix("Imported import_"), true)
    }
}

@MainActor
final class EditorAndConversionTests: XCTestCase {
    func testEditorSavesTextAsText() throws {
        let store = try TestFolder.store()
        let item = try store.createDocument(name: "notes", type: .txt)
        let url = store.url(for: item)
        XCTAssertTrue(EditorSaver.save(text: "first line\nsecond ✓", to: url, type: .txt, bold: true, italic: false,
                                       underline: false, fontSize: 20, alignment: .center))
        XCTAssertEqual(DocumentTextLoader.editorText(url: url, type: .txt), "first line\nsecond ✓")
        XCTAssertEqual(DocumentTextLoader.viewerText(url: url, type: .txt), "first line\nsecond ✓")
    }

    func testEditorSavesAWordFileThatOpensAgain() throws {
        let store = try TestFolder.store()
        let item = try store.createDocument(name: "letter", type: .docx)
        let url = store.url(for: item)
        XCTAssertTrue(EditorSaver.save(text: "Dear neighbours\n\nSee you on Friday", to: url, type: .docx, bold: true,
                                       italic: true, underline: true, fontSize: 18, alignment: .right))
        let content = DocxParser.parse(url: url)
        XCTAssertEqual(content.paragraphs.count, 3)
        XCTAssertEqual(content.paragraphs[0], DocxParagraph(text: "Dear neighbours", isBold: true, isItalic: true, isUnderline: true,
                                                            fontSize: 18, alignment: "RIGHT"))
        XCTAssertEqual(content.paragraphs[1].text, "")
        XCTAssertEqual(content.paragraphs[2].text, "See you on Friday")
        // What the editor and the viewer show next time.
        XCTAssertEqual(DocumentTextLoader.editorText(url: url, type: .docx), "Dear neighbours\n\nSee you on Friday")
        XCTAssertEqual(DocumentTextLoader.viewerText(url: url, type: .docx), "Dear neighbours\n\nSee you on Friday")
        XCTAssertEqual(EditorSaver.paragraphs(text: "a", bold: false, italic: false, underline: false, fontSize: 14, alignment: .left),
                       [DocxParagraph(text: "a", fontSize: 14, alignment: "LEFT")])
    }

    func testConversionModelAddsTheNewFile() async throws {
        let store = try TestFolder.store()
        SampleContent.fill(store)
        let model = ConversionModel(store: store)
        let text = try XCTUnwrap(store.documents.first { $0.fileName == "sample_text.txt" })
        await model.convert(documentId: text.id, targetFormat: "PDF")
        guard case .success(_, let result) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(result, "sample_text.pdf")
        let made = try XCTUnwrap(store.documents.first { $0.fileName == "sample_text.pdf" })
        XCTAssertEqual(made.fileType, .pdf)
        let pdf = try XCTUnwrap(PDFDocument(url: store.url(for: made)))
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertTrue(TestText.plain(pdf.string ?? "").contains("welcometodocumentviewer"), pdf.string ?? "")
        // The same conversion again does not overwrite the first result.
        await model.convert(documentId: text.id, targetFormat: "PDF")
        XCTAssertEqual(model.state, .success(jobId: resultJob(model), resultPath: "sample_text (1).pdf"))
        model.reset()
        XCTAssertEqual(model.state, .idle)
        await model.convert(documentId: "nope", targetFormat: "PDF")
        XCTAssertEqual(model.state, .error("Conversion failed: Document not found"))
    }

    private func resultJob(_ model: ConversionModel) -> String {
        if case .success(let job, _) = model.state { return job }
        return ""
    }

    func testEveryConversionOfTheSampleDocuments() throws {
        let store = try TestFolder.store()
        SampleContent.fill(store)
        func url(_ name: String) -> URL { store.documentsDir.appendingPathComponent(name) }
        func pdfText(_ data: Data, _ name: String, line: UInt = #line) -> String {
            guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else {
                XCTFail("\(name): not a PDF", line: line)
                return ""
            }
            return pdf.string ?? ""
        }

        // Word: PDF and TXT.
        let wordPDF = pdfText(try ConversionEngine.convert(url: url(SampleContent.wordName), type: .docx, targetFormat: "PDF"), "word")
        XCTAssertTrue(TestText.plain(wordPDF).contains("teamnotes"), wordPDF)
        XCTAssertTrue(TestText.plain(wordPDF).contains("pinebenchisdueonfriday"), wordPDF)
        let wordText = String(decoding: try ConversionEngine.convert(url: url(SampleContent.wordName), type: .docx, targetFormat: "TXT"), as: UTF8.self)
        XCTAssertEqual(wordText.components(separatedBy: "\n").count, 6)
        XCTAssertTrue(wordText.hasPrefix("Team notes\nThe workshop opens at eight"))

        // Excel: PDF and CSV.
        let sheetPDF = pdfText(try ConversionEngine.convert(url: url(SampleContent.sheetName), type: .xlsx, targetFormat: "PDF"), "sheet")
        XCTAssertTrue(TestText.plain(sheetPDF).contains("oakshelf212525"), sheetPDF)
        XCTAssertTrue(TestText.plain(sheetPDF).contains("grandtotal1455"), sheetPDF)
        let csv = String(decoding: try ConversionEngine.convert(url: url(SampleContent.sheetName), type: .xlsx, targetFormat: "CSV"), as: UTF8.self)
        XCTAssertEqual(csv, "Item,Quantity,Unit price,Total\nOak shelf,2,12.5,25\nPine bench,3,15.5,46.5\nMaple tray,4,18.5,74\n")

        // PowerPoint: PDF.
        let slidesPDF = pdfText(try ConversionEngine.convert(url: url(SampleContent.slidesName), type: .pptx, targetFormat: "PDF"), "slides")
        XCTAssertTrue(TestText.plain(slidesPDF).contains("slide1projectplan"), slidesPDF)
        XCTAssertTrue(TestText.plain(slidesPDF).contains("askatthefrontdesk"), slidesPDF)

        // Text: PDF and DOCX.
        let textDocx = DocxParser.parse(data: try ConversionEngine.convert(url: url("sample_text.txt"), type: .txt, targetFormat: "DOCX"))
        XCTAssertEqual(textDocx.paragraphs.first?.text, "Welcome to DocumentViewer!")
        XCTAssertEqual(textDocx.paragraphs.count, 7)

        // PDF: TXT and DOCX.
        let pdfTextOut = String(decoding: try ConversionEngine.convert(url: url(SampleContent.pdfName), type: .pdf, targetFormat: "TXT"), as: UTF8.self)
        XCTAssertTrue(TestText.plain(pdfTextOut).contains("userguidepageone"), pdfTextOut)
        XCTAssertTrue(TestText.plain(pdfTextOut).contains("userguidepagethree"), pdfTextOut)
        let pdfDocx = DocxParser.parse(data: try ConversionEngine.convert(url: url(SampleContent.pdfName), type: .pdf, targetFormat: "DOCX"))
        XCTAssertEqual(TestText.plain(pdfDocx.paragraphs.first?.text ?? ""), "userguidepageone")
        XCTAssertTrue(TestText.plain(DocumentTextLoader.wordText(pdfDocx)).contains("convertadocumenttoanotherformatfromthemenu"))

        // Other kinds: PDF. The web page is drawn as a page, the table text is in it.
        let csvPDF = pdfText(try ConversionEngine.convert(url: url("sample_data.csv"), type: .unknown, targetFormat: "PDF"), "csv")
        XCTAssertTrue(TestText.plain(csvPDF).contains("janesmith25sanfranciscodesign"), csvPDF)
        let htmlPDF = pdfText(try ConversionEngine.convert(url: url("sample_report.html"), type: .unknown, targetFormat: "PDF"), "html")
        XCTAssertTrue(TestText.plain(htmlPDF).contains("q42024financialreport"), htmlPDF)
        XCTAssertFalse(htmlPDF.contains("<h1>"), "the page is drawn, not its source")

        // A picture: one page.
        let picture = url("scan.jpg")
        try XCTUnwrap(SampleOfficeFiles.scanImage().jpegData(compressionQuality: 0.8)).write(to: picture)
        XCTAssertEqual(PDFDocument(data: try ConversionEngine.convert(url: picture, type: .unknown, targetFormat: "PDF"))?.pageCount, 1)
    }

    func testConversionErrors() throws {
        let store = try TestFolder.store()
        SampleContent.fill(store)
        func url(_ name: String) -> URL { store.documentsDir.appendingPathComponent(name) }
        func failure(_ name: String, _ type: DocFileType, _ target: String) -> ConversionError? {
            do {
                _ = try ConversionEngine.convert(url: url(name), type: type, targetFormat: target)
                return nil
            } catch {
                return error as? ConversionError
            }
        }
        XCTAssertEqual(failure("missing.txt", .txt, "PDF"), .unreadable)
        XCTAssertEqual(failure(SampleContent.wordName, .docx, "CSV"), .unsupported("CSV"))
        XCTAssertEqual(failure(SampleContent.sheetName, .xlsx, "DOCX"), .unsupported("DOCX"))
        XCTAssertEqual(failure(SampleContent.pdfName, .pdf, "PDF"), .unsupported("PDF"))
        XCTAssertEqual(failure(SampleContent.pdfName, .pdf, "XYZ"), .unsupported("XYZ"))
        // A file with an old Office ending that is not a new Office file.
        try Data("old binary".utf8).write(to: url("old.doc"))
        XCTAssertEqual(failure("old.doc", .doc, "PDF"), .unreadable)
        XCTAssertEqual(failure("old.doc", .doc, "TXT"), .unreadable)
        try Data().write(to: url("empty.txt"))
        XCTAssertEqual(failure("empty.txt", .txt, "PDF"), .empty)
        XCTAssertEqual(ConversionError.locked.localizedDescription, "Conversion failed: the PDF is password protected")
        XCTAssertEqual(ConversionError.unsupported("CSV").localizedDescription, "Conversion failed: CSV is not available for this file")
    }

    func testPdfInfoAndAnnotations() throws {
        let folder = try TestFolder.make()
        let source = folder.appendingPathComponent("guide.pdf")
        try SampleOfficeFiles.pdf(pages: SampleContent.pdfPages).write(to: source)
        XCTAssertEqual(PdfInfo.state(of: source), .open(pages: 3))
        XCTAssertEqual(PdfInfo.state(of: folder.appendingPathComponent("none.pdf")), .unreadable)

        let noted = folder.appendingPathComponent("noted.pdf")
        XCTAssertTrue(PdfAnnotationManager.addTextAnnotation(inputURL: source, outputURL: noted, pageNumber: 1, text: "Checked", x: 72, y: 700))
        let notedPage = try XCTUnwrap(PDFDocument(url: noted)?.page(at: 1))
        let note = try XCTUnwrap(notedPage.annotations.first { $0.type == "FreeText" }, "no text annotation on page 2")
        XCTAssertEqual(note.contents, "Checked")
        XCTAssertEqual(PDFDocument(url: noted)?.page(at: 0)?.annotations.contains { $0.type == "FreeText" }, false)

        let marked = folder.appendingPathComponent("marked.pdf")
        XCTAssertTrue(PdfAnnotationManager.addHighlight(inputURL: source, outputURL: marked, pageNumber: 0, x: 50, y: 600, width: 200, height: 20))
        let markedPage = try XCTUnwrap(PDFDocument(url: marked)?.page(at: 0))
        XCTAssertTrue(markedPage.annotations.contains { $0.type == "Highlight" }, "no highlight on page 1")

        XCTAssertFalse(PdfAnnotationManager.addHighlight(inputURL: source, outputURL: marked, pageNumber: 9, x: 0, y: 0, width: 1, height: 1))
        XCTAssertFalse(PdfAnnotationManager.addTextAnnotation(inputURL: folder.appendingPathComponent("none.pdf"), outputURL: noted,
                                                              pageNumber: 0, text: "x", x: 0, y: 0))
        XCTAssertEqual(PDFDocument(url: source)?.pageCount, 3, "the source file is not changed")
    }
}
