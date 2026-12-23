import XCTest

/// The microphone and speech recognition are checked on an iPhone. Here `-mockRecorder` feeds a generated tone
/// through the real file pipeline and `-plainNotes` uses the rule-based notes.
final class VoxNoteUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(sample: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-mockRecorder", "-plainNotes"] + (sample ? ["-sampleData"] : [])
        app.launch()
        XCTAssertTrue(app.buttons["recordButton"].waitForExistence(timeout: 40))
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func open(_ title: String, in app: XCUIApplication) {
        app.buttons.matching(identifier: "recordingRow")
            .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["detailTitle"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["detailTitle"].label, title)
    }

    func testEmptyLibrary() {
        let app = launch(sample: false)
        XCTAssertTrue(app.staticTexts["No recordings yet"].exists)
        snap(app, "01-empty")
    }

    func testTranscriptAndPlayback() {
        let app = launch()
        XCTAssertEqual(app.buttons.matching(identifier: "recordingRow").count, 3)
        snap(app, "02-library")
        open("Team standup", in: app)
        XCTAssertGreaterThanOrEqual(app.buttons.matching(identifier: "transcriptLine").count, 3) // the list is lazy
        app.buttons["playButton"].tap()
        XCTAssertTrue(app.sliders["scrubber"].isEnabled)
        app.buttons.matching(identifier: "transcriptLine").element(boundBy: 1).tap()
        snap(app, "03-detail")
    }

    /// Transcripts saved before timed lines existed.
    func testPlainTranscript() {
        let app = launch()
        open("Lecture — Intro to Economics", in: app)
        XCTAssertTrue(app.staticTexts["transcriptText"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["transcribeAgainButton"].exists)
        app.buttons["playButton"].tap()
        XCTAssertTrue(app.sliders["scrubber"].isEnabled)
        snap(app, "03b-plain-transcript")
    }

    func testUntranscribedShowsQuota() {
        let app = launch()
        open("Grocery idea", in: app)
        XCTAssertTrue(app.buttons["transcribeButton"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["quotaLabel"].label, "3 of 3 free transcripts left")
        snap(app, "04-transcribe")
    }

    func testImportIsPro() {
        let app = launch()
        app.buttons["importButton"].tap()
        XCTAssertTrue(app.staticTexts["VoxNote Pro"].waitForExistence(timeout: 20))
        snap(app, "05-paywall")
    }

    func testRecordPauseResumeSave() {
        let app = launch(sample: false)
        app.buttons["recordButton"].tap()
        XCTAssertTrue(app.staticTexts["recordTimer"].waitForExistence(timeout: 20))
        let words = NSPredicate(format: "label CONTAINS 'testing the checkout'")
        expectation(for: words, evaluatedWith: app.staticTexts["liveText"])
        waitForExpectations(timeout: 40)
        snap(app, "06-recording")
        app.buttons["pauseButton"].tap()
        XCTAssertEqual(app.buttons["pauseButton"].label, "Resume")
        XCTAssertEqual(app.staticTexts["recordStatus"].label, "Paused")
        snap(app, "07-paused")
        app.buttons["pauseButton"].tap()
        XCTAssertEqual(app.buttons["pauseButton"].label, "Pause")
        app.buttons["stopButton"].tap()
        XCTAssertTrue(app.staticTexts["detailTitle"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.buttons["transcribeButton"].exists)
    }

    func testDiscardAsksFirst() {
        let app = launch(sample: false)
        app.buttons["recordButton"].tap()
        XCTAssertTrue(app.staticTexts["recordTimer"].waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "label MATCHES '0:0[3-9]|0:1[0-9]'"), evaluatedWith: app.staticTexts["recordTimer"])
        waitForExpectations(timeout: 40)
        app.buttons["cancelRecording"].tap()
        XCTAssertTrue(app.buttons["Discard"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Discard this recording?"].exists)
        snap(app, "08-discard")
    }

    func testSummaryAndTodos() {
        let app = launch()
        open("Team standup", in: app)
        app.buttons["detailTab-Summary"].tap()
        XCTAssertEqual(app.staticTexts["notesQuotaLabel"].label, "3 of 3 free summaries left")
        app.buttons["makeNotes"].tap()
        XCTAssertTrue(app.staticTexts["summaryText"].waitForExistence(timeout: 40))
        XCTAssertEqual(app.staticTexts["notesSource"].label, "Picked word for word from the transcript.")
        XCTAssertEqual(app.staticTexts["notesQuotaLabel"].label, "2 of 3 free summaries left")
        snap(app, "09-summary")

        app.buttons["detailTab-To-dos"].tap()
        XCTAssertEqual(app.staticTexts["todoCount"].label, "0 of 1 done")
        app.buttons["todoRow"].tap()
        XCTAssertEqual(app.staticTexts["todoCount"].label, "1 of 1 done")
        app.textFields["newTodoField"].tap()
        app.textFields["newTodoField"].typeText("Book the room\n")
        XCTAssertEqual(app.staticTexts["todoCount"].label, "1 of 2 done")
        snap(app, "10-todos")
    }

    func testFolders() {
        let app = launch()
        app.buttons["folderChip-Meetings"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "recordingRow").count, 1)
        snap(app, "11-folder-filter")

        app.buttons["tab-Folders"].tap()
        app.buttons["newFolderButton"].tap()
        let field = app.textFields["folderNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("Home\n")
        XCTAssertTrue(app.buttons["folder-Home"].waitForExistence(timeout: 20))
        snap(app, "12-folders")

        app.buttons["tab-Home"].tap()
        app.buttons["folderChip-All"].tap()
        app.buttons["Actions for Grocery idea"].tap()
        app.buttons["Move to folder"].tap()
        XCTAssertTrue(app.buttons["moveTo-Home"].waitForExistence(timeout: 20))
        snap(app, "13-move")
        app.buttons["moveTo-Home"].tap()

        app.buttons["tab-Folders"].tap()
        app.buttons["folder-Home"].tap()
        XCTAssertTrue(app.buttons["folderMenu"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons.matching(identifier: "recordingRow").count, 1)
        snap(app, "14-folder")
        app.buttons["folderMenu"].tap()
        app.buttons["Delete folder"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Its recordings are kept."].waitForExistence(timeout: 20))
        app.buttons["Delete folder"].firstMatch.tap()
        XCTAssertTrue(app.buttons["tab-Home"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["folder-Home"].exists)
        app.buttons["tab-Home"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "recordingRow").count, 3)
    }

    func testSearchAndSettings() {
        let app = launch()
        app.buttons["tab-Search"].tap()
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("demand\n")
        XCTAssertEqual(app.buttons.matching(identifier: "recordingRow").count, 1)
        snap(app, "15-search")
        app.buttons["tab-Settings"].tap()
        XCTAssertTrue(app.switches["liveTextToggle"].waitForExistence(timeout: 20))
        snap(app, "16-settings")
    }
}
