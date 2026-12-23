import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
final class ResumeAceUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Clean data, sample paywall plans (no App Store products yet), deterministic writer.
    private func launch(pro: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-forceSmartWriter"] + (pro ? ["-forcePro"] : [])
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openExample(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["exampleButton"].waitForExistence(timeout: 40))
        app.buttons["exampleButton"].tap()
        XCTAssertTrue(app.textFields["fullNameField"].waitForExistence(timeout: 20))
    }

    /// Opens a section of the editor from the step bar.
    private func openStep(_ app: XCUIApplication, _ name: String) {
        let step = app.buttons["step-\(name)"]
        XCTAssertTrue(step.waitForExistence(timeout: 20))
        step.tap()
        XCTAssertTrue(step.isSelected, "\(name) should be the open step")
    }

    private func back(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    private func completeness(_ app: XCUIApplication) -> String {
        let ring = app.descendants(matching: .any)["completeness"].firstMatch
        XCTAssertTrue(ring.waitForExistence(timeout: 20))
        return ring.label
    }

    func testHomeEmptyState() {
        let app = launch()
        XCTAssertTrue(app.buttons["newResumeButton"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["No resumes yet"].exists)
        XCTAssertFalse(app.buttons["coverLetterButton"].isEnabled, "Cover letter needs a resume first")
        snap(app, "01-home-empty")
    }

    func testExampleResumeEditorAndSmartSummary() {
        let app = launch()
        openExample(app)
        XCTAssertEqual(app.textFields["fullNameField"].value as? String, "Jordan Lee")
        snap(app, "02-editor")

        openStep(app, "summary")
        app.buttons["aiSummaryButton"].tap()
        let summary = app.textViews["summaryEditor"]
        let filled = NSPredicate(format: "value BEGINSWITH 'Product Designer with'")
        expectation(for: filled, evaluatedWith: summary)
        waitForExpectations(timeout: 40)
        snap(app, "03-editor-summary-written")
    }

    func testImproveBullets() {
        let app = launch()
        openExample(app)
        openStep(app, "experience")
        XCTAssertTrue(app.buttons["experienceRow"].firstMatch.waitForExistence(timeout: 20))
        snap(app, "17-step-experience")
        app.buttons["experienceRow"].firstMatch.tap()
        XCTAssertTrue(app.buttons["improveBulletsButton"].waitForExistence(timeout: 20))
        snap(app, "04-experience-before")
        app.buttons["improveBulletsButton"].tap()
        let improved = app.descendants(matching: .any).matching(NSPredicate(format: "value BEGINSWITH 'Redesigned the patient'")).firstMatch
        XCTAssertTrue(improved.waitForExistence(timeout: 40), "'responsible for redesigning …' should become 'Redesigned …'")
        snap(app, "05-experience-after")
    }

    func testPreviewExportAndTemplateLock() {
        let app = launch()
        openExample(app)
        app.buttons["previewButton"].tap()
        XCTAssertTrue(app.buttons["exportPDFButton"].waitForExistence(timeout: 20))
        snap(app, "06-preview-classic")

        // Pro template on the free plan → paywall.
        XCTAssertTrue(app.buttons["template-classic"].isSelected)
        app.buttons["template-modern"].tap()
        XCTAssertTrue(app.staticTexts["ResumeAce Pro"].waitForExistence(timeout: 20))
        snap(app, "07-paywall-from-template")
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["template-classic"].isSelected, "A locked template must not be applied")

        app.buttons["exportPDFButton"].tap()
        // The iOS share sheet shows the PDF.
        let share = app.otherElements["ActivityListView"].firstMatch
        let anyShare = share.waitForExistence(timeout: 40) || app.navigationBars["UIActivityContentView"].exists
            || app.buttons["Copy"].waitForExistence(timeout: 20) || app.cells["Copy"].exists
        XCTAssertTrue(anyShare, "Share sheet with the PDF did not appear")
        snap(app, "08-share-pdf")
    }

    func testCoverLetter() {
        let app = launch()
        openExample(app)
        back(app)
        XCTAssertTrue(app.buttons["coverLetterButton"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["coverLetterButton"].isEnabled)
        app.buttons["coverLetterButton"].tap()

        let company = app.textFields["clCompanyField"]
        XCTAssertTrue(company.waitForExistence(timeout: 20))
        company.tap(); company.typeText("Acme")
        let role = app.textFields["clRoleField"]
        role.tap(); role.typeText("Lead Designer")
        let jd = app.descendants(matching: .any)["clJobField"].firstMatch
        jd.tap(); jd.typeText("Looking for Figma and accessibility expertise.")
        snap(app, "09-cover-letter-form")
        app.buttons["generateLetterButton"].tap()

        let letter = app.textViews["letterEditor"]
        XCTAssertTrue(letter.waitForExistence(timeout: 40))
        let text = letter.value as? String ?? ""
        XCTAssertTrue(text.contains("Lead Designer role at Acme"), text)
        XCTAssertTrue(text.contains("Figma"), text)
        snap(app, "10-cover-letter-result")

        // The letter isn't stored, so closing asks first.
        app.buttons["Close"].firstMatch.tap()
        let alert = app.alerts["Close without this letter?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        alert.buttons["Stay"].tap()
        XCTAssertTrue(letter.exists)
    }

    func testFreeLimitsShowPaywall() {
        let app = launch()
        openExample(app)
        back(app)
        XCTAssertTrue(app.buttons["editResumeButton"].waitForExistence(timeout: 20))
        snap(app, "11-home-with-resume")
        // Second resume on the free plan → paywall.
        app.buttons["newResumeButton"].tap()
        XCTAssertTrue(app.staticTexts["ResumeAce Pro"].waitForExistence(timeout: 20))
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-resumeace_pro_\(id)"].exists, "missing \(id) plan")
        }
        XCTAssertTrue(app.buttons["plan-resumeace_lifetime"].exists)
        XCTAssertEqual(app.buttons["paywallCTA"].label, "Start Free Trial")
        snap(app, "12-paywall")
    }

    func testAIRewritesRunOutForFreeUsers() {
        let app = launch()
        openExample(app)
        openStep(app, "summary")
        // 3 free rewrites, the 4th opens the paywall. Undo brings the empty summary back, but not the free use.
        for _ in 0..<3 {
            app.buttons["aiSummaryButton"].tap()
            let undo = app.buttons["undoRewriteButton"]
            XCTAssertTrue(undo.waitForExistence(timeout: 20))
            undo.tap()
            XCTAssertTrue(undo.waitForNonExistence(timeout: 20))
        }
        app.buttons["aiSummaryButton"].tap()
        XCTAssertTrue(app.staticTexts["ResumeAce Pro"].waitForExistence(timeout: 20))
        snap(app, "13-paywall-ai-limit")
    }

    func testProTemplates() {
        let app = launch(pro: true)
        openExample(app)
        openStep(app, "summary")
        app.buttons["aiSummaryButton"].tap()
        sleep(1)
        app.buttons["previewButton"].tap()
        XCTAssertTrue(app.buttons["template-modern"].waitForExistence(timeout: 20))
        app.buttons["template-modern"].tap()
        sleep(1)
        XCTAssertTrue(app.buttons["template-modern"].isSelected)
        XCTAssertFalse(app.staticTexts["ResumeAce Pro"].exists, "Pro users should not see the paywall")
        snap(app, "14-preview-modern")
        app.buttons["template-minimal"].tap()
        sleep(1)
        XCTAssertTrue(app.buttons["template-minimal"].isSelected)
        snap(app, "15-preview-minimal")
        app.buttons["template-classic"].tap()
        sleep(1)
        snap(app, "16-preview-classic-with-summary")
    }

    func testGuidedStepsAndHomeProgress() {
        let app = launch()
        XCTAssertTrue(app.buttons["newResumeButton"].waitForExistence(timeout: 40))
        app.buttons["newResumeButton"].tap()
        let name = app.textFields["fullNameField"]
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        name.tap(); name.typeText("Sam Rivera")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'Add your job title'")).firstMatch.waitForExistence(timeout: 20))
        snap(app, "18-step-contact")

        let next = app.buttons["nextStepButton"]
        for (step, shot) in [("experience", "19-step-experience-empty"), ("education", "20-step-education"),
                             ("skills", "21-step-skills")] {
            next.tap()
            XCTAssertTrue(app.buttons["step-\(step)"].isSelected)
            snap(app, shot)
        }
        let skills = app.descendants(matching: .any)["skillsField"].firstMatch
        skills.tap(); skills.typeText("Figma, SQL")
        XCTAssertEqual(app.buttons["step-skills"].label, "Skills, done")
        next.tap()
        XCTAssertTrue(app.buttons["step-summary"].isSelected)
        snap(app, "22-step-summary")

        back(app)
        XCTAssertEqual(completeness(app), "1 of 5 sections complete")
        snap(app, "23-home-in-progress")
        // The next step card opens the first unfinished section.
        app.buttons["nextStepCard"].tap()
        XCTAssertTrue(app.buttons["step-contact"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["step-contact"].isSelected)
        XCTAssertEqual(app.textFields["fullNameField"].value as? String, "Sam Rivera")
    }

    func testHomeWithSeveralResumes() {
        let app = launch(pro: true)
        openExample(app)
        openStep(app, "summary")
        app.buttons["aiSummaryButton"].tap()
        sleep(1)
        back(app)
        XCTAssertEqual(completeness(app), "5 of 5 sections complete")
        XCTAssertFalse(app.buttons["resumeRow"].exists)

        // A template picked on the home screen is applied and opens the preview.
        app.buttons["template-modern"].tap()
        XCTAssertTrue(app.buttons["exportPDFButton"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["template-modern"].isSelected)
        back(app)
        XCTAssertTrue(app.buttons["newResumeButton"].waitForExistence(timeout: 20))
        app.buttons["newResumeButton"].tap()
        XCTAssertTrue(app.textFields["fullNameField"].waitForExistence(timeout: 20))
        back(app)
        XCTAssertEqual(completeness(app), "0 of 5 sections complete")
        app.swipeUp()
        XCTAssertTrue(app.buttons["resumeRow"].waitForExistence(timeout: 20))
        snap(app, "24-home-other-resumes")

        // Deleting asks first.
        app.buttons["resumeMenu"].tap()
        app.buttons["Delete"].firstMatch.tap()
        let alert = app.alerts["Delete this resume?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["resumeRow"].exists)
        app.buttons["resumeMenu"].tap()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        alert.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["resumeRow"].waitForNonExistence(timeout: 20))
    }
}
