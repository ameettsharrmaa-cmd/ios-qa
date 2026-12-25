import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
/// Sample data (-sampleData): "Household Budget" and "Q1 Sales" (Region, Jan, Feb, Mar, Total for 4 regions).
final class SheetEditorUITests: XCTestCase {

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

    private func cell(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any)["cell-\(name)"]
    }

    /// Waits for a grid cell to show `expected`. Only on-screen cells are in the accessibility tree,
    /// so if the cell isn't there it is revealed through the name box first.
    private func assertValue(_ app: XCUIApplication, _ name: String, _ expected: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let element = cell(app, name)
        if !element.waitForExistence(timeout: 3) {
            goTo(app, name)
            _ = element.waitForExistence(timeout: 5)
        }
        let predicate = NSPredicate(format: "value == %@", expected)
        let exp = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let ok = XCTWaiter().wait(for: [exp], timeout: 6) == .completed
        let shown = element.exists ? String(describing: element.value) : "nothing (cell not found)"
        XCTAssertTrue(ok, "\(name) shows \(shown), expected \(expected)", file: file, line: line)
    }

    /// Opens the export sheet. iOS 26 can move toolbar buttons into an overflow button.
    private func openExport(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tapExportButton(app, file: file, line: line)
        XCTAssertTrue(app.buttons["export-xlsx"].waitForExistence(timeout: 5), "export sheet did not open", file: file, line: line)
    }

    private func tapExportButton(_ app: XCUIApplication, file: StaticString, line: UInt) {
        let direct = [app.buttons["exportMenu"], app.buttons["Export"], app.descendants(matching: .any)["exportMenu"]]
        for (i, candidate) in direct.enumerated() where candidate.waitForExistence(timeout: i == 0 ? 4 : 1) {
            if candidate.isHittable { candidate.tap(); return }
        }
        let overflow = app.navigationBars.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'more' OR identifier CONTAINS[c] 'overflow' OR label CONTAINS[c] 'overflow'")).firstMatch
        XCTAssertTrue(overflow.waitForExistence(timeout: 3), "no Export button and no overflow button", file: file, line: line)
        overflow.tap()
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Export' OR identifier == 'exportMenu'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3), "Export is not in the overflow menu", file: file, line: line)
        item.tap()
    }

    private func openWorkbook(_ app: XCUIApplication, _ name: String) {
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no card for \(name)")
        card.tap()
        XCTAssertTrue(app.textFields["formulaField"].waitForExistence(timeout: 6))
    }

    private func goTo(_ app: XCUIApplication, _ address: String) {
        let box = app.textFields["nameBox"]
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.tap()
        box.typeText(address + "\n")
    }

    /// Selects a cell, types into the formula bar and taps the Enter (checkmark) button.
    private func enter(_ app: XCUIApplication, _ address: String, _ text: String) {
        goTo(app, address)
        let field = app.textFields["formulaField"]
        field.tap()
        field.typeText(text)
        app.buttons["commitButton"].tap()
    }

    private func assertPaywall(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["XLS Sheets Pro"].waitForExistence(timeout: 6), "paywall did not appear")
    }

    // MARK: Tests

    func testEmptyLibrary() {
        let app = launch(sample: false)
        XCTAssertTrue(app.buttons["newBlankButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["No spreadsheets yet"].exists)
        XCTAssertTrue(app.buttons["templatesButton"].exists)
        XCTAssertTrue(app.buttons["importButton"].exists)
        snap(app, "01-library-empty")
    }

    func testLibraryAndEditor() {
        let app = launch()
        XCTAssertTrue(app.buttons["sheetCard"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "sheetCard").count, 2)
        XCTAssertTrue(app.descendants(matching: .any)["usageMeter"].exists)
        snap(app, "02-library")

        openWorkbook(app, "Q1 Sales")
        assertValue(app, "A2", "North")
        assertValue(app, "E2", "39750")
        assertValue(app, "E6", "145650")
        snap(app, "03-editor")

        openSheetTabs(app)
    }

    private func openSheetTabs(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["sheetTab-Q1"].exists)
        app.buttons["addSheetButton"].tap()
        XCTAssertTrue(app.buttons["sheetTab-Sheet2"].waitForExistence(timeout: 5))
        snap(app, "04-new-sheet")
        app.buttons["sheetTab-Q1"].tap()
        assertValue(app, "A1", "Region")
    }

    func testFormulasRecalculateAndShowErrors() {
        let app = launch()
        openWorkbook(app, "Q1 Sales")
        enter(app, "B8", "=SUM(B2:B5)")
        assertValue(app, "B8", "45900")
        enter(app, "B2", "20000")
        assertValue(app, "B6", "53900")
        enter(app, "B9", "=B8/0")
        assertValue(app, "B9", "#DIV/0!")
        enter(app, "C9", "=C9+1")
        assertValue(app, "C9", "#CYCLE!")
        enter(app, "D9", "=NOPE(1)")
        assertValue(app, "D9", "#NAME?")
        snap(app, "05-formulas")

        app.buttons["undoButton"].tap()
        app.buttons["undoButton"].tap()
        app.buttons["undoButton"].tap()
        app.buttons["undoButton"].tap()
        assertValue(app, "B2", "12000")
    }

    func testProFunctionOpensPaywallOnFree() {
        let app = launch()
        openWorkbook(app, "Q1 Sales")
        enter(app, "F2", "=IF(E2>40000,\"Big\",\"Small\")")
        assertPaywall(app)
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-sheeteditor_pro_\(id)"].exists, "missing \(id) plan")
        }
        XCTAssertTrue(app.buttons["plan-sheeteditor_lifetime"].exists)
        XCTAssertTrue(app.buttons["Restore"].exists)
        snap(app, "06-paywall")
    }

    func testProToolsAreLockedOnFree() {
        let app = launch()
        openWorkbook(app, "Q1 Sales")
        app.buttons["chartButton"].tap()
        assertPaywall(app)
        app.buttons["paywallClose"].tap()
        app.buttons["formatButton"].tap()
        assertPaywall(app)
        app.buttons["paywallClose"].tap()
        openExport(app)
        app.buttons["export-pdf"].tap()
        assertPaywall(app)
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["export-pdf"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["export-pdf"].isSelected, "PDF stays locked")
    }

    func testFreeLimitOfThreeSpreadsheets() {
        let app = launch()
        XCTAssertTrue(app.buttons["newBlankButton"].waitForExistence(timeout: 10))
        app.buttons["newBlankButton"].tap()
        XCTAssertTrue(app.textFields["formulaField"].waitForExistence(timeout: 6), "third spreadsheet opens")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["newBlankButton"].waitForExistence(timeout: 5))
        app.buttons["newBlankButton"].tap()
        assertPaywall(app)
        snap(app, "07-limit-paywall")
    }

    func testChartFormatSortAndFindForPro() {
        let app = launch(pro: true)
        openWorkbook(app, "Q1 Sales")

        goTo(app, "A1:D5")
        XCTAssertTrue(app.descendants(matching: .any)["selectionStats"].waitForExistence(timeout: 5))
        app.buttons["chartButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chartView"].waitForExistence(timeout: 6))
        snap(app, "08-chart-bar")
        app.segmentedControls["chartTypePicker"].buttons["Line"].tap()
        snap(app, "09-chart-line")
        app.segmentedControls["chartTypePicker"].buttons["Pie"].tap()
        snap(app, "10-chart-pie")
        app.buttons["Close"].tap()

        goTo(app, "A2:A5")
        app.buttons["formatButton"].tap()
        let bold = app.buttons["boldToggle"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        XCTAssertFalse(bold.isSelected)
        bold.tap()
        XCTAssertTrue(bold.isSelected, "bold is not on")
        let fill = app.buttons["fillColor-DCFCE7"]
        XCTAssertTrue(fill.waitForExistence(timeout: 3), "no light green fill swatch")
        if !fill.isHittable { app.buttons["fillColor-FFEDD5"].swipeLeft() }
        fill.tap()
        XCTAssertTrue(fill.isSelected, "fill colour was not applied")
        XCTAssertTrue(cell(app, "A2").exists, "the grid stays visible behind the tray")
        snap(app, "11-format")
        app.buttons["colorTarget-text"].tap()
        XCTAssertTrue(app.buttons["textColor-DC2626"].waitForExistence(timeout: 3))
        app.buttons["formatDone"].tap()
        XCTAssertFalse(bold.waitForExistence(timeout: 1), "format tray did not close")

        goTo(app, "A1:E5")
        app.buttons["sortButton"].tap()
        XCTAssertTrue(app.buttons["sortApply"].waitForExistence(timeout: 5))
        app.segmentedControls["sortOrder"].buttons["Descending"].tap()
        snap(app, "12-sort")
        app.buttons["sortApply"].tap()
        assertValue(app, "A2", "West")
        assertValue(app, "A5", "East")
        snap(app, "13-sorted")

        app.buttons["findButton"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("South")
        XCTAssertTrue(app.buttons["findResult"].firstMatch.waitForExistence(timeout: 5))
        snap(app, "14-find")
        app.buttons["findResult"].firstMatch.tap()
        XCTAssertTrue(app.textFields["formulaField"].waitForExistence(timeout: 5))
    }

    func testTemplatesForPro() {
        let app = launch(pro: true)
        XCTAssertTrue(app.buttons["templatesButton"].waitForExistence(timeout: 10))
        app.buttons["templatesButton"].tap()
        XCTAssertTrue(app.buttons["template-loan"].waitForExistence(timeout: 5))
        snap(app, "15-templates")
        app.buttons["template-loan"].tap()
        XCTAssertTrue(app.textFields["formulaField"].waitForExistence(timeout: 8))
        assertValue(app, "B4", "$489.15")
        snap(app, "16-loan-template")
    }

    func testRowsColumnsAndUndo() {
        let app = launch()
        openWorkbook(app, "Q1 Sales")
        goTo(app, "A1")
        app.buttons["rowsColsMenu"].tap()
        app.buttons["Insert Row Above"].tap()
        assertValue(app, "A2", "Region")
        assertValue(app, "E3", "39750")
        goTo(app, "A1")
        app.buttons["rowsColsMenu"].tap()
        app.buttons["Insert Column Left"].tap()
        assertValue(app, "B2", "Region")
        snap(app, "17-rows-columns")
        app.buttons["undoButton"].tap()
        app.buttons["undoButton"].tap()
        assertValue(app, "A1", "Region")
    }

    func testExportXLSXShowsShareSheet() {
        let app = launch()
        openWorkbook(app, "Household Budget")
        openExport(app)
        app.buttons["export-csv"].tap()
        XCTAssertTrue(app.buttons["export-csv"].isSelected)
        app.buttons["export-xlsx"].tap()
        XCTAssertTrue(app.buttons["export-xlsx"].isSelected)
        snap(app, "18-export")
        app.buttons["exportShareButton"].tap()
        let shown = app.otherElements["ActivityListView"].waitForExistence(timeout: 10)
            || app.buttons["Copy"].waitForExistence(timeout: 3) || app.cells["Copy"].exists
        XCTAssertTrue(shown, "Share sheet did not appear")
        snap(app, "18b-share")
    }

    func testChartsTabOpensChartForPro() {
        let app = launch(pro: true)
        XCTAssertTrue(app.buttons["tab-Charts"].waitForExistence(timeout: 10))
        app.buttons["tab-Charts"].tap()
        let sales = app.buttons.matching(NSPredicate(format: "identifier == 'chartCard' AND label CONTAINS 'Q1 Sales'")).firstMatch
        XCTAssertTrue(sales.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "chartCard").count, 2)
        snap(app, "20-charts-tab")
        sales.tap()
        XCTAssertTrue(app.descendants(matching: .any)["chartView"].waitForExistence(timeout: 10))
        snap(app, "21-chart-from-tab")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.textFields["formulaField"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["nameBox"].label.contains("A1:D5"), "the charted range is selected")
    }

    func testChartsAndTemplatesAreLockedOnFree() {
        let app = launch()
        XCTAssertTrue(app.buttons["tab-Charts"].waitForExistence(timeout: 10))
        app.buttons["tab-Charts"].tap()
        XCTAssertTrue(app.buttons["chartCard"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["chartCard"].firstMatch.tap()
        assertPaywall(app)
        app.buttons["paywallClose"].tap()
        app.buttons["tab-Templates"].tap()
        XCTAssertTrue(app.buttons["template-budget"].waitForExistence(timeout: 5))
        snap(app, "22-templates-free")
        app.buttons["template-budget"].tap()
        assertPaywall(app)
    }

    func testSettingsTab() {
        let app = launch()
        XCTAssertTrue(app.buttons["tab-Settings"].waitForExistence(timeout: 10))
        app.buttons["tab-Settings"].tap()
        XCTAssertTrue(app.buttons["settingsRestore"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["settingsTerms"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["settingsPrivacy"].exists)
        snap(app, "23-settings")
        app.buttons["proStatusCard"].tap()
        assertPaywall(app)
    }

    func testDeleteFromCardMenuAsksFirst() {
        let app = launch()
        XCTAssertTrue(app.buttons["sheetMenu"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["sheetMenu"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 4))
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Delete Spreadsheet"].waitForExistence(timeout: 4))
        app.buttons["Delete Spreadsheet"].tap()
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 1"),
                                            object: app.buttons.matching(identifier: "sheetCard"))
        XCTAssertEqual(XCTWaiter().wait(for: [one], timeout: 5), .completed)
        snap(app, "24-after-delete")
    }

    func testDarkModeEditor() {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-sampleData", "-forcePro",
                                "-AppleInterfaceStyle", "Dark"]
        app.launch()
        openWorkbook(app, "Household Budget")
        snap(app, "19-editor-dark")
    }
}
