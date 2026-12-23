import XCTest

/// End-to-end QA on the simulator with screenshots. `-mockAPI` returns bundled results (no server in CI).
final class PlantIDUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(pro: Bool = false, sample: Bool = false, offline: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-mockAPI", "-resetData", "-mockPlans"] + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : [])
            + (offline ? ["-mockOffline"] : [])
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// Bottom bar tabs: Garden, Water, Light, Settings.
    private func tab(_ app: XCUIApplication, _ name: String) {
        let button = app.buttons["tab-\(name)"]
        XCTAssertTrue(button.waitForExistence(timeout: 20), "missing tab \(name)")
        button.tap()
    }

    /// Swipes the screen until the element can be tapped, then taps it.
    private func tapScrolling(_ app: XCUIApplication, _ el: XCUIElement) {
        XCTAssertTrue(el.waitForExistence(timeout: 20), "missing \(el)")
        var tries = 0
        while !el.isHittable && tries < 6 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(el.isHittable, "\(el) is still off-screen")
        el.tap()
    }

    private func waitForPaywall(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Plant ID Pro"].waitForExistence(timeout: 20), "paywall did not appear")
    }

    /// Sample photo -> confirm -> identify -> results.
    private func identify(_ app: XCUIApplication, snapPrefix: String? = nil) {
        tapScrolling(app, app.buttons["samplePhotoButton"])
        let identifyButton = app.buttons["identifyButton"]
        XCTAssertTrue(identifyButton.waitForExistence(timeout: 20))
        if let p = snapPrefix { snap(app, "\(p)-confirm") }
        tapScrolling(app, identifyButton)
    }

    private func waitForResults(_ app: XCUIApplication) {
        XCTAssertTrue(element(app, "topMatchName").waitForExistence(timeout: 40), "results did not appear")
    }

    // MARK: Identify

    func testIdentifyFlowShowsResults() {
        let app = launch()
        XCTAssertTrue(app.buttons["takePhotoButton"].waitForExistence(timeout: 40))
        XCTAssertTrue(element(app, "remainingText").exists)
        snap(app, "01-identify-home")

        tapScrolling(app, app.buttons["samplePhotoButton"])
        XCTAssertTrue(element(app, "organPicker").waitForExistence(timeout: 20))
        let leaf = app.buttons["Leaf"].firstMatch
        if leaf.exists { leaf.tap() }
        snap(app, "02-confirm-organ")
        tapScrolling(app, app.buttons["identifyButton"])

        waitForResults(app)
        XCTAssertEqual(element(app, "topMatchName").label, "Swiss cheese plant")
        XCTAssertTrue(element(app, "topMatchConfidence").label.contains("87%"))
        XCTAssertTrue(element(app, "toxicBadge").exists, "Monstera must show the pet warning")
        XCTAssertTrue(element(app, "lockedCareCard").exists, "care guide is Pro on the free plan")
        XCTAssertEqual(element(app, "confidenceWord").label, "Strong match")
        XCTAssertTrue(element(app, "safetyNote").exists, "every result warns against eating by photo match")
        snap(app, "03-results")

        // The runner-up is a weak match and must say so.
        tapScrolling(app, app.buttons.matching(identifier: "alternateRow").firstMatch)
        XCTAssertTrue(element(app, "lowConfidence").waitForExistence(timeout: 20))
        XCTAssertEqual(element(app, "confidenceWord").label, "Low confidence")
        snap(app, "03b-results-low-confidence")
    }

    func testAddToGardenFromResults() {
        let app = launch()
        identify(app)
        waitForResults(app)
        tapScrolling(app, app.buttons["addToGardenButton"])
        let name = app.textFields["nicknameField"]
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        name.tap()
        name.typeText("Monty")
        snap(app, "04-add-to-garden")
        app.buttons["savePlantButton"].tap()
        // The message goes away after 3 s, too short for a slow Mac: look at what stays.
        XCTAssertTrue(app.buttons["openGardenButton"].waitForExistence(timeout: 20))

        // The result now leads to the saved plant instead of adding it twice.
        XCTAssertFalse(app.buttons["addToGardenButton"].exists)
        tapScrolling(app, app.buttons["openGardenButton"])
        XCTAssertTrue(app.buttons["tab-Garden"].waitForExistence(timeout: 20))
        let rows = app.buttons.matching(identifier: "plantRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(rows.count, 1)
        snap(app, "05-garden-one")
    }

    func testDailyLimitShowsPaywall() {
        let app = launch()
        for _ in 0..<3 {
            identify(app)
            waitForResults(app)
            app.buttons["startOverButton"].tap()
        }
        XCTAssertTrue(element(app, "remainingText").waitForExistence(timeout: 20))
        XCTAssertTrue(element(app, "remainingText").label.hasPrefix("0 of 3"))
        identify(app)
        waitForPaywall(app)
        XCTAssertTrue(element(app, "paywallReason").waitForExistence(timeout: 20))
        for id in ["plantid_pro_weekly", "plantid_pro_monthly", "plantid_pro_yearly", "plantid_lifetime"] {
            XCTAssertTrue(app.buttons["plan-\(id)"].exists, "missing plan \(id)")
        }
        snap(app, "06-paywall-daily-limit")
    }

    func testCareCardForPro() {
        let app = launch(pro: true)
        XCTAssertFalse(element(app, "remainingText").exists)
        identify(app)
        waitForResults(app)
        let card = element(app, "careCard")
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        var tries = 0
        while !card.isHittable && tries < 4 { app.swipeUp(); tries += 1 }
        snap(app, "07-results-care-card")
    }

    func testOfflineKeepsPhotoAndDoesNotCount() {
        let app = launch(offline: true)
        identify(app)
        let message = element(app, "errorText")
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        XCTAssertTrue(message.label.contains("offline"))
        XCTAssertTrue(app.buttons["retryButton"].exists)
        snap(app, "16-identify-offline")
        tapScrolling(app, app.buttons["changePhotosButton"])
        XCTAssertTrue(app.buttons["identifyButton"].waitForExistence(timeout: 20))
        app.buttons["startOverButton"].tap()
        XCTAssertTrue(element(app, "remainingText").waitForExistence(timeout: 20))
        XCTAssertTrue(element(app, "remainingText").label.hasPrefix("3 of 3"))
    }

    // MARK: Garden

    func testEmptyGarden() {
        let app = launch()
        tab(app, "Garden")
        XCTAssertTrue(app.staticTexts["Your garden is empty"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["emptyAddButton"].exists)
        snap(app, "08-garden-empty")
    }

    func testGardenSamplesAndFreeLimit() {
        let app = launch(sample: true)
        tab(app, "Garden")
        let rows = app.buttons.matching(identifier: "plantRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(rows.count, 3)
        snap(app, "09-garden")
        tapScrolling(app, app.buttons["addPlantButton"])
        waitForPaywall(app)
        XCTAssertTrue(element(app, "paywallReason").exists)
        snap(app, "10-paywall-garden-limit")
    }

    func testPlantDetailFree() {
        let app = launch(sample: true)
        tab(app, "Garden")
        let rows = app.buttons.matching(identifier: "plantRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        rows.firstMatch.tap()
        let watered = app.buttons["wateredButton"]
        XCTAssertTrue(watered.waitForExistence(timeout: 20))
        watered.tap()
        // The message goes away after 3 s, too short for a slow Mac: look at what stays.
        XCTAssertTrue(app.staticTexts["Water in 7 days"].waitForExistence(timeout: 20))
        snap(app, "11-plant-detail")

        let toggle = app.switches["reminderToggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 20))
        var tries = 0
        while !toggle.isHittable && tries < 5 { app.swipeUp(); tries += 1 }
        // Tap the switch itself (right edge); tapping the row centre doesn't toggle on newer iOS.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        waitForPaywall(app)
    }

    func testPlantDetailProAndDelete() {
        let app = launch(pro: true, sample: true)
        tab(app, "Garden")
        let rows = app.buttons.matching(identifier: "plantRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        rows.firstMatch.tap()
        XCTAssertTrue(app.buttons["wateredButton"].waitForExistence(timeout: 20))
        snap(app, "12-plant-detail-pro")
        // The care card sits lower on the page; bring it on screen for the picture.
        let card = element(app, "careCard")
        var tries = 0
        while !card.isHittable && tries < 5 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(card.exists, "Pro sees the care guide")
        snap(app, "12b-plant-care-pro")

        app.buttons["deletePlantButton"].tap()
        let byID = app.buttons.matching(identifier: "confirmDeleteButton").firstMatch
        let inSheet = app.sheets.buttons.matching(NSPredicate(format: "label == 'Delete'")).firstMatch
        XCTAssertTrue(byID.waitForExistence(timeout: 20) || inSheet.waitForExistence(timeout: 2), "delete must be confirmed")
        (byID.exists ? byID : inSheet).tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(rows.count, 2)
    }

    func testWaterTab() {
        let app = launch(sample: true)
        tab(app, "Water")
        XCTAssertTrue(element(app, "waterWeek").waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["1 plant needs water"].exists)
        XCTAssertTrue(app.staticTexts["1 day late"].exists)
        snap(app, "17-water")
        tapScrolling(app, app.buttons.matching(identifier: "markWateredButton").firstMatch)
        XCTAssertTrue(app.staticTexts["Nobody is thirsty today"].waitForExistence(timeout: 20))
        tapScrolling(app, app.buttons["remindersUpsell"])
        waitForPaywall(app)
    }

    func testWaterTabEmpty() {
        let app = launch()
        tab(app, "Water")
        XCTAssertTrue(app.staticTexts["No plants to water"].waitForExistence(timeout: 20))
        snap(app, "18-water-empty")
        tapScrolling(app, app.buttons["waterAddButton"])
        XCTAssertTrue(app.textFields["speciesField"].waitForExistence(timeout: 20))
        snap(app, "18b-add-plant")
    }

    func testSettings() {
        let app = launch()
        tab(app, "Settings")
        XCTAssertTrue(app.buttons["settingsRestore"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Never eat or use a plant because of a photo match. Ask an expert."].exists)
        snap(app, "19-settings")
        app.buttons["settingsGoPro"].tap()
        waitForPaywall(app)
    }

    // MARK: Light meter and paywall

    func testLightMeterIsProOnly() {
        let app = launch()
        tab(app, "Light")
        let unlock = app.buttons["unlockLightButton"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 20))
        snap(app, "13-light-locked")
        tapScrolling(app, unlock)
        waitForPaywall(app)
    }

    func testLightMeterForPro() {
        let app = launch(pro: true)
        tab(app, "Light")
        let start = app.buttons["startMeterButton"]
        tapScrolling(app, start)
        // The simulator has no camera; a device shows a live estimate instead.
        let status = element(app, "lightStatusText")
        let level = element(app, "lightLevelText")
        XCTAssertTrue(status.waitForExistence(timeout: 20) || level.waitForExistence(timeout: 20))
        snap(app, "14-light-meter")
    }

    func testPaywallFromCrown() {
        let app = launch()
        let crown = app.buttons["crownButton"].firstMatch
        XCTAssertTrue(crown.waitForExistence(timeout: 40))
        crown.tap()
        waitForPaywall(app)
        XCTAssertTrue(app.buttons["plan-plantid_pro_yearly"].exists)
        XCTAssertTrue(app.buttons["Restore"].exists)
        snap(app, "15-paywall")
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["takePhotoButton"].waitForExistence(timeout: 20))
    }
}
