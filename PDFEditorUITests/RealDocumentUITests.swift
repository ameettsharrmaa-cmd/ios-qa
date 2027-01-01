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
        app.launchArguments += ["-resetData", "-forcePro", "-hangLog"]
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

    private func open(_ app: XCUIApplication, _ name: String) {
        let card = shownCard(app, name)
        XCTAssertTrue(card.waitForExistence(timeout: 30), "\(name) is not in the library")
        snap(app, "real \(name) 1 library")
        card.tap()
    }

    private func openAndRead(_ name: String) throws {
        let app = try launch([name + ".pdf"])
        open(app, name)
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 20), "\(name) did not open")
        sleep(1)
        snap(app, "real \(name) 2 page")
        app.buttons["moreMenu"].tap()
        let pages = app.buttons["Pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
        pages.tap()
        XCTAssertTrue(app.buttons["pageMenu-0"].waitForExistence(timeout: 20))
        sleep(1)
        snap(app, "real \(name) 3 pages")
    }

    func testRailwayNotice() throws { try openAndRead("Railway notice 99 pages") }
    func testHandbook() throws { try openAndRead("Trading handbook") }
    func testDatasheet() throws { try openAndRead("Product datasheet") }

    /// The system's save screen opens and the file lands where the user chose.
    private func finishSaving(_ app: XCUIApplication, _ name: String) {
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 150), "the save screen did not open")
        sleep(1)
        snap(app, name)
        save.tap()
        let replace = app.buttons["Replace"].firstMatch
        if replace.waitForExistence(timeout: 3) { replace.tap() }
    }

    /// A copy of the test file that stands for a document in someone's iCloud Drive.
    private func outsideCopy(_ name: String) throws -> URL {
        let file = name as NSString
        guard let source = Bundle(for: Self.self).url(forResource: file.deletingPathExtension, withExtension: file.pathExtension) else {
            throw XCTSkip("Real documents are only added on CI")
        }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("outside-" + name)
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    private func changes(_ file: URL, from before: Data) -> Bool {
        for _ in 0..<20 {
            if let now = try? Data(contentsOf: file), now != before { return true }
            usleep(500_000)
        }
        return false
    }

    func testOriginalIsUpdatedAfterConsent() throws {
        let file = try outsideCopy("Receipt photos.pdf")
        let before = try Data(contentsOf: file)
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-forcePro", "-hangLog"]
        app.launchEnvironment["QA_FILES"] = file.path
        app.launchEnvironment["QA_LINK"] = "1"
        app.launch()
        open(app, "outside")
        let text = app.buttons["tool-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 20))
        text.tap()
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45)).tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("QA")
        app.alerts.buttons["Add"].tap()
        let yes = app.alerts.buttons["Update Original"]
        XCTAssertTrue(yes.waitForExistence(timeout: 15), "the app did not ask about the original")
        XCTAssertEqual(try Data(contentsOf: file), before, "the original changed before the user agreed")
        snap(app, "original 1 question")
        yes.tap()
        XCTAssertTrue(changes(file, from: before), "the original was not updated")
    }

    /// "Don't Change It" leaves the file outside the app alone; the switch in the menu can change that later.
    func testOriginalStaysAndSwitchInTheMenu() throws {
        let file = try outsideCopy("Receipt photos.pdf")
        let before = try Data(contentsOf: file)
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-forcePro", "-hangLog"]
        app.launchEnvironment["QA_FILES"] = file.path
        app.launchEnvironment["QA_LINK"] = "1"
        app.launch()
        open(app, "outside")
        let text = app.buttons["tool-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 40))
        text.tap()
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45)).tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 40))
        field.typeText("QA")
        app.alerts.buttons["Add"].tap()
        let no = app.alerts.buttons["Don't Change It"]
        XCTAssertTrue(no.waitForExistence(timeout: 40), "the app did not ask about the original")
        no.tap()
        sleep(3)
        XCTAssertEqual(try Data(contentsOf: file), before, "the original changed although the user said no")
        app.buttons["moreMenu"].tap()
        let toggle = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Update Original File")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 40), "the menu has no switch for the original")
        toggle.tap()
        XCTAssertTrue(changes(file, from: before), "the switch did not update the original")
    }

    func testSaveToChosenPlace() throws {
        let app = try launch(["Receipt photos.pdf"])
        open(app, "Receipt photos")
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 20))
        app.buttons["moreMenu"].tap()
        let saveTo = app.buttons["Save to\u{2026}"]
        XCTAssertTrue(saveTo.waitForExistence(timeout: 5))
        snap(app, "save to 1 menu")
        saveTo.tap()
        finishSaving(app, "save to 2 place")
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 15))
    }

    func testLockedPDFAsksForPassword() throws {
        let app = try launch(["Locked.pdf"])
        open(app, "Locked")
        sleep(2)
        snap(app, "real Locked 2 opened")
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 10), "no password field for a locked PDF")
    }
}
