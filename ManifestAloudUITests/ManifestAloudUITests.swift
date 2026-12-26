import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
/// The simulator has no usable microphone or speech recogniser: `-mockRecorder` writes a generated tone
/// and `-mockSpeech` feeds a fixed sentence. Real recording and real dictation need an iPhone.
/// Purchases are not made here: `-mockPlans` shows sample plans and `-forcePro` switches Pro on.
final class ManifestAloudUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(sample: Bool = false, denyMic: Bool = false, pro: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-mockRecorder", "-mockSpeech"]
            + (sample ? ["-sampleData"] : []) + (denyMic ? ["-denyMic"] : []) + (pro ? ["-forcePro"] : [])
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Any element with this identifier.
    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @discardableResult
    private func need(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = el(app, id)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "missing \(id)", file: file, line: line)
        return element
    }

    private func tap(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        need(app, id, file: file, line: line).tap()
    }

    private func waitLabel(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 15,
                           file: StaticString = #filePath, line: UInt = #line) {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: timeout), .completed,
                       "expected \"\(text)\" in \"\(element.exists ? element.label : "(missing)")\"", file: file, line: line)
    }

    private func waitGone(_ element: XCUIElement, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: timeout), .completed, "still on screen", file: file, line: line)
    }

    /// Seconds shown by a `m:ss` label.
    private func seconds(_ label: String) -> Int {
        let parts = label.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return -1 }
        return parts[0] * 60 + parts[1]
    }

    /// Waits until the recording timer shows at least this many seconds.
    private func waitTimer(_ app: XCUIApplication, atLeast wanted: Int, file: StaticString = #filePath, line: UInt = #line) {
        let timer = need(app, "recordTimer", file: file, line: line)
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if seconds(timer.label) >= wanted { return }
            usleep(200_000)
        }
        XCTFail("The timer stayed at \(timer.label)", file: file, line: line)
    }

    private func rows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "entryRow")
    }

    private func create(_ app: XCUIApplication, _ choice: String) {
        tap(app, "addButton")
        tap(app, "create-\(choice)")
    }

    private var today: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: Date())
    }

    // MARK: Home

    func testEmptyStatesAndFilters() {
        let app = launch()
        XCTAssertEqual(need(app, "emptyTitle", timeout: 40).label, "A quiet space for your affirmations")
        XCTAssertEqual(need(app, "emptyHint").label, "Tap + to record or write your first affirmation.")
        XCTAssertTrue(need(app, "homeHeader").label.contains("Manifest Aloud"))
        XCTAssertTrue(el(app, "tab-Home").isSelected)
        XCTAssertFalse(el(app, "proButton").exists, "No crown once Pro is on")
        snap(app, "01-home-empty")

        tap(app, "filter-Voice")
        waitLabel(el(app, "emptyTitle"), contains: "No voice notes yet")
        tap(app, "filter-Written")
        waitLabel(el(app, "emptyTitle"), contains: "Nothing written yet")
        tap(app, "filter-Dump")
        waitLabel(el(app, "emptyTitle"), contains: "A blank page")
        XCTAssertEqual(el(app, "emptyHint").label, "Write whatever's on your mind.")
        snap(app, "02-home-empty-dump")

        tap(app, "addButton")
        XCTAssertEqual(need(app, "create-voice").label, "Record voice, Speak an affirmation aloud")
        XCTAssertTrue(el(app, "create-written").exists)
        XCTAssertTrue(el(app, "create-dictate").exists)
        XCTAssertTrue(el(app, "create-dump").exists)
        snap(app, "03-create-sheet")
    }

    func testWriteEditDeleteAffirmation() {
        let app = launch()
        need(app, "emptyTitle", timeout: 40)
        create(app, "written")
        let save = need(app, "writeSave")
        XCTAssertFalse(save.isEnabled, "Nothing to save yet")
        XCTAssertEqual(need(app, "wordCount").label, "0 words")
        let title = need(app, "writeTitle")
        title.tap()
        title.typeText("Morning")
        let body = need(app, "writeBody")
        body.tap()
        body.typeText("I am calm and capable")
        waitLabel(el(app, "wordCount"), contains: "5 words")
        XCTAssertTrue(save.isEnabled)
        snap(app, "04-write")
        save.tap()

        let row = rows(app).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.label.contains("Morning"), row.label)
        XCTAssertTrue(row.label.contains("5 words"), row.label)
        XCTAssertTrue(row.label.contains(today), row.label)
        snap(app, "05-home-one-written")

        tap(app, "filter-Voice")
        waitGone(row)
        tap(app, "filter-Written")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertEqual(need(app, "detailName").label, "Morning")
        XCTAssertEqual(need(app, "detailText").label, "I am calm and capable")
        XCTAssertTrue(need(app, "detailMeta").label.contains("5 words"))
        snap(app, "06-written-detail")

        tap(app, "detailEdit")
        let editTitle = need(app, "writeTitle")
        XCTAssertEqual(editTitle.value as? String, "Morning")
        XCTAssertTrue(app.staticTexts["Edit"].exists)
        editTitle.tap()
        editTitle.typeText(" calm")
        snap(app, "07-edit")
        tap(app, "writeSave")
        waitLabel(need(app, "detailName"), contains: "Morning calm")

        tap(app, "detailDelete")
        XCTAssertEqual(need(app, "deleteDialogTitle").label, "Delete \"Morning calm\"?")
        snap(app, "08-delete-dialog")
        tap(app, "deleteKeep")
        waitGone(el(app, "deleteDialogTitle"))
        XCTAssertTrue(el(app, "detailName").exists, "Keep leaves the entry alone")
        tap(app, "detailDelete")
        tap(app, "deleteConfirm")
        waitLabel(need(app, "snackbar"), contains: "Deleted \"Morning calm\"")
        waitLabel(need(app, "emptyTitle"), contains: "Nothing written yet")
        snap(app, "09-deleted")
    }

    func testDumpGetsDateTitle() {
        let app = launch()
        need(app, "emptyTitle", timeout: 40)
        create(app, "dump")
        XCTAssertTrue(app.staticTexts["Dump"].waitForExistence(timeout: 20))
        XCTAssertFalse(el(app, "wordCount").exists, "A dump shows no word count")
        let body = need(app, "writeBody")
        body.tap()
        body.typeText("Too many tabs open in my head today")
        snap(app, "10-dump")
        tap(app, "writeSave")

        let row = rows(app).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.label.hasPrefix(today), "A blank title becomes today's date: \(row.label)")
        XCTAssertFalse(row.label.contains("words"), "Dumps show the date only: \(row.label)")
        tap(app, "filter-Dump")
        XCTAssertEqual(rows(app).count, 1)
        tap(app, "filter-Written")
        waitLabel(need(app, "emptyTitle"), contains: "Nothing written yet")
    }

    // MARK: Voice (mock recorder)

    func testRecordVoiceAndPlayer() {
        let app = launch()
        need(app, "emptyTitle", timeout: 40)
        create(app, "voice")
        XCTAssertEqual(need(app, "recordStatus").label, "Speak freely. No limit.")
        waitTimer(app, atLeast: 2)
        snap(app, "11-recording")
        tap(app, "recordPause")
        waitLabel(el(app, "recordStatus"), contains: "Paused")
        let frozen = el(app, "recordTimer").label
        sleep(2)
        XCTAssertEqual(el(app, "recordTimer").label, frozen, "The timer stands still while paused")
        snap(app, "12-recording-paused")
        tap(app, "recordPause")
        waitLabel(el(app, "recordStatus"), contains: "Speak freely")
        tap(app, "recordStop")

        XCTAssertEqual(need(app, "recordedTitle").label, "Recorded")
        XCTAssertGreaterThanOrEqual(seconds(need(app, "recordedLength").label), 2)
        let name = need(app, "recordingName")
        name.tap()
        name.typeText("My first recording")
        snap(app, "13-save-recording")
        // Return on the keyboard saves, as in the original.
        name.typeText("\n")

        let row = rows(app).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.label.contains("My first recording"), row.label)
        snap(app, "14-home-one-voice")
        row.tap()

        XCTAssertEqual(need(app, "detailName").label, "My first recording")
        XCTAssertEqual(need(app, "transcriptText").label, "No transcript yet.")
        XCTAssertFalse(need(app, "transcriptCopy").isEnabled, "Nothing to copy yet")
        let play = need(app, "playButton")
        XCTAssertTrue(play.isEnabled, "The saved file loads")
        XCTAssertFalse(el(app, "audioError").exists)
        snap(app, "15-voice-detail")
        play.tap()
        play.tap()

        let loop = need(app, "loopSwitch")
        XCTAssertEqual(loop.value as? String, "Off")
        loop.tap()
        XCTAssertEqual(loop.value as? String, "On")

        XCTAssertEqual(need(app, "sleepStatus").label, "Off")
        tap(app, "sleepRow")
        need(app, "sleep-60")
        snap(app, "16-sleep-sheet")
        tap(app, "sleep-5")
        waitLabel(el(app, "sleepStatus"), contains: "Stops in")
        snap(app, "17-sleep-running")
        tap(app, "sleepCancel")
        waitLabel(el(app, "sleepStatus"), contains: "Off")

        tap(app, "transcriptEdit")
        let field = need(app, "transcriptField")
        field.tap()
        field.typeText("I am calm")
        snap(app, "18-transcript-dialog")
        tap(app, "transcriptSave")
        waitLabel(el(app, "transcriptText"), contains: "I am calm")
        tap(app, "transcriptCopy")
        waitLabel(need(app, "snackbar"), contains: "Transcript copied")
        snap(app, "19-voice-detail-transcript")

        // The loop setting is saved with the entry.
        tap(app, "backButton")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertEqual(need(app, "loopSwitch").value as? String, "On")
        XCTAssertEqual(need(app, "transcriptText").label, "I am calm")

        tap(app, "detailDelete")
        tap(app, "deleteConfirm")
        waitLabel(need(app, "snackbar"), contains: "Deleted \"My first recording\"")
        need(app, "emptyTitle")
    }

    func testDiscardRecordingAndDefaultName() {
        let app = launch()
        need(app, "emptyTitle", timeout: 40)
        create(app, "voice")
        waitTimer(app, atLeast: 1)
        tap(app, "recordStop")
        need(app, "recordedTitle")
        tap(app, "recordingDiscard")
        need(app, "emptyTitle")
        XCTAssertEqual(rows(app).count, 0, "A discarded recording is not kept")

        create(app, "voice")
        waitTimer(app, atLeast: 1)
        tap(app, "recordStop")
        tap(app, "recordingSave")
        let row = rows(app).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.label.hasPrefix("Affirmation"), "A blank name becomes Affirmation: \(row.label)")

        // Leaving the recording screen with Back keeps nothing either.
        create(app, "voice")
        need(app, "recordTimer")
        tap(app, "backButton")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertEqual(rows(app).count, 1)
    }

    // MARK: Dictate (mock speech)

    func testDictateToWritten() {
        let app = launch()
        need(app, "emptyTitle", timeout: 40)
        create(app, "dictate")
        XCTAssertEqual(need(app, "dictateText").label, "Tap the mic and speak. Your words appear here.")
        XCTAssertEqual(need(app, "dictateHint").label, "Tap to start")
        snap(app, "20-dictate-idle")
        tap(app, "dictateButton")
        waitLabel(el(app, "dictateHint"), contains: "Tap to stop")
        waitLabel(el(app, "dictateText"), contains: "ready for today", timeout: 20)
        snap(app, "21-dictate-listening")
        tap(app, "dictateButton")

        let body = need(app, "writeBody")
        XCTAssertEqual(body.value as? String, "I am calm, focused and ready for today")
        XCTAssertEqual(need(app, "wordCount").label, "8 words")
        XCTAssertTrue(app.staticTexts["Write"].exists)
        snap(app, "22-dictated-text")
        tap(app, "writeSave")
        let row = rows(app).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.label.contains("Affirmation"), row.label)
        XCTAssertTrue(row.label.contains("8 words"), row.label)
    }

    // MARK: Affirmations tab

    func testAffirmationsLibraryAndReader() {
        let app = launch()
        need(app, "emptyTitle", timeout: 40)
        tap(app, "tab-Affirmations")
        XCTAssertEqual(need(app, "affirmationsTitle").label, "Affirmations")
        XCTAssertTrue(el(app, "tab-Affirmations").isSelected)
        need(app, "section-Money")
        XCTAssertEqual(need(app, "idea-Money-0").label, "Money flows to me easily, and I welcome it with open hands.")
        XCTAssertFalse(el(app, "addButton").exists, "Nothing can be created on this tab")
        snap(app, "23-affirmations")

        tap(app, "topic-Health")
        need(app, "section-Health")
        XCTAssertFalse(el(app, "section-Money").exists, "Only the chosen topic is listed")
        snap(app, "24-affirmations-health")
        tap(app, "idea-Health-1")

        XCTAssertEqual(need(app, "readingCategory").label, "Health")
        XCTAssertEqual(need(app, "readingText-1").label, "I am healing at my own pace, and that is enough.")
        let dots = need(app, "readingDots")
        XCTAssertEqual(dots.label, "2 of 10")
        snap(app, "25-reading")
        tap(app, "readingNext")
        waitLabel(dots, contains: "3 of 10")
        need(app, "readingText-2")
        app.swipeLeft()
        waitLabel(dots, contains: "4 of 10")
        tap(app, "readingPrevious")
        waitLabel(dots, contains: "3 of 10")
        tap(app, "readingBack")

        // The tab keeps its topic, also after a visit to Home.
        need(app, "section-Health")
        tap(app, "tab-Home")
        need(app, "emptyTitle")
        tap(app, "tab-Affirmations")
        need(app, "section-Health")
        XCTAssertFalse(el(app, "section-Money").exists)
        tap(app, "topic-All")
        need(app, "section-Money")
    }

    // MARK: Sample data

    func testSampleDataListActions() {
        let app = launch(sample: true)
        XCTAssertTrue(rows(app).firstMatch.waitForExistence(timeout: 40))
        XCTAssertEqual(rows(app).count, 5)
        XCTAssertTrue(rows(app).firstMatch.label.contains("Morning money affirmation"), "Newest first")
        XCTAssertTrue(rows(app).firstMatch.label.contains("0:12"))
        snap(app, "26-home-sample")

        tap(app, "filter-Voice")
        XCTAssertEqual(rows(app).count, 2)
        XCTAssertFalse(el(app, "entryEdit").exists, "Voice entries have no Edit button")
        tap(app, "filter-Written")
        XCTAssertEqual(rows(app).count, 2)
        tap(app, "filter-Dump")
        XCTAssertEqual(rows(app).count, 1)
        snap(app, "27-home-sample-dump")
        tap(app, "filter-All")
        XCTAssertEqual(rows(app).count, 5)

        // A sample voice entry opens with its transcript and length.
        rows(app).firstMatch.tap()
        XCTAssertEqual(need(app, "transcriptText").label, "Money flows to me easily, and I welcome it with open hands.")
        XCTAssertEqual(need(app, "totalLabel").label, "0:12")
        XCTAssertTrue(need(app, "transcriptCopy").isEnabled)
        snap(app, "28-sample-voice-detail")
        tap(app, "backButton")

        // Edit from the list.
        tap(app, "entryEdit")
        XCTAssertEqual(need(app, "writeTitle").value as? String, "I am becoming")
        let body = need(app, "writeBody")
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
        body.typeText(" Always")
        waitLabel(need(app, "wordCount"), contains: "11 words")
        tap(app, "writeSave")
        XCTAssertTrue(rows(app).firstMatch.waitForExistence(timeout: 20))
        let edited = rows(app).element(boundBy: 1)
        XCTAssertTrue(edited.label.contains("I am becoming"), edited.label)
        XCTAssertTrue(edited.label.contains("11 words"), edited.label)
        XCTAssertEqual(rows(app).count, 5, "Editing adds no entry")

        // Delete from the list.
        tap(app, "entryDelete")
        XCTAssertEqual(need(app, "deleteDialogTitle").label, "Delete \"Morning money affirmation\"?")
        tap(app, "deleteKeep")
        waitGone(el(app, "deleteDialogTitle"))
        XCTAssertEqual(rows(app).count, 5)
        tap(app, "entryDelete")
        tap(app, "deleteConfirm")
        waitLabel(need(app, "snackbar"), contains: "Deleted \"Morning money affirmation\"")
        XCTAssertEqual(rows(app).count, 4)
        snap(app, "29-home-after-delete")
    }

    // MARK: Free tier and paywall (sample plans, no purchase is made)

    func testFreeTierLocksAndPaywall() {
        let app = launch(sample: true, pro: false)
        XCTAssertTrue(rows(app).firstMatch.waitForExistence(timeout: 40))
        need(app, "proButton")
        snap(app, "32-home-free")

        // Dictate is Pro.
        tap(app, "addButton")
        XCTAssertTrue(need(app, "create-dictate").label.contains("Pro"), "Dictate is marked Pro")
        XCTAssertFalse(el(app, "create-voice").label.contains("Pro"), "Two recordings so far: a third is free")
        snap(app, "33-create-sheet-free")
        tap(app, "create-dictate")
        XCTAssertEqual(need(app, "paywallTitle").label, "Manifest Aloud Pro")
        snap(app, "34-paywall")
        XCTAssertTrue(need(app, "plan-manifestaloud_pro_weekly").label.contains("$4.99"))
        XCTAssertTrue(need(app, "plan-manifestaloud_pro_monthly").label.contains("$9.99"))
        XCTAssertTrue(need(app, "plan-manifestaloud_pro_yearly").label.contains("$29.99"))
        XCTAssertTrue(need(app, "plan-manifestaloud_lifetime").label.contains("$49.99"))
        XCTAssertEqual(el(app, "plan-manifestaloud_pro_weekly").value as? String, "Selected", "The trial plan is chosen first")
        XCTAssertEqual(el(app, "plan-manifestaloud_pro_yearly").value as? String, "Not selected")
        XCTAssertEqual(need(app, "paywallCTA").label, "Start Free Trial")
        XCTAssertTrue(need(app, "paywallTrialNote").label.contains("3-day free trial, then $4.99 per week"))
        tap(app, "plan-manifestaloud_pro_yearly")
        waitLabel(el(app, "paywallCTA"), contains: "Continue")
        XCTAssertEqual(el(app, "plan-manifestaloud_pro_yearly").value as? String, "Selected")
        snap(app, "34b-paywall-yearly")
        XCTAssertTrue(need(app, "paywallRestore").exists)
        for name in ["Terms of Use", "Privacy Policy"] {
            let link = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
            XCTAssertTrue(link.exists, name)
        }
        tap(app, "paywallClose")
        waitGone(el(app, "paywallTitle"))
        XCTAssertFalse(el(app, "dictateButton").exists, "Dictate did not open")

        // Loop and the sleep timer are Pro; playing is free.
        rows(app).firstMatch.tap()
        XCTAssertTrue(need(app, "playButton").isEnabled)
        tap(app, "loopSwitch")
        need(app, "paywallTitle")
        tap(app, "paywallClose")
        waitGone(el(app, "paywallTitle"))
        XCTAssertEqual(need(app, "loopSwitch").value as? String, "Off")
        tap(app, "sleepRow")
        need(app, "paywallTitle")
        tap(app, "paywallClose")
        waitGone(el(app, "paywallTitle"))
        XCTAssertEqual(need(app, "sleepStatus").label, "Off")
        snap(app, "35-voice-detail-free")
        tap(app, "backButton")

        // The third recording is free, the fourth asks for Pro.
        create(app, "voice")
        waitTimer(app, atLeast: 1)
        tap(app, "recordStop")
        tap(app, "recordingSave")
        XCTAssertTrue(rows(app).firstMatch.waitForExistence(timeout: 20))
        tap(app, "filter-Voice")
        XCTAssertEqual(rows(app).count, 3)
        tap(app, "addButton")
        XCTAssertTrue(need(app, "create-voice").label.contains("Pro"), "The fourth recording is Pro")
        tap(app, "create-voice")
        need(app, "paywallTitle")
        XCTAssertFalse(el(app, "recordTimer").exists)
        tap(app, "paywallClose")
        waitGone(el(app, "paywallTitle"))

        // Writing stays free.
        create(app, "written")
        need(app, "writeBody")
        tap(app, "backButton")
        need(app, "proButton")
    }

    // MARK: Microphone refused

    func testMicrophoneDenied() {
        let app = launch(denyMic: true)
        need(app, "emptyTitle", timeout: 40)
        create(app, "voice")
        XCTAssertEqual(need(app, "deniedTitle").label, "Microphone access is needed")
        XCTAssertEqual(need(app, "deniedAction").label, "Try again")
        XCTAssertTrue(app.staticTexts["Manifest Aloud records your voice only on this device. Enable microphone access to record."].exists)
        snap(app, "30-record-denied")
        tap(app, "deniedAction")
        need(app, "deniedTitle")
        tap(app, "deniedNotNow")
        need(app, "emptyTitle")

        create(app, "dictate")
        need(app, "deniedTitle")
        XCTAssertTrue(app.staticTexts["Dictation listens to your voice on this device to turn it into text. Enable microphone access to dictate."].exists)
        snap(app, "31-dictate-denied")
        tap(app, "backButton")
        need(app, "emptyTitle")
        XCTAssertEqual(rows(app).count, 0)
    }
}
