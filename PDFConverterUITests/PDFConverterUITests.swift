import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
final class PDFConverterUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(pro: Bool = false, sample: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans"] + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : []) + extra
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Scrolls the current screen until the element is on screen and tappable.
    @discardableResult
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8) -> XCUIElement {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
        return element
    }

    /// The hero buttons scroll away with the page; bring them back.
    private func scrollToTop(_ app: XCUIApplication, until element: XCUIElement) {
        var swipes = 0
        while !element.isHittable && swipes < 8 {
            app.swipeDown()
            swipes += 1
        }
    }

    private func openTile(_ app: XCUIApplication, _ kind: String) {
        let tile = app.buttons["tile-\(kind)"]
        XCTAssertTrue(app.buttons["tile-photosToPDF"].waitForExistence(timeout: 40))
        reveal(tile, in: app).tap()
        XCTAssertTrue(app.buttons["convertButton"].waitForExistence(timeout: 20), "\(kind) screen did not open")
    }

    private func pickFirstRecentPDF(_ app: XCUIApplication) {
        reveal(app.buttons["chooseRecentButton"], in: app).tap()
        let pick = app.buttons["recentPick"].firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 20))
        pick.tap()
        XCTAssertTrue(app.descendants(matching: .any)["inputRow"].firstMatch.waitForExistence(timeout: 20))
        // Wait until the picker sheet has fully gone, or a following sheet (the paywall) can't be presented.
        XCTAssertTrue(app.navigationBars["Recent PDFs"].waitForNonExistence(timeout: 20))
    }

    private func convertAndWaitForResult(_ app: XCUIApplication, timeout: TimeInterval = 30) {
        reveal(app.buttons["convertButton"], in: app).tap()
        XCTAssertTrue(app.staticTexts["resultTitle"].waitForExistence(timeout: timeout), "result screen did not appear")
    }

    private func tapSwitch(_ element: XCUIElement) {
        // Tap the switch itself (right edge of the row), not the label.
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    // MARK: Home

    func testHomeEmpty() {
        let app = launch(sample: false)
        XCTAssertTrue(app.buttons["tile-photosToPDF"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["usageLabel"].exists)
        XCTAssertEqual(app.staticTexts["usageLabel"].label, "3 of 3 free conversions left today")
        snap(app, "01-home-empty")
        reveal(app.descendants(matching: .any)["recentEmpty"], in: app)
        XCTAssertTrue(app.staticTexts["No conversions yet"].exists)
        snap(app, "02-home-empty-bottom")
    }

    func testHomeHistoryAndResult() {
        let app = launch()
        XCTAssertTrue(app.buttons["tile-photosToPDF"].waitForExistence(timeout: 40))
        snap(app, "03-home")
        reveal(app.buttons["recentRow"].firstMatch, in: app)
        snap(app, "04-home-recent")

        scrollToTop(app, until: app.buttons["historyButton"])
        app.buttons["historyButton"].tap()
        let rows = app.buttons.matching(identifier: "historyRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(rows.count, 4)
        snap(app, "05-history")

        rows.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["resultTitle"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["resultTitle"].label, "Project Proposal")
        snap(app, "06-result")

        app.buttons["previewButton"].tap()
        sleep(2)
        snap(app, "07-quicklook")
    }

    func testConverterPanel() {
        let app = launch()
        let convert = app.buttons["panelConvertButton"]
        XCTAssertTrue(convert.waitForExistence(timeout: 40))
        XCTAssertEqual(convert.label, "Convert Photos to PDF")
        XCTAssertTrue(app.buttons["openAnyFileButton"].exists)

        app.buttons["panelSwap"].tap()
        XCTAssertEqual(convert.label, "Convert PDF to Photos")
        snap(app, "28-panel-swapped")
        app.buttons["panelSwap"].tap()
        XCTAssertEqual(convert.label, "Convert Photos to PDF")

        app.buttons["panelFrom"].tap()
        let excel = app.buttons["Excel"]
        XCTAssertTrue(excel.waitForExistence(timeout: 20))
        snap(app, "29-panel-formats")
        excel.tap()
        let changed = expectation(for: NSPredicate(format: "label == 'Convert Excel to PDF'"), evaluatedWith: convert)
        wait(for: [changed], timeout: 20)

        convert.tap()
        XCTAssertTrue(app.navigationBars["Documents to PDF"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["browseFilesButton"].exists)
        XCTAssertFalse(app.buttons["convertButton"].isEnabled)
        snap(app, "30-panel-opened")
    }

    func testEmptyHistory() {
        let app = launch(sample: false)
        XCTAssertTrue(app.buttons["historyButton"].waitForExistence(timeout: 40))
        app.buttons["historyButton"].tap()
        XCTAssertTrue(app.navigationBars["Recent"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["No conversions yet"].waitForExistence(timeout: 20))
        snap(app, "31-history-empty")
    }

    func testCrownOpensPaywall() {
        let app = launch()
        XCTAssertTrue(app.buttons["crownButton"].waitForExistence(timeout: 40))
        app.buttons["crownButton"].tap()
        XCTAssertTrue(app.staticTexts["PDF Converter Pro"].waitForExistence(timeout: 20))
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-pdfconverter_pro_\(id)"].exists, "missing \(id) plan")
        }
        XCTAssertTrue(app.buttons["plan-pdfconverter_lifetime"].exists)
        XCTAssertTrue(app.buttons["Restore"].exists)
        snap(app, "08-paywall")
        app.buttons["paywallClose"].tap()
    }

    // MARK: Free plan

    func testTextToPDFUsesDailyAllowance() {
        let app = launch()
        openTile(app, "textToPDF")
        let body = app.textViews["textBody"]
        XCTAssertTrue(body.waitForExistence(timeout: 20))
        body.tap()
        body.typeText("Shopping list: apples, bread, coffee.\nCall the dentist on Friday.")
        if app.buttons["keyboardDone"].exists { app.buttons["keyboardDone"].tap() }
        snap(app, "09-text-to-pdf")

        convertAndWaitForResult(app)
        XCTAssertTrue(app.staticTexts["resultNote"].label.contains("Text to PDF"))
        snap(app, "10-text-result")

        app.buttons["doneButton"].tap()
        XCTAssertTrue(app.staticTexts["usageLabel"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["usageLabel"].label, "2 of 3 free conversions left today")
    }

    func testDailyLimitShowsPaywall() {
        let app = launch(extra: ["-exhaustFreeLimit"])
        XCTAssertTrue(app.staticTexts["usageLabel"].waitForExistence(timeout: 40))
        XCTAssertEqual(app.staticTexts["usageLabel"].label, "0 of 3 free conversions left today")
        openTile(app, "pdfToText")
        pickFirstRecentPDF(app)
        reveal(app.buttons["convertButton"], in: app).tap()
        XCTAssertTrue(app.staticTexts["PDF Converter Pro"].waitForExistence(timeout: 20), "limit paywall did not appear")
        let reason = app.descendants(matching: .any)["paywallReason"].firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 20))
        XCTAssertTrue(reason.label.contains("used today"), reason.label)
        XCTAssertTrue(app.buttons["plan-pdfconverter_pro_yearly"].exists)
        XCTAssertFalse(app.staticTexts["resultTitle"].exists, "no conversion when the limit is used up")
        snap(app, "11-paywall-limit")
    }

    func testPDFToWordFromRecent() {
        let app = launch()
        openTile(app, "pdfToWord")
        snap(app, "12-pdf-to-word-empty")
        pickFirstRecentPDF(app)
        snap(app, "13-pdf-to-word-ready")
        convertAndWaitForResult(app)
        XCTAssertTrue(app.staticTexts["Project Proposal.docx"].waitForExistence(timeout: 20))
        snap(app, "14-word-result")
    }

    func testOCRAndBatchAreProOnFree() {
        let app = launch()
        openTile(app, "pdfToText")
        let ocr = app.switches["ocrToggle"]
        XCTAssertTrue(ocr.waitForExistence(timeout: 20))
        reveal(ocr, in: app)
        tapSwitch(ocr)
        XCTAssertTrue(app.staticTexts["PDF Converter Pro"].waitForExistence(timeout: 20), "OCR should open the paywall")
        app.buttons["paywallClose"].tap()

        let batch = reveal(app.switches["batchToggle"], in: app)
        tapSwitch(batch)
        XCTAssertTrue(app.staticTexts["PDF Converter Pro"].waitForExistence(timeout: 20), "Batch should open the paywall")
        app.buttons["paywallClose"].tap()
    }

    func testToPDFScreens() {
        let app = launch()
        openTile(app, "photosToPDF")
        XCTAssertTrue(app.buttons["choosePhotosButton"].exists)
        XCTAssertFalse(app.buttons["convertButton"].isEnabled, "nothing to convert yet")
        snap(app, "15-photos-to-pdf")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openTile(app, "fileToPDF")
        XCTAssertTrue(app.buttons["browseFilesButton"].exists)
        snap(app, "16-documents-to-pdf")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openTile(app, "webToPDF")
        let field = app.textFields["urlField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("example.com")
        XCTAssertTrue(app.buttons["convertButton"].isEnabled)
        snap(app, "17-web-to-pdf")
    }

    // MARK: Pro

    func testPDFToImagesForPro() {
        let app = launch(pro: true)
        XCTAssertTrue(app.staticTexts["PDF Converter Pro"].waitForExistence(timeout: 40), "Pro usage card")
        openTile(app, "pdfToImages")
        pickFirstRecentPDF(app)
        snap(app, "18-pdf-to-images")
        convertAndWaitForResult(app)
        let jpg = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '.jpg'")).firstMatch
        XCTAssertTrue(jpg.waitForExistence(timeout: 20))
        snap(app, "19-images-result")
    }

    func testLongImageForPro() {
        let app = launch(pro: true)
        openTile(app, "pdfToLongImage")
        pickFirstRecentPDF(app)
        convertAndWaitForResult(app)
        snap(app, "20-long-image-result")
    }

    func testMergeForPro() {
        let app = launch(pro: true)
        openTile(app, "mergePDF")
        reveal(app.buttons["chooseRecentButton"], in: app).tap()
        let picks = app.buttons.matching(identifier: "recentPick")
        XCTAssertTrue(picks.firstMatch.waitForExistence(timeout: 20))
        picks.element(boundBy: 0).tap()
        picks.element(boundBy: 1).tap()
        snap(app, "21-merge-pick")
        app.buttons["usePickedButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "inputRow").element(boundBy: 1).waitForExistence(timeout: 20))
        snap(app, "22-merge-ready")
        convertAndWaitForResult(app)
        XCTAssertTrue(app.staticTexts["resultNote"].label.contains("2 files"))
        snap(app, "23-merge-result")
    }

    func testCompressForPro() {
        let app = launch(pro: true)
        openTile(app, "compressPDF")
        // The photo PDF: a page of plain text can't be made smaller, and then nothing is saved.
        reveal(app.buttons["chooseRecentButton"], in: app).tap()
        let photos = app.buttons.matching(NSPredicate(format: "identifier == 'recentPick' AND label CONTAINS 'Weekend Trip'")).firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 20))
        photos.tap()
        XCTAssertTrue(app.navigationBars["Recent PDFs"].waitForNonExistence(timeout: 20))
        app.buttons["Smallest"].firstMatch.tap()
        snap(app, "24-compress")
        convertAndWaitForResult(app)
        XCTAssertTrue(app.staticTexts["resultNote"].label.contains("→"))
        snap(app, "25-compress-result")
    }

    // MARK: History management

    func testRenameAndDeleteFromHistory() {
        let app = launch()
        XCTAssertTrue(app.buttons["historyButton"].waitForExistence(timeout: 40))
        app.buttons["historyButton"].tap()
        let rows = app.buttons.matching(identifier: "historyRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))

        rows.firstMatch.swipeLeft()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 20))
        app.buttons["Rename"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        field.typeText("Client Proposal")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Client Proposal"].waitForExistence(timeout: 20))
        snap(app, "26-renamed")

        rows.firstMatch.swipeLeft()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.buttons["Delete"].firstMatch.tap()
        // The confirmation button has its own identifier; the swipe action is also labelled "Delete".
        // Prefer that identifier; fall back to the dialog (action sheet) scope if SwiftUI doesn't forward it.
        let byID = app.buttons.matching(identifier: "confirmDeleteButton").firstMatch
        let inSheet = app.sheets.buttons.matching(NSPredicate(format: "label == 'Delete'")).firstMatch
        let shown = byID.waitForExistence(timeout: 20) || inSheet.waitForExistence(timeout: 2)
        XCTAssertTrue(shown, "delete must be confirmed")
        let confirm = byID.exists ? byID : inSheet
        snap(app, "27-confirm-delete")
        confirm.tap()
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 20))
        XCTAssertEqual(rows.count, 3)
    }
}
