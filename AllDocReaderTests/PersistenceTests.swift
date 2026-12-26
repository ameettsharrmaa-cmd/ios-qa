import XCTest
import PDFKit
import UIKit
@testable import AllDocReader

/// Saved on the phone properly: after each save, export or conversion the file is where the app says it is,
/// inside the app's Documents folder, not empty, and opens again with the same content. The lists the app keeps
/// (recent files, bookmarks, language, subscription) come back in a fresh store. A save that fails leaves the old
/// file as it was.
final class PersistenceTests: RootedTestCase {

    /// The file is inside the app's Documents folder and not empty.
    private func assertStored(_ url: URL, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let base = AppPaths.root.standardizedFileURL.path + "/"
        XCTAssertTrue(url.standardizedFileURL.path.hasPrefix(base), "\(what) is outside the Documents folder: \(url.path)", file: file, line: line)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        XCTAssertGreaterThan(size, 0, "\(what) is missing or empty", file: file, line: line)
    }

    private func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @MainActor
    func testEverySaveAndExportIsAFileInTheDocumentsFolder() async throws {
        let defaults = TestSupport.defaults()
        let store = RecentFilesStore(defaults: defaults)

        // Word editor: Save, Save as copy, Download, signed copy.
        let docx = try TestSupport.write(SampleFiles.marketingDocx(), "Plan.docx", in: AppPaths.openedDir)
        let editor = EditorViewModel(recents: store)
        editor.load(docx)
        var first = editor.paras[0]
        first.text = "Plan, edited"
        editor.edit(first)
        editor.save(isSubscribed: true, asCopy: false)
        assertStored(docx, "the saved Word file")
        XCTAssertEqual(try DocxEditor().load(url: docx)[0].text, "Plan, edited", "the saved file opens with the edit")
        editor.save(isSubscribed: true, asCopy: true)
        let copyName = try XCTUnwrap(editor.lastMessage?.replacingOccurrences(of: "Saved a copy: ", with: ""))
        assertStored(AppPaths.exportFile(copyName), "the Word copy")
        editor.downloadAsWord(isSubscribed: true)
        let download = AppPaths.downloadsDir.appendingPathComponent("Plan.docx")
        assertStored(download, "the Word download")
        XCTAssertEqual(try DocxEditor().load(url: download)[0].text, "Plan, edited")
        let signed = try XCTUnwrap(editor.addSignature(strokes: [[CGPoint(x: 1, y: 1), CGPoint(x: 90, y: 30)]], canvasW: 100, canvasH: 40))
        assertStored(signed, "the signed Word file")

        // Excel and PowerPoint editors.
        let xlsx = try TestSupport.write(SampleFiles.budgetXlsx(), "Budget.xlsx", in: AppPaths.openedDir)
        let sheet = XlsxEditorViewModel(recents: store)
        sheet.load(url: xlsx, name: "Budget.xlsx")
        sheet.editCell(sheet: 0, row: 2, col: 1, value: "9")
        sheet.save(isSubscribed: true, asCopy: false)
        assertStored(xlsx, "the saved workbook")
        XCTAssertEqual(try XlsxReader.read(try Data(contentsOf: xlsx)).sheets[0].rows[2][1].value, "9")
        let pptx = try TestSupport.write(SampleFiles.pitchDeck(), "Deck.pptx", in: AppPaths.openedDir)
        let slides = PptxEditorViewModel(recents: store)
        slides.load(url: pptx, name: "Deck.pptx")
        var title = slides.items[0]
        title.text = "Deck, edited"
        slides.edit(title)
        slides.save(isSubscribed: true, asCopy: false)
        assertStored(pptx, "the saved deck")
        XCTAssertEqual(try PptxReader.read(try Data(contentsOf: pptx)).slides[0].title, "Deck, edited")

        // PDF tools, signature, pictures, scan, conversion.
        let pdf = try TestSupport.write(SampleFiles.proposalPDF(), "Proposal.pdf", in: AppPaths.openedDir)
        let merged = try PDFTools.merge([pdf, pdf], outName: "merged.pdf")
        assertStored(merged, "the merged PDF")
        XCTAssertEqual(try PDFTools.pageCount(merged), 6)
        let extracted = try PDFTools.split(pdf, pageIndices: [0], outName: "extracted.pdf")
        assertStored(extracted, "the extracted PDF")
        let compressed = try PDFTools.compress(pdf, outName: "compressed.pdf")
        assertStored(compressed.file, "the compressed PDF")
        XCTAssertEqual(Int64((try Data(contentsOf: compressed.file)).count), compressed.afterBytes, "the reported size is the size on disk")
        let signedPDF = try SignatureStamper.stampFile(pdfURL: pdf, pageIndex: 0, strokes: [[CGPoint(x: 1, y: 1), CGPoint(x: 90, y: 30)]],
                                                       canvas: CGSize(width: 100, height: 40))
        assertStored(signedPDF, "the signed PDF")
        let page = try XCTUnwrap(ScanEngine.saveJPEG(ScanEngine.samplePage(1)))
        let pictures = try ImageToPDF.create(imageURLs: [page], outName: "images_1.pdf")
        assertStored(pictures, "the picture PDF")
        let scanner = ScannerViewModel(recents: store)
        scanner.addCroppedPage(page)
        scanner.saveAsPdf("My scan")
        let scan = AppPaths.downloadsDir.appendingPathComponent("My scan.pdf")
        assertStored(scan, "the scan")
        XCTAssertEqual(PDFDocument(url: scan)?.pageCount, 1)
        let result = await ConversionEngine.convert(url: pdf, displayName: "Proposal.pdf", target: .docx)
        guard case .success(let word) = result else { return XCTFail("\(result)") }
        assertStored(word, "the converted Word file")
        let files = FilesViewModel(recents: store)
        files.downloadCopy(pdf, name: "Proposal.pdf")
        assertStored(AppPaths.downloadsDir.appendingPathComponent("Proposal.pdf"), "the downloaded copy")

        // The recent list is the same in a fresh store, and every entry points at a file that exists.
        let reloaded = RecentFilesStore(defaults: defaults).all()
        XCTAssertEqual(reloaded, store.all())
        XCTAssertEqual(Set(reloaded.map { $0.name }), ["Plan.docx", "Budget.xlsx", "Deck.pptx", "My scan.pdf"])
        for entry in reloaded { assertStored(entry.url, "the recent file \(entry.name)") }
        // Everything made is found again by a fresh scan of the folders.
        let listed = Set(FileStore.scan().map { $0.name })
        for name in ["Plan.docx", "Budget.xlsx", "Deck.pptx", "merged.pdf", "extracted.pdf", "compressed.pdf", "My scan.pdf", "Proposal.docx"] {
            XCTAssertTrue(listed.contains(name), "\(name) is not listed")
        }
        XCTAssertFalse(FileStore.scan().contains { $0.size <= 0 }, "no listed file is empty")
    }

    func testAFailedSaveKeepsTheOldFileAndLeavesNoHalfFile() throws {
        let folder = AppPaths.openedDir
        let docx = try TestSupport.write(DocxBuilder.build([DocxBuilder.text("Old text")]), "keep.docx", in: folder)
        let xlsx = try TestSupport.write(SampleFiles.budgetXlsx(), "keep.xlsx", in: folder)
        let pptx = try TestSupport.write(SampleFiles.pitchDeck(), "keep.pptx", in: folder)
        let before = [try Data(contentsOf: docx), try Data(contentsOf: xlsx), try Data(contentsOf: pptx)]
        let listing = names(in: folder)

        let editor = DocxEditor()
        var paras = try editor.load(url: docx)
        paras[0].text = "New text"
        editor.update(paras[0])
        let deck = PptxEditor()
        var items = try deck.load(url: pptx)
        items[0].text = "New title"
        deck.update(items[0])

        // The folder cannot be written: the save fails.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        let wordResult = try editor.save(mode: .overwrite)
        let deckResult = try deck.save(asCopy: false)
        XCTAssertThrowsError(try XlsxEditor.apply(edits: [XlsxEditor.CellKey(sheet: 0, row: 1, col: 1): "5"], to: before[1]).write(to: xlsx, options: .atomic))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)

        XCTAssertFalse(wordResult.wroteToOriginal, "the editor reports that the file was not written")
        XCTAssertFalse(deckResult.wroteToOriginal)
        XCTAssertEqual(try Data(contentsOf: docx), before[0], "the old Word file is untouched")
        XCTAssertEqual(try Data(contentsOf: xlsx), before[1], "the old workbook is untouched")
        XCTAssertEqual(try Data(contentsOf: pptx), before[2], "the old deck is untouched")
        XCTAssertEqual(names(in: folder), listing, "no half-written or temporary file is left in the folder")
        XCTAssertEqual(try DocxEditor().load(url: docx)[0].text, "Old text")

        // Once the folder can be written again, the same save goes through.
        XCTAssertTrue(try editor.save(mode: .overwrite).wroteToOriginal)
        XCTAssertEqual(try DocxEditor().load(url: docx)[0].text, "New text")
    }

    @MainActor
    func testSettingsAndListsSurviveARestart() throws {
        // Language: the choice is stored and read back by a fresh store.
        let savedLanguage = UserDefaults.standard.string(forKey: L10n.prefsKey)
        defer {
            UserDefaults.standard.set(savedLanguage, forKey: L10n.prefsKey)
            L10n.savedTag = savedLanguage ?? ""
        }
        LocaleStore().setLanguage("fr")
        XCTAssertEqual(UserDefaults.standard.string(forKey: L10n.prefsKey), "fr")
        L10n.savedTag = ""
        let fresh = LocaleStore()
        fresh.reload()
        XCTAssertEqual(fresh.tag, "fr")
        XCTAssertEqual(L10n.t("settings_title"), "Paramètres")
        XCTAssertFalse(L10n.isRightToLeft)
        fresh.setLanguage("ar")
        XCTAssertTrue(L10n.isRightToLeft)
        fresh.setLanguage("")
        XCTAssertEqual(L10n.savedTag, "")

        // Subscription flag.
        let wasSubscribed = Subscription.shared.isSubscribed
        defer { Subscription.shared.setSubscribed(wasSubscribed) }
        Subscription.shared.setSubscribed(true)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: Subscription.key))
        Subscription.shared.setSubscribed(false)
        Subscription.shared.reload()
        XCTAssertFalse(Subscription.shared.isSubscribed)

        // Bookmarks and recents in fresh stores.
        let defaults = TestSupport.defaults()
        let url = AppPaths.openedDir.appendingPathComponent("a.pdf")
        BookmarkStore(defaults: defaults).toggle(url, page: 4)
        RecentFilesStore(defaults: defaults).record(url: url, name: "a.pdf", format: .pdf, now: 77)
        XCTAssertEqual(BookmarkStore(defaults: defaults).get(url), [4])
        XCTAssertEqual(RecentFilesStore(defaults: defaults).all(), [RecentFile(path: "Opened/a.pdf", name: "a.pdf", format: .pdf, lastOpened: 77)])
    }

    @MainActor
    func testResetWipesOnlyWhenAskedAndSampleDataIsNotSeededByItself() throws {
        // The unit tests start the app without launch arguments: nothing is wiped, seeded or imported.
        XCTAssertFalse(LaunchSetup.resetData)
        XCTAssertFalse(LaunchSetup.sampleData)
        XCTAssertFalse(LaunchSetup.realDocs)
        XCTAssertNil(LaunchSetup.startScreen)
        let kept = try TestSupport.write(Data("keep me".utf8), "kept.txt", in: AppPaths.openedDir)
        LaunchSetup.prepare()
        XCTAssertEqual(try Data(contentsOf: kept), Data("keep me".utf8), "starting the app again keeps the files")
        XCTAssertEqual(FileStore.scan().map { $0.name }, ["kept.txt"], "and adds none")

        // The reset itself empties the three folders.
        _ = try FileStore.saveToDownloads(fileName: "d.pdf", data: Data("x".utf8))
        _ = try TestSupport.write(Data("x".utf8), "e.pdf", in: AppPaths.exportsDir)
        LaunchSetup.wipe()
        XCTAssertTrue(FileStore.scan().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
    }

    func testRealDocumentsAreImportedThroughThePickerCode() throws {
        let files = LaunchSetup.realDocFiles()
        // Without the CI folder there is nothing to import, and nothing happens.
        LaunchSetup.importRealDocs()
        let listed = FileStore.allFiles(extensions: DocFormat.allCases.flatMap { $0.extensions } + LaunchSetup.pictureExtensions)
        XCTAssertEqual(listed.count, files.count)
        for file in listed {
            XCTAssertEqual(AppPaths.relativePath(of: file.url), "Opened/" + file.name, "imported files are copies in the app's folder")
        }
        // Kinds the app does not open are never imported.
        XCTAssertFalse(files.contains { ["rtf", "html", "json"].contains($0.pathExtension.lowercased()) })
    }
}
