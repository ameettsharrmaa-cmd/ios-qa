import XCTest

/// Real documents inside the running app, and proof that work is saved on the phone.
/// `-realDocs` imports the real-format test files that CI puts into the app bundle (folder `RealDocs`) through
/// the code the Files picker uses. Without those files the two real-document tests are skipped.
final class RealAndSavedUITests: UITestBase {

    private func launchReal() throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-realDocs"] + UITestBase.mocks
        app.launch()
        home(app)
        tap(app, "nav-Files")
        if !el(app, "category-PDF").waitForExistence(timeout: 20) { XCTFail("My Files did not open") }
        // Nothing imported: the card of the empty folder is shown.
        if el(app, "allowAccess").waitForExistence(timeout: 5) { throw XCTSkip("Real documents are only added on CI") }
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

    // MARK: 12. Every real file kind in its viewer

    func testRealDocumentsOpenInTheirViewers() throws {
        let app = try launchReal()
        waitLabel(need(app, "category-DOCX"), contains: "12")
        snap(app, "real-files-list")

        // Word
        for (name, words) in [("Dogs article.docx", "enjoy walking with dogs"), ("Coupons table.docx", "Which size suits the kitchen"),
                              ("Hindi sample.docx", "अल्फा हेडिंग")] {
            openReal(app, name)
            title(app, name)
            expectText(app, words)
            snap(app, "real-word-\(name)")
            backHome(app)
        }

        // PDF: pages, search, bookmark, the long one, the one made of photos, the locked one.
        openReal(app, "Trading handbook.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 13")
        tap(app, "pdfSearchButton")
        typeInto(need(app, "pdfSearchField"), "chapter")
        tap(app, "pdfSearchGo")
        waitLabel(need(app, "pdfSearchStatus", timeout: 60), contains: "match(es) on")
        XCTAssertTrue(el(app, "pdfHit-1").waitForExistence(timeout: 20), "the word is on page 1")
        snap(app, "real-pdf-search")
        tap(app, "pdfSearchClose")
        tap(app, "pdfBookmarkButton")
        XCTAssertTrue(el(app, "pdfBookmarked").waitForExistence(timeout: 10))
        snap(app, "real-pdf")
        backHome(app)
        openReal(app, "Railway notice 99 pages.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 99")
        app.sliders["pdfPageSlider"].adjust(toNormalizedSliderPosition: 1)
        waitLabel(need(app, "pdfPageLabel"), contains: "99 / 99")
        snap(app, "real-pdf-99-pages")
        backHome(app)
        openReal(app, "Receipt photos.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 2")
        snap(app, "real-pdf-photos")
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
        snap(app, "real-excel")
        tap(app, "sheetTab-Summary")
        waitLabel(need(app, "cell-B4"), contains: "3/14/26")
        waitLabel(need(app, "cell-B5"), contains: "12.5%")
        snap(app, "real-excel-second-sheet")
        backHome(app)

        // PowerPoint
        openReal(app, "Workshop plan.pptx")
        waitLabel(need(app, "slideCounter", timeout: 60), contains: "Slide 1 of 6")
        waitLabel(need(app, "slideTitle"), contains: "Workshop plan, slide 1")
        expectText(app, "Finish the pine bench")
        snap(app, "real-powerpoint")
        tap(app, "pptxPresentButton")
        waitLabel(need(app, "slideShowCounter", timeout: 180), contains: "1 / 6")
        snap(app, "real-powerpoint-slide-show")
        tap(app, "slideShowExit")
        backHome(app)

        // Old Office files are shown as pages.
        for name in ["Old letter.doc", "Old budget.xls", "Old plan.ppt"] {
            openReal(app, name)
            title(app, name, timeout: 60)
            XCTAssertTrue(el(app, "pdfPages").waitForExistence(timeout: 180), "\(name) is shown as pages")
            XCTAssertFalse(el(app, "docError").exists, "\(name) did not open")
            snap(app, "real-old-\(name)")
            backHome(app)
        }

        // Text files
        for (name, words) in [("Workshop log.txt", "Workshop log for the spring season"), ("Windows note.txt", "Saved by Notepad"),
                              ("Price list.csv", "Oak shelf"), ("Semicolon list.csv", "Town 3"), ("Reading notes.md", "Chapter one")] {
            openReal(app, name)
            title(app, name)
            expectText(app, words)
            snap(app, "real-text-\(name)")
            backHome(app)
        }

        // Kinds the app does not open (RTF, web page, JSON) are not imported, so they are not in the list.
        tap(app, "nav-Files")
        app.swipeDown()
        typeInto(need(app, "filesSearch"), "Open letter")
        XCTAssertTrue(el(app, "deviceEmpty").waitForExistence(timeout: 15))
        waitLabel(need(app, "deviceEmpty"), contains: "No files match")
        snap(app, "real-not-claimed-kinds")
    }

    // MARK: 13. The app's features on real files

    func testRealDocumentsEditConvertAndTools() throws {
        let app = try launchReal()

        // Word: edit and save, then the reopened file shows the edit.
        fileMenu(app, "Dogs article.docx")
        tapButton(app, "Edit")
        title(app, "Dogs article.docx", id: "editorTitle")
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
        backHome(app)

        // Convert to PDF from the row menu: the new file is in the list with a size.
        fileMenu(app, "Quotes.docx")
        tapButton(app, "Convert to PDF")
        waitLabel(need(app, "convertDone", timeout: 180), contains: "Done — Quotes.pdf")
        tap(app, "backButton")
        let made = findFile(app, "Quotes.pdf")
        XCTAssertTrue(made.label.contains("KB") || made.label.contains("MB"), "Quotes.pdf has a size: \(made.label)")
        snap(app, "real-word-to-pdf")

        // The conversion tools.
        tools(app)
        tap(app, "tool-Excel → PDF")
        pick(app, "Workshop budget.xlsx")
        waitLabel(need(app, "convertDone", timeout: 180), contains: "Done — Workshop budget.pdf")
        tap(app, "backButton")
        tap(app, "tool-PPT → PDF")
        pick(app, "Workshop plan.pptx")
        waitLabel(need(app, "convertDone", timeout: 180), contains: "Done — Workshop plan.pdf")
        tap(app, "convertOpen")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 6")
        snap(app, "real-powerpoint-to-pdf")
        backHome(app)
        tools(app)
        tap(app, "tool-Word → PDF")
        pick(app, "Old letter.doc")
        waitLabel(need(app, "convertDone", timeout: 180), contains: "Done — Old letter.pdf")
        tap(app, "backButton")
        tap(app, "tool-PDF → Word")
        alertButton(app, "Choose a PDF")
        pick(app, "Product datasheet.pdf")
        waitLabel(need(app, "convertDone", timeout: 180), contains: "Done — Product datasheet.docx")
        tap(app, "convertOpen")
        title(app, "Product datasheet.docx")
        expectText(app, "folding")
        snap(app, "real-pdf-to-word")
        backHome(app)

        // A locked PDF cannot be converted: the app says why.
        tools(app)
        tap(app, "tool-PDF → Word")
        alertButton(app, "Choose a PDF")
        pick(app, "Locked.pdf")
        XCTAssertTrue(el(app, "convertFailed").waitForExistence(timeout: 60))
        waitLabel(need(app, "convertFailedMessage"), contains: "locked with a password")
        snap(app, "real-locked-conversion")
        tap(app, "convertBack")

        // Merge, split, compress.
        tap(app, "tool-Merge files")
        tap(app, "toolAddPdfs")
        pick(app, "Product datasheet.pdf")
        tap(app, "toolAddPdfs")
        pick(app, "Excel shortcuts.pdf")
        tap(app, "toolMerge")
        waitLabel(need(app, "toolNote", timeout: 120), contains: "Merged 2 files.")
        tap(app, "toolOpen")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 22")
        snap(app, "real-merged")
        backHome(app)
        tools(app)
        tap(app, "tool-Split PDF")
        tap(app, "toolPickPdf")
        pick(app, "Trading handbook.pdf")
        waitLabel(need(app, "toolSourceName", timeout: 30), contains: "(13 pages)")
        typeInto(need(app, "toolRanges"), "1-3")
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
        tap(app, "backButton")
        tap(app, "backButton")
        home(app)

        // Sign a real PDF.
        openReal(app, "Product datasheet.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 5")
        tap(app, "pdfSignButton")
        drawSignature(app)
        tap(app, "signatureDone")
        XCTAssertTrue(el(app, "placeSignature").waitForExistence(timeout: 30))
        tap(app, "placeConfirm")
        title(app, "signed_")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 5")
        snap(app, "real-signed-pdf")
        backHome(app)

        // Rename and delete real files.
        fileMenu(app, "Twenty books.docx")
        tapButton(app, "Rename")
        retype(app.alerts.textFields.firstMatch, "Books list.docx")
        alertButton(app, "Rename")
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
        XCTAssertTrue(app.alerts["PDF created"].waitForExistence(timeout: 120))
        alertButton(app, "Open")
        waitLabel(need(app, "pdfPageLabel", timeout: 60), contains: "/ 8")
        snap(app, "real-pictures-pdf")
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

        // Change and save a cell.
        tap(app, "docMenu-Monthly Budget.xlsx")
        tapButton(app, "Edit")
        tap(app, "cell-B3", timeout: 30)
        retype(need(app, "cellField"), "7")
        tap(app, "xlsxSave")
        expectToast(app, "Saved")
        tap(app, "backButton")
        backHome(app)

        // Rename a file and convert one.
        fileMenu(app, "Meeting Notes.txt")
        tapButton(app, "Rename")
        retype(app.alerts.textFields.firstMatch, "Team Notes.txt")
        alertButton(app, "Rename")
        XCTAssertTrue(findFile(app, "Team Notes.txt").exists)
        fileMenu(app, "Marketing Plan 2026.docx")
        tapButton(app, "Convert to PDF")
        waitLabel(need(app, "convertDone", timeout: 180), contains: "Done — Marketing Plan 2026.pdf")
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

        // Sign a PDF, bookmark a page.
        openFromHome(app, "Tenancy Contract.pdf")
        tap(app, "pdfSignButton", timeout: 40)
        drawSignature(app)
        tap(app, "signatureDone")
        tap(app, "placeConfirm", timeout: 30)
        title(app, "signed_")
        backHome(app)
        openFromHome(app, "B2B Project Proposal.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 40), contains: "/ 3")
        app.sliders["pdfPageSlider"].adjust(toNormalizedSliderPosition: 1)
        waitLabel(need(app, "pdfPageLabel"), contains: "3 / 3")
        tap(app, "pdfBookmarkButton")
        XCTAssertTrue(el(app, "pdfBookmarked").waitForExistence(timeout: 10))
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
        XCTAssertTrue(el(app, "docRow-Kept scan.pdf").waitForExistence(timeout: 15), "the scan is still in the list")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "docRow-signed_")).firstMatch.exists, "the signed PDF is still in the list")
        snap(app, "saved-2-home-after-restart")
        tap(app, "docRow-Kept scan.pdf")
        XCTAssertTrue(el(app, "pdfPages").waitForExistence(timeout: 40), "the saved scan opens")
        backHome(app)
        tap(app, "docRow-Welcome — Read me first.docx")
        expectText(app, "Kept after restart.")
        snap(app, "saved-3-word-edit-after-restart")
        backHome(app)
        tap(app, "docRow-Monthly Budget.xlsx")
        waitLabel(need(app, "cell-B3", timeout: 30), contains: "7")
        backHome(app)
        tap(app, "docRow-B2B Project Proposal.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 40), contains: "/ 3")
        app.sliders["pdfPageSlider"].adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(el(app, "pdfBookmarked").waitForExistence(timeout: 15), "the bookmark of page 3 is still there")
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
        app.swipeDown()
        typeInto(need(app, "filesSearch"), "Notes")
        XCTAssertTrue(el(app, "deviceEmpty").waitForExistence(timeout: 15), "the deleted file is gone from the folder")
        snap(app, "saved-5-after-delete-and-restart")
    }
}
