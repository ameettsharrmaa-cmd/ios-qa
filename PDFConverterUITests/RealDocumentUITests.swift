import XCTest

/// Opens documents people really made in the app and takes pictures of them. The files are added on CI only
/// (see RealDocs in the unit tests); without them these tests are skipped.
final class RealDocumentUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ files: [String]) throws -> XCUIApplication {
        let paths = files.compactMap { file -> String? in
            let name = file as NSString
            return Bundle(for: Self.self).path(forResource: name.deletingPathExtension, ofType: name.pathExtension)
        }
        guard paths.count == files.count else { throw XCTSkip("Real documents are only added on CI") }
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-forcePro"]
        app.launchEnvironment["QA_FILES"] = paths.joined(separator: "\n")
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        return element
    }

    private func convert(_ name: String, _ kind: String, message: String? = nil) throws {
        let app = try launch([name + ".pdf"])
        XCTAssertTrue(app.buttons["tile-photosToPDF"].waitForExistence(timeout: 20))
        reveal(app.buttons["tile-\(kind)"], in: app).tap()
        XCTAssertTrue(app.buttons["convertButton"].waitForExistence(timeout: 40))
        reveal(app.buttons["chooseRecentButton"], in: app).tap()
        let pick = app.buttons["recentPick"].firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 40))
        pick.tap()
        XCTAssertTrue(app.navigationBars["Recent PDFs"].waitForNonExistence(timeout: 40))
        snap(app, "real \(name) \(kind) 1 ready")
        reveal(app.buttons["convertButton"], in: app).tap()
        if let message {
            XCTAssertTrue(app.alerts[message].waitForExistence(timeout: 120), "\(name): no message")
            snap(app, "real \(name) \(kind) 2 message")
            return
        }
        XCTAssertTrue(app.staticTexts["resultTitle"].waitForExistence(timeout: 120), "\(name): no result")
        sleep(1)
        snap(app, "real \(name) \(kind) 2 result")
    }

    func testRailwayNoticeToWord() throws { try convert("Railway notice 99 pages", "pdfToWord") }
    func testHandbookToText() throws { try convert("Trading handbook", "pdfToText") }
    func testDatasheetToImages() throws { try convert("Product datasheet", "pdfToImages") }
    /// 17 pages of text in 140 KB: as images they would only get bigger, and the app must say so.
    func testExcelShortcutsCompress() throws { try convert("Excel shortcuts", "compressPDF", message: "Already compact") }
}
