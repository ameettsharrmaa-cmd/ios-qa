import XCTest
import PDFKit
@testable import AllDocReader

/// The "Share or export" list: which rows a file has, what they say, and the files made for them.
final class ExportTests: RootedTestCase {

    func testRowsForEachKindOfFile() {
        XCTAssertEqual(ExportRow.rows(for: .pdf), [.email, .whatsApp, .save, .word, .print])
        for format in [DocFormat.docx, .xlsx, .pptx] {
            XCTAssertEqual(ExportRow.rows(for: format), [.email, .whatsApp, .save, .pdf, .print], format.rawValue)
        }
        XCTAssertEqual(ExportRow.rows(for: .txt), [.email, .whatsApp, .save, .print])
    }

    func testRowsSayWhatTheyDo() {
        XCTAssertTrue(ExportRow.email.detail(mailIsSetUp: true).contains("attached"))
        XCTAssertTrue(ExportRow.email.detail(mailIsSetUp: false).contains("share list"), "no mail account: another screen opens")
        XCTAssertTrue(ExportRow.whatsApp.detail(mailIsSetUp: true).contains("share list"), "the app cannot open a chat with a file")
        XCTAssertTrue(ExportRow.word.detail(mailIsSetUp: true).contains("layout can change"))
        XCTAssertEqual(ExportService.mime(URL(fileURLWithPath: "/a/b.pdf")), "application/pdf")
        XCTAssertEqual(ExportService.mime(URL(fileURLWithPath: "/a/b.docx")), Docx.mime)
        XCTAssertEqual(ExportService.mime(URL(fileURLWithPath: "/a/b.xyz")), "application/octet-stream")
    }

    /// The files made for an export have the name of the document and do not land in the user's folders.
    @MainActor
    func testConvertedFilesAreScratchFiles() async throws {
        let pdf = try TestSupport.write(SampleFiles.tenancyPDF(), "Contract.pdf", in: AppPaths.openedDir)
        let word = try await ExportService.converted(ExportFile(url: pdf, name: "Contract.pdf", format: .pdf), to: .docx)
        XCTAssertEqual(word.lastPathComponent, "Contract.docx")
        XCTAssertTrue(TestSupport.plain(DocxReader.plainText(try DocxReader.read(try Data(contentsOf: word)))).contains("tenancycontract"))

        let xlsx = try TestSupport.write(SampleFiles.budgetXlsx(), "Budget.xlsx", in: AppPaths.openedDir)
        let made = try await ExportService.converted(ExportFile(url: xlsx, name: "Budget.xlsx", format: .xlsx), to: .pdf)
        XCTAssertEqual(made.lastPathComponent, "Budget.pdf")
        XCTAssertGreaterThan(PDFDocument(url: made)?.pageCount ?? 0, 0)
        XCTAssertEqual(Set(FileStore.scan().map { $0.name }), ["Contract.pdf", "Budget.xlsx"])
    }

    /// From the Word editor the unsaved text goes out, and the file itself stays as it is.
    @MainActor
    func testEditorExportsWhatIsOnTheScreen() throws {
        let url = try TestSupport.write(DocxBuilder.build([DocxBuilder.text("Saved text")]), "Letter.docx", in: AppPaths.openedDir)
        let vm = EditorViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()))
        vm.load(url)
        var first = vm.paras[0]
        first.text = "Unsaved text"
        vm.edit(first)
        let out = try XCTUnwrap(vm.fileForExport())
        XCTAssertEqual(out.lastPathComponent, "Letter.docx")
        XCTAssertNotEqual(out.path, url.path)
        XCTAssertEqual(try DocxEditor().load(url: out)[0].text, "Unsaved text")
        XCTAssertEqual(try DocxEditor().load(url: url)[0].text, "Saved text")
    }

    @MainActor
    func testListClosesWithItsScreen() {
        Subscription.shared.paywallOn = false
        let app = AppModel()
        app.openExport(URL(fileURLWithPath: "/tmp/a.pdf"), name: "a.pdf", format: .pdf)
        XCTAssertEqual(app.exportFile?.name, "a.pdf")
        app.home()
        XCTAssertNil(app.exportFile)
    }
}
