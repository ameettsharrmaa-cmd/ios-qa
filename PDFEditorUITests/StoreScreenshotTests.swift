import XCTest

/// Takes the App Store screenshots: real screens of the app with its sample documents, Pro on,
/// and a sample signature. Run on a big iPhone (ci/qa.sh with a .qa-sim file).
final class StoreScreenshotTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true // one missing screen must not cost the others
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-forcePro", "-sampleData", "-sampleSignature"]
        app.launch()
        XCTAssertTrue(app.buttons["docCard"].firstMatch.waitForExistence(timeout: 15))
        _ = element(app, "usageCard").waitForNonExistence(timeout: 20) // Pro is applied a moment after launch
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

    private func open(_ app: XCUIApplication, _ name: String) {
        let card = shownCard(app, name)
        XCTAssertTrue(card.waitForExistence(timeout: 10), "missing \(name)")
        card.tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 8))
    }

    private func moreMenu(_ app: XCUIApplication, _ item: String) {
        app.buttons["moreMenu"].tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "missing menu item \(item)")
        button.tap()
    }

    private func drag(_ el: XCUIElement, from a: CGVector, to b: CGVector) {
        el.coordinate(withNormalizedOffset: a).press(forDuration: 0.05, thenDragTo: el.coordinate(withNormalizedOffset: b))
    }

    private func tapTool(_ app: XCUIApplication, _ id: String) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 40), "missing tool \(id)")
        let strip = app.scrollViews["toolStrip"]
        // Whether the whole button lies inside the strip. Frames are compared, because asking iOS whether a
        // button under the edge of the strip can be tapped fails the test outright.
        func inside() -> Bool {
            let frame = button.frame, room = strip.frame
            return frame.width > 1 && frame.minX >= room.minX - 1 && frame.maxX <= room.maxX + 1
        }
        var tries = 0
        Thread.sleep(forTimeInterval: 0.6)
        while strip.exists && !inside() && tries < 12 {
            // Drag by just the distance that is missing, slowly, and hold at the end: a quick drag makes the
            // strip fly past the button, back and forth for ever.
            let missing = button.frame.midX - strip.frame.midX
            let move = max(-150, min(150, missing))
            let middle = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let from = middle.withOffset(CGVector(dx: move / 2, dy: 0))
            let to = middle.withOffset(CGVector(dx: -move / 2, dy: 0))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
            Thread.sleep(forTimeInterval: 0.6)
            tries += 1
        }
        XCTAssertTrue(inside(), "\(id) is still off-screen")
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// Messages at the top fade after a few seconds; a screenshot looks calmer without them.
    private func settle() { Thread.sleep(forTimeInterval: 4.5) }

    func test1Home() {
        let app = launch()
        Thread.sleep(forTimeInterval: 1.5)
        snap(app, "store-1-home")
    }

    func test2Sign() {
        let app = launch()
        open(app, "Service Agreement")
        app.buttons["signButton"].tap()
        let placement = element(app, "signaturePlacement")
        XCTAssertTrue(placement.waitForExistence(timeout: 8))
        // It starts bottom right, on free space.
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "store-2-sign")
        app.buttons["placeSignatureButton"].tap()
        settle()
        snap(app, "store-3-signed")
    }

    func test3Form() {
        let app = launch()
        open(app, "Service Agreement")
        moreMenu(app, "Fill Form")
        let name = app.textFields["field-client_name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Jordan Lee")
        let date = app.textFields["field-start_date"]
        if date.exists {
            date.tap()
            date.typeText("January 5, 2027")
        }
        let agree = app.switches["field-agree_terms"]
        if agree.exists { agree.tap() }
        // Put the keyboard away so the whole form shows.
        if app.keyboards.count > 0 {
            let done = app.keyboards.buttons["Return"].exists ? app.keyboards.buttons["Return"] : app.keyboards.buttons["return"]
            if done.exists { done.tap() }
        }
        if app.keyboards.count > 0 { app.staticTexts["formProgress"].tap() }
        Thread.sleep(forTimeInterval: 1)
        snap(app, "store-4-form")
    }

    func test4Annotate() {
        let app = launch()
        open(app, "Invoice")
        let canvas = element(app, "drawingCanvas")

        tapTool(app, "tool-rectangle")
        XCTAssertTrue(canvas.waitForExistence(timeout: 3))
        drag(canvas, from: CGVector(dx: 0.585, dy: 0.53), to: CGVector(dx: 0.905, dy: 0.575)) // around "Total due"

        tapTool(app, "tool-text")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.665)).tap()
        let field = app.alerts.textFields.firstMatch
        if field.waitForExistence(timeout: 5) {
            field.typeText("Paid in full")
            app.alerts.buttons["Add"].tap()
        }

        tapTool(app, "tool-arrow")
        drag(canvas, from: CGVector(dx: 0.34, dy: 0.60), to: CGVector(dx: 0.57, dy: 0.555))

        tapTool(app, "tool-note")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.2)).tap()
        let note = app.alerts.textFields.firstMatch
        if note.waitForExistence(timeout: 5) {
            note.typeText("Check the tax rate")
            app.alerts.buttons["Add"].tap()
        }
        settle()
        snap(app, "store-5-annotate")
    }

    func test5Merge() {
        let app = launch()
        open(app, "Meeting Notes")
        moreMenu(app, "Merge PDFs")
        let rows = app.buttons.matching(identifier: "mergeRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        rows.element(boundBy: 0).tap()
        if rows.count > 1 { rows.element(boundBy: 1).tap() }
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "store-6-merge")
    }

    func test6CompressAndProtect() {
        let app = launch()
        open(app, "Service Agreement")
        moreMenu(app, "Compress")
        XCTAssertTrue(app.buttons["compressAction"].waitForExistence(timeout: 5))
        app.buttons["compressAction"].tap()
        _ = element(app, "compressedSize").waitForExistence(timeout: 20)
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "store-7-compress")
    }

    func test7Pages() {
        let app = launch()
        open(app, "Service Agreement")
        moreMenu(app, "Pages")
        XCTAssertTrue(app.navigationBars["Pages (2)"].waitForExistence(timeout: 5))
        app.buttons["addBlankPageButton"].tap()
        _ = app.navigationBars["Pages (3)"].waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "store-8-pages")
    }
}
