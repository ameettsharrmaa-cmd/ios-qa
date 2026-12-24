import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
final class ScanlyUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(pro: Bool = false, sample: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans"] + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : [])
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openFirstDoc(_ app: XCUIApplication) {
        let row = app.buttons["docRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 40))
        row.tap()
        XCTAssertTrue(app.buttons["pagesTool"].waitForExistence(timeout: 20))
    }

    /// The message goes away after 2.5 s, too short for a slow Mac. Undo stays, and a failed save shows an alert.
    private func added(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["undoButton"].waitForExistence(timeout: 20), "The last thing added can be undone")
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "It was saved")
    }

    func testEmptyLibrary() {
        let app = launch(sample: false)
        XCTAssertTrue(app.buttons["scanButton"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["No documents yet"].exists)
        snap(app, "01-library-empty")
    }

    func testLibraryAndViewer() {
        let app = launch()
        XCTAssertTrue(app.buttons["docRow"].firstMatch.waitForExistence(timeout: 40))
        XCTAssertEqual(app.buttons.matching(identifier: "docRow").count, 3)
        snap(app, "02-library")
        openFirstDoc(app)
        XCTAssertTrue(app.staticTexts["pageIndicator"].exists)
        snap(app, "03-viewer")
    }

    func testSearchFiltersTheGrid() {
        let app = launch()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 40))
        app.buttons["searchButton"].tap()
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("lease")
        let one = expectation(for: NSPredicate(format: "count == 1"),
                              evaluatedWith: app.buttons.matching(identifier: "docRow"))
        wait(for: [one], timeout: 20)
        snap(app, "14-search")
    }

    func testRenameAndDeleteFromTheGrid() {
        let app = launch()
        let menus = app.buttons.matching(identifier: "docMenu")
        XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: 40))
        menus.firstMatch.tap()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 20))
        app.buttons["Rename"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(" X9")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'X9'")).firstMatch.waitForExistence(timeout: 20))

        menus.firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.buttons["Delete"].tap()
        let confirm = app.buttons["Delete Scan"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 20), "Deleting must ask first")
        snap(app, "15-delete-confirm")
        confirm.tap()
        let two = expectation(for: NSPredicate(format: "count == 2"),
                              evaluatedWith: app.buttons.matching(identifier: "docRow"))
        wait(for: [two], timeout: 20)
    }

    func testPageStripJumpsToPage() {
        let app = launch()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Lease Agreement'")).firstMatch.tap()
        let second = app.buttons["strip-2"]
        XCTAssertTrue(second.waitForExistence(timeout: 20))
        second.tap()
        let onSecond = expectation(for: NSPredicate(format: "label == 'Page 2 of 2'"),
                                   evaluatedWith: app.staticTexts["pageIndicator"])
        wait(for: [onSecond], timeout: 20)
        snap(app, "16-page-strip")
    }

    func testAddTextAndPages() {
        let app = launch()
        // Lease Agreement has 2 pages.
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Lease Agreement'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["textTool"].waitForExistence(timeout: 20))
        app.buttons["textTool"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.typeText("Approved by J. Lee")
        app.alerts.buttons["Add"].tap()
        added(app)
        snap(app, "04-text-added")

        app.buttons["pagesTool"].tap()
        XCTAssertTrue(app.navigationBars["Pages (2)"].waitForExistence(timeout: 20))
        snap(app, "05-pages")
        app.buttons["Rotate page 2"].tap()
        app.buttons["Move page 2 earlier"].tap()
        app.buttons["Delete page 2"].tap()
        let confirm = app.buttons["Delete Page"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 20), "Deleting a page must ask first")
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Pages (1)"].waitForExistence(timeout: 20))
        app.buttons["Done"].tap()
    }

    func testProToolsAreLockedOnFree() {
        let app = launch()
        openFirstDoc(app)
        app.buttons["signTool"].tap()
        XCTAssertTrue(app.staticTexts["Scanly Pro"].waitForExistence(timeout: 20))
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-scanly_pro_\(id)"].exists, "missing \(id) plan")
        }
        XCTAssertTrue(app.buttons["plan-scanly_lifetime"].exists)
        snap(app, "06-paywall")
    }

    func testShareShowsSheet() {
        let app = launch()
        openFirstDoc(app)
        app.buttons["shareButton"].tap()
        let shown = app.otherElements["ActivityListView"].waitForExistence(timeout: 40)
            || app.buttons["Copy"].waitForExistence(timeout: 20) || app.cells["Copy"].exists
        XCTAssertTrue(shown, "Share sheet did not appear")
        snap(app, "07-share")
    }

    func testSignatureOCRCompressForPro() {
        let app = launch(pro: true)
        openFirstDoc(app)

        app.buttons["signTool"].tap()
        let canvas = app.descendants(matching: .any)["signatureCanvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.65)))
        snap(app, "08-signature-pad")
        app.buttons["placeSignatureButton"].tap()
        added(app)
        snap(app, "09-signed")

        app.buttons["ocrTool"].tap()
        let text = app.textViews["ocrText"]
        XCTAssertTrue(text.waitForExistence(timeout: 30), "OCR text did not appear")
        XCTAssertTrue((text.value as? String ?? "").uppercased().contains("RECEIPT")
                      || (text.value as? String ?? "").uppercased().contains("INVOICE")
                      || (text.value as? String ?? "").uppercased().contains("LEASE"), "Unexpected OCR: \(text.value ?? "")")
        snap(app, "10-ocr")
        app.buttons["Close"].tap()

        app.buttons["compressTool"].tap()
        XCTAssertTrue(app.buttons["compressAction"].waitForExistence(timeout: 20))
        app.buttons["compressAction"].tap()
        XCTAssertTrue(app.staticTexts["compressedSize"].waitForExistence(timeout: 20) || app.descendants(matching: .any)["compressedSize"].exists)
        snap(app, "11-compress")
        app.buttons["compressAction"].tap()
        XCTAssertTrue(app.buttons["compressAction"].waitForNonExistence(timeout: 20))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let copy = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "docRow", "(compressed)"))
        XCTAssertTrue(copy.firstMatch.waitForExistence(timeout: 20), "The compressed copy is in the library")
    }

    func testMergeForPro() {
        let app = launch(pro: true)
        XCTAssertTrue(app.buttons["mergeButton"].waitForExistence(timeout: 40))
        app.buttons["mergeButton"].tap()
        XCTAssertTrue(app.buttons["confirmMergeButton"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["confirmMergeButton"].isEnabled, "Merging needs two files")
        let rows = app.buttons.matching(identifier: "docRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        rows.element(boundBy: 0).tap()
        rows.element(boundBy: 1).tap()
        snap(app, "12-merge-select")
        app.buttons["confirmMergeButton"].tap()
        XCTAssertTrue(app.buttons["pagesTool"].waitForExistence(timeout: 20), "Merged document should open")
        snap(app, "13-merged")
    }
}
