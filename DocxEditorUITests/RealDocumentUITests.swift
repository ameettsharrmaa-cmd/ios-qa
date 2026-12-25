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
        app.launchArguments += ["-resetData", "-mockPlans", "-uiTesting", "-forcePro"]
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

    private func openAndRead(_ name: String) throws {
        let app = try launch([name + ".docx"])
        let row = app.buttons["docRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "\(name) is not in the library")
        snap(app, "real \(name) 1 library")
        row.tap()
        let editor = app.textViews["editorText"]
        XCTAssertTrue(editor.waitForExistence(timeout: 20), "\(name) did not open")
        snap(app, "real \(name) 2 top")
        for part in 3...5 {
            editor.swipeUp()
            snap(app, "real \(name) \(part) scrolled")
        }
    }

    func testTenPeople() throws { try openAndRead("Ten people") }
    func testWorstColleges() throws { try openAndRead("Worst colleges") }
    func testCouponsTable() throws { try openAndRead("Coupons table") }
    func testNotesAndComments() throws { try openAndRead("Notes and comments") }
    func testHindi() throws { try openAndRead("Hindi sample") }

    /// Tap a table, change a cell, save, leave the document and open it again: the change is still there.
    func testEditTableCellAndReopen() throws {
        let app = try launch(["Table with notes.docx"])
        let row = app.buttons["docRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        let editor = app.textViews["editorText"]
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        snap(app, "real table 1 opened")
        func openTable() {
            editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 60)).tap()
        }
        openTable()
        let cell = app.descendants(matching: .any)["cell-1-0"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "tapping the table did not open its cells")
        cell.tap()
        cell.typeText(" QA")
        snap(app, "real table 2 editing")
        app.buttons["saveTable"].tap()
        XCTAssertTrue(app.buttons["saveTable"].waitForNonExistence(timeout: 10))
        let saved = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'Saved'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 15), "the change was not saved")
        snap(app, "real table 3 saved")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        openTable()
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        XCTAssertTrue((cell.value as? String ?? "").contains("QA"), "the change is gone after reopening: \(String(describing: cell.value))")
        snap(app, "real table 4 reopened")
    }

    /// The system's save screen opens and the file lands where the user chose.
    private func finishSaving(_ app: XCUIApplication, _ name: String) {
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30), "the save screen did not open")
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

    private func typeInOriginal(_ answer: String) throws -> (app: XCUIApplication, file: URL, before: Data) {
        let file = try outsideCopy("Quotes.docx")
        let before = try Data(contentsOf: file)
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-uiTesting", "-forcePro"]
        app.launchEnvironment["QA_FILES"] = file.path
        app.launchEnvironment["QA_LINK"] = "1"
        app.launch()
        let row = app.buttons["docRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        let editor = app.textViews["editorText"]
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        editor.tap()
        editor.typeText("QA ")
        let button = app.alerts.buttons[answer]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "the app did not ask about the original")
        XCTAssertEqual(try Data(contentsOf: file), before, "the original changed before the user agreed")
        snap(app, "original 1 question")
        button.tap()
        return (app, file, before)
    }

    func testOriginalIsUpdatedAfterConsent() throws {
        let opened = try typeInOriginal("Update Original")
        XCTAssertTrue(changes(opened.file, from: opened.before), "the original was not updated")
        opened.app.buttons["moreMenu"].tap()
        sleep(1)
        snap(opened.app, "original 2 menu")
    }

    func testOriginalStaysWhenDeclined() throws {
        let opened = try typeInOriginal("Don't Change It")
        opened.app.textViews["editorText"].typeText("again ")
        sleep(4)
        XCTAssertEqual(try Data(contentsOf: opened.file), opened.before, "the original changed although the user said no")
    }

    func testSaveToChosenPlace() throws {
        let app = try launch(["Quotes.docx"])
        let row = app.buttons["docRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertTrue(app.textViews["editorText"].waitForExistence(timeout: 20))
        app.buttons["exportButton"].tap()
        XCTAssertTrue(app.buttons["exportSaveButton"].waitForExistence(timeout: 10))
        app.buttons["exportSaveButton"].tap()
        finishSaving(app, "save to 1 place")
        XCTAssertTrue(app.descendants(matching: .any)["exportSaved"].firstMatch.waitForExistence(timeout: 15))
        snap(app, "save to 2 saved")
    }

    func testTypeInRealDocument() throws {
        let app = try launch(["Dogs article.docx"])
        let row = app.buttons["docRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        let editor = app.textViews["editorText"]
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        editor.tap()
        editor.typeText("QA typed this ")
        XCTAssertTrue((editor.value as? String ?? "").contains("QA typed this"))
        let saved = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'Saved'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 15), "the change was not saved")
        snap(app, "real Dogs article edited")
    }
}
