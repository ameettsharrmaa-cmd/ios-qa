import XCTest

/// Real documents inside the running app, and proof that work is saved on the phone.
/// `-realDocs` imports the real-format test files that CI puts into the app bundle (folder `RealDocs`) through
/// the code the Files picker uses. Without those files the three real-document tests are skipped.
final class RealAndSavedUITests: UITestBase {

    // What realdocs.json, which comes with the files, says about them. The tests take page counts, words and
    // phrases from it, so they hold for any set of files with these names.
    private struct RealWord: Decodable {
        let file: String
        let phrases: [String]
    }

    private struct RealPageWords: Decodable {
        let page: Int
        let words: [String]
    }

    private struct RealPDF: Decodable {
        let file: String
        let locked: Bool
        let pages: Int
        let words: [RealPageWords]
    }

    private struct RealManifest: Decodable {
        let docx: [RealWord]
        let pdf: [RealPDF]
    }

    private func manifest() throws -> RealManifest {
        guard let url = Bundle(for: RealAndSavedUITests.self).url(forResource: "realdocs", withExtension: "json") else {
            throw XCTSkip("Real documents are only added on CI")
        }
        return try JSONDecoder().decode(RealManifest.self, from: Data(contentsOf: url))
    }

    private func pdf(_ name: String) throws -> RealPDF {
        try XCTUnwrap(try manifest().pdf.first { $0.file == name }, "\(name) is not in realdocs.json")
    }

    /// Letters and digits only, lowercased: the form of the phrases in realdocs.json.
    private func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// Waits until the texts on screen, taken together, contain one of these phrases or words.
    private func expectOnScreen(_ app: XCUIApplication, anyOf wanted: [String], _ what: String, timeout: TimeInterval = 40,
                                file: StaticString = #filePath, line: UInt = #line) {
        let targets = wanted.map { plain($0) }.filter { !$0.isEmpty }
        XCTAssertFalse(targets.isEmpty, "\(what): realdocs.json gives nothing to look for", file: file, line: line)
        let deadline = Date().addingTimeInterval(timeout)
        var seen = ""
        while Date() < deadline {
            seen = plain(app.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: " "))
            if targets.contains(where: { seen.contains($0) }) { return }
            usleep(500_000)
        }
        XCTFail("\(what): none of \(targets.prefix(4)) is on screen; the screen shows \"\(seen.prefix(200))\"", file: file, line: line)
    }

    private func launchReal() throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments.append(contentsOf: ["-resetData", "-realDocs"])
        app.launchArguments.append(contentsOf: UITestBase.mocks)
        app.launch()
        home(app)
        tap(app, "nav-Files")
        if !el(app, "category-PDF").soon(20) { XCTFail("My Files did not open") }
        // Nothing imported: the card of the empty folder is shown (the folder is read when the screen opens).
        if el(app, "allowAccess").exists { throw XCTSkip("Real documents are only added on CI") }
        return app
    }

    /// Finds a real file in My Files, checks it has a size, and opens it.
    private func openReal(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = findFile(app, name, file: file, line: line)
        XCTAssertFalse(row.label.contains("—"), "\(name) has no size: \(row.label)", file: file, line: line)
        row.tap()
    }

    private func backHome(_ app: XCUIApplication) {
        tap(app, "backButton")
        home(app)
    }

    // MARK: 11. Every real file kind in its viewer

    func testRealDocumentsOpenInTheirViewers() throws {
        let app = try launchReal()
        // Every .docx of the list, and the old .doc, count as Word.
        let wordFiles = try manifest().docx.count + 1
        waitLabel(need(app, "category-DOCX"), contains: "\(wordFiles)")
        snap(app, "real-files-list")

        // Word, with Latin and with Devanagari text.
        let listed = try manifest()
        for name in ["Dogs article.docx", "Hindi sample.docx"] {
            let doc = try XCTUnwrap(listed.docx.first { $0.file == name }, "\(name) is not in realdocs.json")
            openReal(app, name)
            title(app, name)
            expectOnScreen(app, anyOf: doc.phrases, "\(name): text of the document")
            snap(app, "real-word-\(name)")
            backHome(app)
        }

        // PDF: pages, search, bookmark; the long one; the locked one.
        let handbook = try pdf("Trading handbook.pdf")
        let wordPage = try XCTUnwrap(handbook.words.first, "realdocs.json lists no words for Trading handbook.pdf")
        let word = try XCTUnwrap(wordPage.words.first, "realdocs.json lists no word")
        openReal(app, "Trading handbook.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ \(handbook.pages)")
        tap(app, "pdfSearchButton")
        need(app, "pdfSearchField").tap()
        app.typeText(word + "\n")
        waitLabel(need(app, "pdfSearchStatus", timeout: 60), contains: "match(es) on")
        XCTAssertTrue(el(app, "pdfHit-\(wordPage.page + 1)").soon(20), "\"\(word)\" is on page \(wordPage.page + 1)")
        snap(app, "real-pdf-search")
        tap(app, "pdfSearchClose")
        tap(app, "pdfBookmarkButton")
        XCTAssertTrue(el(app, "pdfBookmarked").soon(10))
        backHome(app)
        let notice = try pdf("Railway notice 99 pages.pdf")
        openReal(app, "Railway notice 99 pages.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ \(notice.pages)")
        slidePdf(app, toEnd: true, expect: "\(notice.pages) / \(notice.pages)")
        snap(app, "real-pdf-99-pages")
        backHome(app)
        openReal(app, "Locked.pdf")
        waitLabel(need(app, "docError", timeout: 60), contains: "This PDF is locked with a password.")
        snap(app, "real-pdf-locked")
        backHome(app)

        // Excel
        openReal(app, "Workshop budget.xlsx")
        waitLabel(need(app, "cell-A2", timeout: 60), contains: "Oak shelf")
        waitLabel(need(app, "cell-C2"), contains: "$12.50")
        tap(app, "cell-D3")
        waitLabel(need(app, "formulaBar"), contains: "=B3*C3")
        tap(app, "sheetTab-Summary")
        waitLabel(need(app, "cell-B4"), contains: "3/14/26")
        snap(app, "real-excel")
        backHome(app)

        // PowerPoint
        openReal(app, "Workshop plan.pptx")
        waitLabel(need(app, "slideCounter", timeout: 60), contains: "Slide 1 of 6")
        waitLabel(need(app, "slideTitle"), contains: "Workshop plan, slide 1")
        snap(app, "real-powerpoint")
        backHome(app)

        // Old Office files are shown as pages.
        for name in ["Old letter.doc", "Old budget.xls", "Old plan.ppt"] {
            openReal(app, name)
            XCTAssertTrue(el(app, "pdfPages").soon(180), "\(name) is shown as pages")
            title(app, name)
            snap(app, "real-old-\(name)")
            backHome(app)
        }

        // Text files: plain text, UTF-16 from Notepad, CSV, Markdown.
        for (name, words) in [("Workshop log.txt", "Workshop log for the spring season"), ("Windows note.txt", "Saved by Notepad"),
                              ("Price list.csv", "Oak shelf"), ("Reading notes.md", "Chapter one")] {
            openReal(app, name)
            expectText(app, words)
            snap(app, "real-text-\(name)")
            backHome(app)
        }

        // Kinds the app does not open (RTF, web page, JSON) are not imported, so they are not in the list.
        tap(app, "nav-Files")
        need(app, "filesSearch").tap()
        app.typeText("Open letter\n")
        waitLabel(need(app, "deviceEmpty"), contains: "No files match")
        snap(app, "real-not-claimed-kinds")
    }

    // MARK: 12. Editing and converting real files

    func testRealDocumentsEditAndConvert() throws {
        let app = try launchReal()

        // Word: edit and save, then the reopened file shows the edit.
        fileMenu(app, "Dogs article.docx")
        tapButton(app, "Edit")
        typeInto(need(app, "para-0", timeout: 30), " EDITED")
        tap(app, "editorSave")
        expectToast(app, "Saved")
        backHome(app)
        openReal(app, "Dogs article.docx")
        expectText(app, "EDITED")
        snap(app, "real-word-edited")
        backHome(app)

        // Excel: change a cell and save.
        fileMenu(app, "Workshop budget.xlsx")
        tapButton(app, "Edit")
        tap(app, "cell-B2", timeout: 60)
        retype(need(app, "cellField"), "10")
        tap(app, "xlsxSave")
        expectToast(app, "Saved")
        tap(app, "backButton")
        backHome(app)
        openReal(app, "Workshop budget.xlsx")
        waitLabel(need(app, "cell-B2", timeout: 60), contains: "10")
        snap(app, "real-excel-edited")
        backHome(app)

        // PowerPoint: change a title and save.
        fileMenu(app, "Workshop plan.pptx")
        tapButton(app, "Edit")
        typeInto(need(app, "pptxField-0:0", timeout: 60), " EDITED")
        tap(app, "pptxSave")
        expectToast(app, "Saved")
        tap(app, "backButton")
        backHome(app)
        openReal(app, "Workshop plan.pptx")
        waitLabel(need(app, "slideTitle", timeout: 60), contains: "EDITED")
        snap(app, "real-powerpoint-edited")

        // Visual slides of the real deck.
        tap(app, "pptxPresentButton")
        waitLabel(need(app, "slideShowCounter", timeout: 180), contains: "1 / 6")
        snap(app, "real-powerpoint-slide-show")
        tap(app, "slideShowExit")
        backHome(app)

        // Convert to PDF from the row menu: the new file is in the list with a size.
        fileMenu(app, "Quotes.docx")
        tapButton(app, "Convert to PDF")
        converted(app, "Done — Quotes.pdf")
        tap(app, "backButton")
        let made = findFile(app, "Quotes.pdf")
        XCTAssertTrue(made.label.contains("KB") || made.label.contains("MB"), "Quotes.pdf has a size: \(made.label)")
        snap(app, "real-word-to-pdf")

        // PPT → PDF and PDF → Word from Tools.
        tools(app)
        tap(app, "tool-PPT → PDF")
        pick(app, "Workshop plan.pptx")
        converted(app, "Done — Workshop plan.pdf")
        tap(app, "convertOpen")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 6")
        snap(app, "real-powerpoint-to-pdf")
        backHome(app)
        tools(app)
        tap(app, "tool-PDF → Word")
        alertButton(app, "Choose a PDF")
        pick(app, "Product datasheet.pdf")
        converted(app, "Done — Product datasheet.docx")
        tap(app, "convertOpen")
        title(app, "Product datasheet.docx")
        let firstPage = try XCTUnwrap(try pdf("Product datasheet.pdf").words.first, "realdocs.json lists no words for Product datasheet.pdf")
        expectOnScreen(app, anyOf: firstPage.words, "Product datasheet.docx: words of the PDF's first listed page")
        snap(app, "real-pdf-to-word")
        backHome(app)

        // A locked PDF cannot be converted: the app says why.
        tools(app)
        tap(app, "tool-PDF → Word")
        alertButton(app, "Choose a PDF")
        pick(app, "Locked.pdf")
        waitLabel(need(app, "convertFailedMessage", timeout: 60), contains: "locked with a password")
        snap(app, "real-locked-conversion")
        tap(app, "convertBack")
        title(app, "Tools")
    }

    // MARK: 13. PDF tools, signature, rename, delete and pictures on real files

    func testRealDocumentsToolsSignAndPictures() throws {
        let app = try launchReal()

        // Merge, split, compress.
        tools(app)
        tap(app, "tool-Merge files")
        tap(app, "toolAddPdfs")
        pick(app, "Product datasheet.pdf")
        tap(app, "toolAddPdfs")
        pick(app, "Excel shortcuts.pdf")
        tap(app, "toolMerge")
        waitLabel(need(app, "toolNote", timeout: 120), contains: "Merged 2 files.")
        tap(app, "toolOpen")
        let mergedPages = try pdf("Product datasheet.pdf").pages + pdf("Excel shortcuts.pdf").pages
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ \(mergedPages)")
        snap(app, "real-merged")
        backHome(app)
        tools(app)
        tap(app, "tool-Split PDF")
        tap(app, "toolPickPdf")
        pick(app, "Trading handbook.pdf")
        let handbookPages = try pdf("Trading handbook.pdf").pages
        waitLabel(need(app, "toolSourceName", timeout: 30), contains: "(\(handbookPages) pages)")
        need(app, "toolRanges").tap()
        app.typeText("1-3\n")
        tap(app, "toolExtract")
        waitLabel(need(app, "toolNote", timeout: 120), contains: "Extracted 3 pages.")
        snap(app, "real-split")
        tap(app, "backButton")
        tap(app, "tool-Compress PDF")
        tap(app, "toolPickPdf")
        pick(app, "Locked.pdf")
        tap(app, "toolCompress")
        waitLabel(need(app, "toolError", timeout: 60), contains: "locked with a password")
        tap(app, "toolPickPdf")
        pick(app, "Receipt photos.pdf")
        tap(app, "toolCompress")
        waitLabel(need(app, "toolDone", timeout: 120), contains: "Done — compressed.pdf")
        snap(app, "real-compressed")
        let photoPages = try pdf("Receipt photos.pdf").pages
        tap(app, "toolOpen")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ \(photoPages)")

        // Sign the PDF that is open (the compressed copy of the real photo PDF).
        tap(app, "pdfSignButton")
        drawSignature(app)
        tap(app, "signatureDone")
        tap(app, "placeConfirm", timeout: 30)
        title(app, "signed_")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ \(photoPages)")
        snap(app, "real-signed-pdf")
        backHome(app)

        // Rename and delete real files.
        fileMenu(app, "Twenty books.docx")
        tapButton(app, "Rename")
        retype(need(app, "renameField"), "Books list.docx")
        tap(app, "dialogOK")
        XCTAssertTrue(findFile(app, "Books list.docx").exists)
        fileMenu(app, "Website guide.docx")
        tapButton(app, "Delete")
        alertButton(app, "Delete")
        waitGone(el(app, "deviceRow-Website guide.docx"))

        // Eight real pictures (JPEG, PNG, WebP, GIF, BMP, TIFF) into one PDF.
        tools(app)
        tap(app, "tool-Image → PDF")
        for name in ["Tall photo.jpg", "Wide photo.jpg", "Form page.jpg", "Drawing.png", "Small picture.webp", "Chart.gif", "Old scan.bmp", "Fax.tiff"] {
            tap(app, "imagesGallery")
            pick(app, name)
        }
        waitLabel(need(app, "imagesCreate"), contains: "Create PDF (8)")
        snap(app, "real-pictures")
        tap(app, "imagesCreate")
        XCTAssertTrue(app.alerts["PDF created"].soon(120))
        alertButton(app, "Open")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 8")
        snap(app, "real-pictures-pdf")
        backHome(app)

        // "Add file", From Gallery: the picture is already in Image → PDF, and Back goes Home.
        tap(app, "fabOpen")
        tap(app, "addGallery")
        pick(app, "Wide photo.jpg")
        title(app, "Image → PDF")
        waitLabel(need(app, "imagesCreate"), contains: "Create PDF (1)")
        snap(app, "real-picture-from-add-file")
        backHome(app)
    }

    // MARK: 14. Saved on the phone: everything is still there after the app is closed

    func testWorkIsStillThereAfterRestart() {
        var app = launch()

        // Edit and save a Word file.
        openFromHome(app, "Welcome — Read me first.docx")
        tap(app, "docxEditButton")
        typeInto(need(app, "para-1", timeout: 30), "Kept after restart. ")
        tap(app, "editorSave")
        expectToast(app, "Saved")
        backHome(app)

        // Rename a file and convert one.
        fileMenu(app, "Meeting Notes.txt")
        tapButton(app, "Rename")
        retype(need(app, "renameField"), "Team Notes.txt")
        tap(app, "dialogOK")
        XCTAssertTrue(findFile(app, "Team Notes.txt").exists)
        fileMenu(app, "Marketing Plan 2026.docx")
        tapButton(app, "Convert to PDF")
        converted(app, "Done — Marketing Plan 2026.pdf")
        tap(app, "backButton")
        tap(app, "nav-Home")

        // Scan a page and save it.
        tap(app, "homeScan")
        tap(app, "cameraShutter", timeout: 30)
        tap(app, "cropApply", timeout: 30)
        retype(need(app, "scanName"), "Kept scan")
        app.typeText("\n")
        tap(app, "scanSavePdf")
        expectToast(app, "Saved to Downloads: Kept scan.pdf")
        tap(app, "backButton")
        tap(app, "nav-Home")

        // Bookmark a page.
        openFromHome(app, "B2B Project Proposal.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 40), contains: "/ 3")
        slidePdf(app, toEnd: true, expect: "3 / 3")
        tap(app, "pdfBookmarkButton")
        XCTAssertTrue(el(app, "pdfBookmarked").soon(10))
        backHome(app)

        // The one setting: the language.
        tap(app, "nav-Settings")
        tap(app, "lang-fr")
        title(app, "Paramètres")
        snap(app, "saved-1-before-closing")

        // Close the app and start it again with what it has stored.
        app.terminate()
        app = relaunch()
        home(app)
        title(app, "Tous les documents")
        XCTAssertTrue(el(app, "docRow-Kept scan.pdf").soon(15), "the scan is still in the list")
        snap(app, "saved-2-home-after-restart")
        tap(app, "docRow-Kept scan.pdf")
        XCTAssertTrue(el(app, "pdfPages").soon(40), "the saved scan opens")
        backHome(app)
        tap(app, "docRow-Welcome — Read me first.docx")
        expectText(app, "Kept after restart.")
        snap(app, "saved-3-word-edit-after-restart")
        backHome(app)
        tap(app, "docRow-B2B Project Proposal.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 40), contains: "/ 3")
        slidePdf(app, toEnd: true, expect: "3 / 3")
        XCTAssertTrue(el(app, "pdfBookmarked").soon(15), "the bookmark of page 3 is still there")
        backHome(app)

        // Back to the system language, then the files.
        tap(app, "nav-Settings")
        XCTAssertEqual(need(app, "lang-fr").isSelected, true, "the language choice was stored")
        tap(app, "lang-system")
        title(app, "Settings")
        let converted = findFile(app, "Marketing Plan 2026.pdf")
        XCTAssertTrue(converted.label.contains("KB") || converted.label.contains("MB"), "the converted file has a size: \(converted.label)")
        XCTAssertTrue(findFile(app, "Team Notes.txt").exists, "the new name was stored")
        XCTAssertFalse(el(app, "deviceRow-Meeting Notes.txt").exists)
        snap(app, "saved-4-files-after-restart")

        // Delete, close, start again: it stays deleted.
        fileMenu(app, "Team Notes.txt")
        tapButton(app, "Delete")
        alertButton(app, "Delete")
        waitGone(el(app, "deviceRow-Team Notes.txt"))
        tap(app, "nav-Home")
        tap(app, "docMenu-Kept scan.pdf")
        tapButton(app, "Delete")
        waitGone(el(app, "docRow-Kept scan.pdf"))
        app.terminate()
        app = relaunch()
        home(app)
        title(app, "All Documents")
        XCTAssertFalse(el(app, "docRow-Kept scan.pdf").exists, "a deleted file stays deleted")
        XCTAssertTrue(el(app, "docRow-Welcome — Read me first.docx").exists, "nothing was seeded or wiped by the restart")
        tap(app, "nav-Files")
        need(app, "filesSearch").tap()
        app.typeText("Notes\n")
        XCTAssertTrue(el(app, "deviceEmpty").soon(15), "the deleted file is gone from the folder")
        snap(app, "saved-5-after-delete-and-restart")
    }
}
