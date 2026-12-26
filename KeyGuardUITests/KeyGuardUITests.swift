import XCTest

final class KeyGuardUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(pro: Bool = false, sample: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-frozenClock"]
            + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : []) + extra
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func isCode(_ s: String) -> Bool { s.range(of: #"^\d{3} \d{3}$"#, options: .regularExpression) != nil }

    /// Goes through the scanner screen to the manual form.
    private func openManualForm(_ app: XCUIApplication, snapScanner: String? = nil) {
        XCTAssertTrue(app.buttons["addFirstButton"].waitForExistence(timeout: 10))
        app.buttons["addFirstButton"].tap()
        XCTAssertTrue(app.buttons["typeKeyButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["pickImageButton"].exists)
        if let snapScanner { snap(app, snapScanner) }
        app.buttons["typeKeyButton"].tap()
        XCTAssertTrue(app.textFields["issuerField"].waitForExistence(timeout: 5))
    }

    /// On a slow Mac a tap can come while the screen still moves, and the field doesn't open: tap again then.
    private func type(_ text: String, into field: XCUIElement) {
        let hasFocus = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<3 {
            field.tap()
            let focused = XCTNSPredicateExpectation(predicate: hasFocus, object: field)
            if XCTWaiter.wait(for: [focused], timeout: 5) == .completed { break }
        }
        field.typeText(text)
    }

    /// On a slow Mac a tap can land before the app takes touches, or a switch can miss it: checked and tapped again.
    private func setSwitchOn(_ toggle: XCUIElement) {
        for _ in 0..<3 {
            let inner = toggle.switches.firstMatch
            if inner.exists { inner.tap() } else {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
            }
            let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
            if XCTWaiter.wait(for: [on], timeout: 5) == .completed { return }
        }
    }

    /// Taps until what the tap should bring up is there. A short message can come and go between two looks of a slow test.
    @discardableResult
    private func tap(_ element: XCUIElement, until shown: XCUIElement, timeout: TimeInterval = 8) -> Bool {
        for _ in 0..<3 {
            element.tap()
            if shown.waitForExistence(timeout: timeout) { return true }
        }
        return false
    }

    func testEmptyStateAndManualAdd() {
        let app = launch()
        XCTAssertTrue(app.buttons["addFirstButton"].waitForExistence(timeout: 10))
        snap(app, "01-empty")
        openManualForm(app, snapScanner: "16-scanner")

        let issuer = app.textFields["issuerField"]
        XCTAssertFalse(app.buttons["saveAccountButton"].isEnabled, "no key yet")
        type("Dropbox", into: issuer)
        type("alex@morgan.dev", into: app.textFields["accountField"])
        type("JBSW Y3DP EHPK 3PXP", into: app.textFields["secretField"])
        snap(app, "02-add-manual")
        app.buttons["saveAccountButton"].tap()

        let code = app.staticTexts["code-Dropbox"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        XCTAssertTrue(isCode(code.label), "got \(code.label)")
        snap(app, "03-first-code")
    }

    func testBadSetupKeyShowsError() {
        let app = launch()
        openManualForm(app)
        let issuer = app.textFields["issuerField"]
        type("Test", into: issuer)
        type("HELLO1890", into: app.textFields["secretField"])
        app.buttons["saveAccountButton"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'setup key isn'")).firstMatch.waitForExistence(timeout: 3))
        snap(app, "04-bad-key")
    }

    func testCodesListCopyAndSearch() {
        let app = launch(sample: true)
        let google = app.staticTexts["code-Google"]
        XCTAssertTrue(google.waitForExistence(timeout: 10))
        XCTAssertTrue(isCode(google.label))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'code-'")).count, 5)
        snap(app, "05-codes")

        XCTAssertTrue(tap(app.staticTexts["code-GitHub"], until: app.descendants(matching: .any)["toast"], timeout: 4))
        snap(app, "06-copied")

        let search = app.textFields["searchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        type("git", into: search)
        XCTAssertTrue(app.staticTexts["code-GitHub"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["code-Google"].exists)
        snap(app, "07-search")
    }

    func testEditAndDeleteWarns() {
        let app = launch(sample: true)
        let row = app.staticTexts["code-Amazon"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        app.buttons["details-Amazon"].tap()
        XCTAssertTrue(app.buttons["editAccountButton"].waitForExistence(timeout: 5))
        app.buttons["editAccountButton"].tap()
        XCTAssertTrue(app.navigationBars["Edit Account"].waitForExistence(timeout: 5))
        snap(app, "08-edit")
        app.buttons["deleteAccountButton"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'turn off two-factor'")).firstMatch.waitForExistence(timeout: 3))
        snap(app, "09-delete-warning")
        app.buttons["confirmDeleteButton"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["code-Google"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["code-Amazon"].exists, "Amazon deleted")
    }

    func testFreeLimitShowsPaywall() {
        let app = launch(sample: true)
        XCTAssertTrue(app.buttons["addButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(tap(app.buttons["addButton"], until: app.staticTexts["KeyGuard Pro"], timeout: 12))
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-keyguard_pro_\(id)"].exists, "missing \(id)")
        }
        XCTAssertTrue(app.buttons["plan-keyguard_lifetime"].exists)
        snap(app, "10-paywall")
    }

    func testSettingsAndHiddenCodes() {
        let app = launch(sample: true)
        XCTAssertTrue(app.buttons["settingsButton"].waitForExistence(timeout: 10))
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(app.switches["hideCodesToggle"].waitForExistence(timeout: 5))
        snap(app, "11-settings")
        setSwitchOn(app.switches["hideCodesToggle"])
        app.buttons["tab-Codes"].tap()
        let google = app.staticTexts["code-Google"]
        XCTAssertTrue(google.waitForExistence(timeout: 5))
        XCTAssertEqual(google.label, "••• •••")
        snap(app, "12-hidden")
        google.tap()
        XCTAssertTrue(isCode(app.staticTexts["code-Google"].label), "tap reveals")
    }

    func testProBackupExport() {
        let app = launch(pro: true, sample: true)
        XCTAssertTrue(app.buttons["tab-Backup"].waitForExistence(timeout: 10))
        app.buttons["tab-Backup"].tap()
        XCTAssertTrue(app.buttons["exportBackupButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["restoreBackupButton"].exists)
        snap(app, "17-backup")
        app.buttons["exportBackupButton"].tap()
        let pw = app.secureTextFields["backupPasswordField"]
        XCTAssertTrue(pw.waitForExistence(timeout: 5))
        type("correct horse", into: pw)
        type("correct horse", into: app.secureTextFields["backupConfirmField"])
        snap(app, "13-backup-password")
        app.buttons["backupSubmitButton"].tap()
        XCTAssertTrue(app.otherElements["ShareSheet.RemoteContainerView"].waitForExistence(timeout: 8)
                      || app.navigationBars["UIActivityContentView"].waitForExistence(timeout: 2))
        snap(app, "14-backup-share")
    }

    func testBackupExportNeedsPro() {
        let app = launch(sample: true)
        XCTAssertTrue(app.buttons["tab-Backup"].waitForExistence(timeout: 10))
        app.buttons["tab-Backup"].tap()
        XCTAssertTrue(app.buttons["exportBackupButton"].waitForExistence(timeout: 5))
        app.buttons["exportBackupButton"].tap()
        XCTAssertTrue(app.buttons["paywallCTA"].waitForExistence(timeout: 5))
    }

    func testDetailFavoriteAndHide() {
        let app = launch(sample: true)
        XCTAssertTrue(app.buttons["tab-Favorites"].waitForExistence(timeout: 10))
        app.buttons["tab-Favorites"].tap()
        XCTAssertTrue(app.staticTexts["code-Google"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["code-Amazon"].exists, "not a favorite yet")
        app.buttons["tab-Codes"].tap()

        XCTAssertTrue(app.buttons["details-Amazon"].waitForExistence(timeout: 5))
        let listCode = app.staticTexts["code-Amazon"].label
        app.buttons["details-Amazon"].tap()
        let code = app.staticTexts["detailCode"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        XCTAssertEqual(code.label, listCode)
        snap(app, "18-detail")

        app.buttons["copyCodeButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["toast"].waitForExistence(timeout: 3))

        app.buttons["toggleCodeButton"].tap()
        XCTAssertEqual(app.staticTexts["detailCode"].label, "••• •••")
        app.buttons["toggleCodeButton"].tap()
        XCTAssertTrue(isCode(app.staticTexts["detailCode"].label))

        app.buttons["favoriteButton"].tap()
        XCTAssertEqual(app.buttons["favoriteButton"].value as? String, "On")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["tab-Favorites"].waitForExistence(timeout: 5))
        app.buttons["tab-Favorites"].tap()
        XCTAssertTrue(app.staticTexts["code-Amazon"].waitForExistence(timeout: 5))
        snap(app, "19-favorites")
    }

    func testReorderScreen() {
        let app = launch(sample: true)
        XCTAssertTrue(app.buttons["reorderButton"].waitForExistence(timeout: 10))
        app.buttons["reorderButton"].tap()
        XCTAssertTrue(app.navigationBars["Reorder"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Microsoft"].exists)
        snap(app, "20-reorder")
        app.buttons["reorderDone"].tap()
        XCTAssertTrue(app.staticTexts["code-Google"].waitForExistence(timeout: 5))
    }

    func testLockScreen() {
        let app = launch(sample: true, extra: ["-showLock"])
        XCTAssertTrue(app.buttons["unlockButton"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["code-Google"].exists, "codes hidden behind the lock, also from VoiceOver")
        snap(app, "15-locked")
    }
}
