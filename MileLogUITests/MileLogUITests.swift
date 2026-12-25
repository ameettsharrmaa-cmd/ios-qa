import XCTest

final class MileLogUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(pro: Bool = false, sample: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans"] + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : [])
        app.launch()
        XCTAssertTrue(app.buttons["startDriveButton"].waitForExistence(timeout: 40))
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testAddTripByHand() {
        let app = launch()
        snap(app, "01-empty")
        app.buttons["addTripButton"].tap()
        let miles = app.textFields["milesField"]
        XCTAssertTrue(miles.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["saveTripButton"].isEnabled, "0 miles can't be saved")
        miles.tap()
        miles.typeText("25")
        XCTAssertTrue(app.buttons["saveTripButton"].isEnabled, "Save must work straight after typing miles")
        app.textFields["fromField"].tap()
        app.textFields["fromField"].typeText("Office")
        snap(app, "02-new-trip")
        app.buttons["saveTripButton"].tap()
        XCTAssertTrue(app.buttons["tripRow"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["25.0 mi"].exists)
        XCTAssertEqual(app.staticTexts["monthMiles"].label, "25.0 mi")
        snap(app, "03-trip-saved")
    }

    func testSampleSummaryAndEdit() {
        let app = launch(sample: true)
        XCTAssertNotEqual(app.staticTexts["monthValue"].label, "$0.00")
        snap(app, "04-home")
        app.buttons["tab-Reports"].tap()
        XCTAssertTrue(app.staticTexts["totalValue"].waitForExistence(timeout: 20))
        XCTAssertNotEqual(app.staticTexts["totalValue"].label, "$0.00")
        snap(app, "08-reports")
        app.buttons["tab-Trips"].tap()
        XCTAssertTrue(app.buttons["tripRow"].firstMatch.waitForExistence(timeout: 20))
        snap(app, "09-trips")
        app.buttons["tripRow"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Edit Trip"].waitForExistence(timeout: 20))
        snap(app, "05-edit")
    }

    func testExportIsPro() {
        let app = launch(sample: true)
        app.buttons["tab-Reports"].tap()
        XCTAssertTrue(app.buttons["exportButton"].waitForExistence(timeout: 20))
        app.buttons["exportButton"].tap()
        XCTAssertTrue(app.staticTexts["MileLog Pro"].waitForExistence(timeout: 20))
        snap(app, "06-paywall")
    }

    func testExportForPro() {
        let app = launch(pro: true, sample: true)
        app.buttons["tab-Reports"].tap()
        XCTAssertTrue(app.buttons["exportButton"].waitForExistence(timeout: 20))
        app.buttons["exportButton"].tap()
        let shown = app.otherElements["ActivityListView"].waitForExistence(timeout: 40) || app.cells["Copy"].exists
        XCTAssertTrue(shown, "Share sheet did not appear")
        snap(app, "07-export")
    }

    func testDeleteAsksFirst() {
        let app = launch()
        app.buttons["addTripButton"].tap()
        let miles = app.textFields["milesField"]
        XCTAssertTrue(miles.waitForExistence(timeout: 20))
        miles.tap()
        miles.typeText("7")
        app.buttons["saveTripButton"].tap()
        XCTAssertTrue(app.buttons["tripRow"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["tab-Trips"].tap()
        XCTAssertTrue(app.buttons["filter-All"].waitForExistence(timeout: 20))
        app.buttons["tripRow"].firstMatch.tap()
        XCTAssertTrue(app.buttons["deleteTripButton"].waitForExistence(timeout: 20))
        app.buttons["deleteTripButton"].tap()
        let confirm = app.buttons["Delete trip"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        snap(app, "10-delete")
        confirm.tap()
        XCTAssertTrue(app.buttons["tripRow"].firstMatch.waitForNonExistence(timeout: 20))
        snap(app, "11-trips-empty")
    }

    func testSettingsShowsRatesAndPlan() {
        let app = launch()
        app.buttons["tab-Settings"].tap()
        XCTAssertTrue(app.buttons["upgradeButton"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["restoreButton"].exists)
        snap(app, "12-settings")
    }

    func testDriveStartAndDiscard() {
        let app = launch()
        app.buttons["startDriveButton"].tap()
        // iOS asks only the first time on a simulator.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 20) { allow.tap() }
        XCTAssertTrue(app.buttons["endDriveButton"].waitForExistence(timeout: 40))
        snap(app, "13-active-drive")
        app.buttons["tab-Trips"].tap()
        XCTAssertTrue(app.buttons["driveStrip"].waitForExistence(timeout: 20))
        snap(app, "14-drive-strip")
        app.buttons["driveStrip"].tap()
        XCTAssertTrue(app.buttons["endDriveButton"].waitForExistence(timeout: 20))
        app.buttons["endDriveButton"].tap()
        XCTAssertTrue(app.navigationBars["New Trip"].waitForExistence(timeout: 20))
        app.buttons["Discard"].tap()
        let discard = app.buttons["Discard drive"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 20))
        discard.tap()
        XCTAssertTrue(app.buttons["startDriveButton"].waitForExistence(timeout: 20))
    }
}
