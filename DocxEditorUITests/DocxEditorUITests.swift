import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
final class DocxEditorUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(pro: Bool = false, sample: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-uiTesting"] + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : [])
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
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.textViews["editorText"].waitForExistence(timeout: 10))
    }

    /// Taps a control in the horizontally scrolling format toolbar, dragging the toolbar row until it is on-screen.
    private func tapToolbar(_ app: XCUIApplication, _ id: String) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "toolbar control \(id) missing")
        let width = app.windows.firstMatch.frame.width
        // Judge visibility from frames: `isHittable` can fail outright ("activation point invalid") while the
        // toolbar is still settling after a menu closes.
        func visible() -> Bool {
            guard button.exists else { return false }
            let f = button.frame
            return !f.isEmpty && f.minX >= 0 && f.maxX <= width
        }
        // Drag along the button's own row. Swiping the scroll view element itself is unreliable: its centre can
        // sit over the keyboard, so the swipe never reaches the toolbar.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let deadline = Date().addingTimeInterval(60)
        var drags = 0
        while !visible() && drags < 12 && Date() < deadline {
            let f = button.frame
            guard !f.isEmpty else { usleep(500_000); drags += 1; continue }
            let toLeft = f.maxX > width   // content must move left to bring the control in from the right
            let start = origin.withOffset(CGVector(dx: width * (toLeft ? 0.85 : 0.15), dy: f.midY))
            let end = origin.withOffset(CGVector(dx: width * (toLeft ? 0.15 : 0.85), dy: f.midY))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: XCUIGestureVelocity(600),
                        thenHoldForDuration: 0.1)
            usleep(500_000)
            drags += 1
        }
        XCTAssertTrue(visible(), "toolbar control \(id) is off-screen (frame \(button.frame), width \(width))")
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func openMenu(_ app: XCUIApplication, _ item: String) {
        let more = app.buttons["moreMenu"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "menu item \(item) missing")
        button.tap()
    }

    /// Opens the export sheet and taps a format tile.
    private func chooseExport(_ app: XCUIApplication, _ ext: String) {
        let export = app.buttons["exportButton"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        export.tap()
        let tile = app.buttons["export-\(ext)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "export tile \(ext) missing")
        tile.tap()
    }

    private func openTab(_ app: XCUIApplication, _ title: String) {
        let tab = app.buttons["tab-\(title)"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "tab \(title) missing")
        tab.tap()
    }

    private func assertDocRows(_ app: XCUIApplication, _ count: Int) {
        expectation(for: NSPredicate(format: "count == %d", count),
                    evaluatedWith: app.buttons.matching(identifier: "docRow"))
        waitForExpectations(timeout: 10)
    }

    private func assertPaywall(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Docx Editor Pro"].waitForExistence(timeout: 5), "paywall did not appear")
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-docxeditor_pro_\(id)"].exists, "missing \(id) plan")
        }
        XCTAssertTrue(app.buttons["plan-docxeditor_lifetime"].exists)
    }

    private func assertShareSheet(_ app: XCUIApplication) {
        let shown = app.otherElements["ActivityListView"].waitForExistence(timeout: 10)
            || app.buttons["Copy"].waitForExistence(timeout: 3) || app.cells["Copy"].exists
        XCTAssertTrue(shown, "Share sheet did not appear")
    }

    private func toastAppears(_ app: XCUIApplication, prefix: String) -> Bool {
        // Match on the label too, so a previous toast still on screen can't be mistaken for this one.
        let match = NSPredicate(format: "identifier == 'toast' AND label BEGINSWITH %@", prefix)
        return app.staticTexts.matching(match).firstMatch.waitForExistence(timeout: 15)
    }

    func testEmptyLibrary() {
        let app = launch(sample: false)
        XCTAssertTrue(app.buttons["newDocButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["No documents yet"].exists)
        XCTAssertTrue(app.buttons["openFileButton"].exists)
        XCTAssertTrue(app.buttons["blankTile"].exists)
        snap(app, "01-library-empty")
    }

    func testLibrarySearchAndSort() {
        let app = launch()
        XCTAssertTrue(app.buttons["docRow"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "docRow").count, 3)
        XCTAssertTrue(app.buttons["proBanner"].exists)
        snap(app, "02-library")

        let homeSearch = app.textFields["homeSearch"]
        homeSearch.tap()
        homeSearch.typeText("Kickoff")
        assertDocRows(app, 1)
        snap(app, "02b-home-search")
        app.buttons["Clear search"].tap()
        assertDocRows(app, 3)

        app.buttons["seeAllButton"].tap()
        XCTAssertTrue(app.buttons["sortMenu"].waitForExistence(timeout: 5))
        assertDocRows(app, 3)
        snap(app, "02c-files")
        app.buttons["sortMenu"].tap()
        let byName = app.buttons["Name"]
        XCTAssertTrue(byName.waitForExistence(timeout: 5))
        byName.tap()

        let search = app.textFields["filesSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Report")
        assertDocRows(app, 1)
        snap(app, "03-search")
    }

    func testCreateBlankDocumentAndFormat() {
        let app = launch(sample: false)
        app.buttons["newDocButton"].tap()
        let blank = app.buttons["template-blank"]
        XCTAssertTrue(blank.waitForExistence(timeout: 5))
        snap(app, "04-templates")
        blank.tap()

        let text = app.textViews["editorText"]
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.tap()
        tapToolbar(app, "boldButton")
        text.typeText("Quarterly plan ")
        tapToolbar(app, "boldButton")
        tapToolbar(app, "italicButton")
        text.typeText("draft for review")
        XCTAssertTrue((text.value as? String ?? "").contains("Quarterly plan draft"))
        snap(app, "05-editor-typing")

        tapToolbar(app, "headingMenu")
        let h1 = app.buttons["Heading 1"]
        XCTAssertTrue(h1.waitForExistence(timeout: 5))
        h1.tap()
        tapToolbar(app, "bulletButton")
        XCTAssertTrue((text.value as? String ?? "").contains("• "))
        snap(app, "06-editor-heading-list")

        app.buttons["moreMenu"].tap()
        app.buttons["Word Count"].tap()
        XCTAssertTrue(app.staticTexts["Words"].waitForExistence(timeout: 5))
        snap(app, "07-word-count")
        app.buttons["Done"].tap()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["docRow"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "docRow").count, 1)
    }

    func testFreeLimitShowsPaywall() {
        let app = launch()
        XCTAssertTrue(app.buttons["newDocButton"].waitForExistence(timeout: 10))
        app.buttons["newDocButton"].tap()
        assertPaywall(app)
        snap(app, "08-paywall")
        app.buttons["paywallClose"].tap()
    }

    func testProTemplateIsLockedOnFree() {
        let app = launch(sample: false)
        app.buttons["newDocButton"].tap()
        let resume = app.buttons["template-resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        resume.tap()
        assertPaywall(app)
    }

    func testFreeExportsAndLockedPDF() {
        let app = launch()
        openFirstDoc(app)
        snap(app, "09-editor-sample")

        chooseExport(app, "pdf")
        assertPaywall(app)
        app.buttons["paywallClose"].tap()

        let word = app.buttons["export-docx"]
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        word.tap()
        snap(app, "10a-export-sheet")
        app.buttons["exportShareButton"].tap()
        assertShareSheet(app)
        snap(app, "10-share-docx")
    }

    func testProFindReplaceTableAndPDF() {
        let app = launch(pro: true)
        openFirstDoc(app)

        openMenu(app, "Find & Replace")
        let find = app.textFields["findField"]
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.tap()
        find.typeText("quarter")
        let replace = app.textFields["replaceField"]
        replace.tap()
        replace.typeText("quarter")
        snap(app, "11-find-replace")
        app.buttons["replaceAllButton"].tap()
        XCTAssertTrue(toastAppears(app, prefix: "Replaced"), "no Replaced toast after Replace All")

        tapToolbar(app, "tableButton")
        XCTAssertTrue(app.buttons["insertTableConfirm"].waitForExistence(timeout: 5))
        snap(app, "12-insert-table")
        app.buttons["insertTableConfirm"].tap()
        XCTAssertTrue(toastAppears(app, prefix: "Table inserted"), "no Table inserted toast")
        snap(app, "13-table-inserted")

        chooseExport(app, "pdf")
        app.buttons["exportShareButton"].tap()
        assertShareSheet(app)
        snap(app, "14-share-pdf")
    }

    func testBlankTileAndTextColor() {
        let app = launch(sample: false)
        let blank = app.buttons["blankTile"]
        XCTAssertTrue(blank.waitForExistence(timeout: 10))
        blank.tap()
        let text = app.textViews["editorText"]
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.tap()
        tapToolbar(app, "color-Red")
        XCTAssertTrue(app.buttons["color-Red"].isSelected)
        text.typeText("Red words")
        XCTAssertTrue((text.value as? String ?? "").contains("Red words"))
        XCTAssertTrue(app.buttons["color-Red"].isSelected)
        snap(app, "16-text-color")

        // Tables stay locked on the free plan.
        tapToolbar(app, "tableButton")
        assertPaywall(app)
    }

    func testTemplatesTab() {
        let app = launch(sample: false)
        openTab(app, "Templates")
        XCTAssertTrue(app.buttons["template-blank"].waitForExistence(timeout: 5))
        snap(app, "17-templates-tab")
        app.buttons["category-career"].tap()
        XCTAssertTrue(app.buttons["template-resume"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["template-letter"].exists)
        XCTAssertFalse(app.buttons["template-report"].exists)
        app.buttons["template-resume"].tap()
        assertPaywall(app)
    }

    func testSettings() {
        let app = launch()
        openTab(app, "Settings")
        let status = app.buttons["proStatusCard"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settingsRestore"].exists)
        for title in ["Terms of Use", "Privacy Policy"] {
            let link = NSPredicate(format: "label BEGINSWITH %@", title)
            XCTAssertTrue(app.descendants(matching: .any).matching(link).firstMatch.exists, "\(title) missing")
        }
        snap(app, "18-settings")
        status.tap()
        assertPaywall(app)
    }

    func testRenameAndDeleteFromCardMenu() {
        let app = launch()
        openTab(app, "Files")
        let menu = app.buttons["docMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let rename = app.buttons["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.tap()
        XCTAssertTrue(app.alerts["Rename Document"].waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()

        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Delete \u{201C}")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "delete confirmation missing")
        snap(app, "19-delete-confirm")
        confirm.tap()
        assertDocRows(app, 2)
    }

    func testProTemplateOpens() {
        let app = launch(pro: true, sample: false)
        app.buttons["newDocButton"].tap()
        let report = app.buttons["template-report"]
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        report.tap()
        let text = app.textViews["editorText"]
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        XCTAssertTrue((text.value as? String ?? "").contains("Quarterly Performance Report"))
        snap(app, "15-report-template")
    }
}
