import XCTest

/// End-to-end QA on the simulator. CI adds sample photos (including near-duplicates
/// and screenshots) and grants Photos access before running these.
final class ClearSpaceUITests: XCTestCase {

    private static let allowLabels = ["Allow Full Access", "Allow Access to All Photos", "Allow Access to All Items", "Allow", "OK"]

    /// Finds an "allow" control anywhere inside a permission alert (iOS 18's Photos prompt
    /// doesn't expose its choices as plain alert buttons).
    @discardableResult
    private static func tapAllow(in alert: XCUIElement) -> Bool {
        for label in allowLabels {
            let el = alert.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
            if el.exists { el.tap(); return true }
        }
        print("PERMISSION ALERT TREE:\n\(alert.debugDescription)")
        return false
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        // Without this, XCTest's default handler taps "Don't Allow" and every photo test fails.
        addUIInterruptionMonitor(withDescription: "Photos permission") { alert in
            Self.tapAllow(in: alert)
        }
    }

    /// Every test launches with sample paywall plans (no App Store products exist yet).
    private func launch(deletedToday: Int? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-mockPlans"]
        if let deletedToday { // a launch argument stands in for the saved count of the day
            let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
            app.launchArguments += ["-freeDeletes-\(c.year!)-\(c.month!)-\(c.day!)", "\(deletedToday)"]
        }
        app.launch()
        return app
    }

    /// Taps through the iOS Photos permission prompt (shown by SpringBoard) if it appears.
    private static var photosAsked = false
    private func allowPhotosIfAsked(_ app: XCUIApplication) {
        // The interruption monitor registered in setUp only runs when the test next interacts
        // with the app, so poke a harmless spot (the status bar area) while the prompt is up.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // The first time on a new iPhone the prompt can take a while: it shows photos from the library.
        let first = !Self.photosAsked
        Self.photosAsked = true
        for i in 0..<4 {
            guard springboard.alerts.firstMatch.waitForExistence(timeout: first && i == 0 ? 20 : 3) else { return }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.02)).tap()
        }
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Confirms iOS's own "Allow ClearSpace to delete N photos?" dialog.
    private func confirmSystemDelete() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        // A loaded test Mac can take well over 8 seconds to bring up iOS's own dialog.
        XCTAssertTrue(alert.waitForExistence(timeout: 45), "iOS delete confirmation did not appear")
        let delete = alert.descendants(matching: .any).matching(NSPredicate(format: "label == 'Delete'")).firstMatch
        XCTAssertTrue(delete.exists, "No Delete button in: \(alert.debugDescription)")
        delete.tap()
    }

    private func scan(_ app: XCUIApplication) {
        let scan = app.buttons["smartScanButton"]
        XCTAssertTrue(scan.waitForExistence(timeout: 10))
        scan.tap()
        allowPhotosIfAsked(app)
        XCTAssertTrue(app.staticTexts["reclaimableLabel"].waitForExistence(timeout: 180), "Scan did not finish")
    }

    private func back(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    // The testZ* tests delete photos, so they run last (XCTest runs tests alphabetically).

    func testZ1LargeVideosAndCompressor() {
        let app = launch()
        scan(app)
        app.buttons["videosRow"].tap()
        XCTAssertTrue(app.navigationBars["Large Videos"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Nothing here"].exists, "The 50 MB+ test video was not detected")
        snap(app, "14-large-videos")
        back(app)

        app.buttons["compressorRow"].tap()
        XCTAssertTrue(app.navigationBars["Video Compressor"].waitForExistence(timeout: 5))
        let firstVideo = app.buttons.matching(identifier: "compressVideo").element(boundBy: 0)
        XCTAssertTrue(firstVideo.waitForExistence(timeout: 60), "No videos listed in the compressor")
        firstVideo.tap()
        let compress = app.buttons["compressButton"]
        XCTAssertTrue(compress.waitForExistence(timeout: 5))
        XCTAssertTrue(compress.isEnabled, "Compress should enable after picking a video")
        compress.tap()
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved a' OR label BEGINSWITH 'This video is already' OR label BEGINSWITH 'Failed'")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 180), "Compression never finished")
        XCTAssertFalse(done.label.hasPrefix("Failed"), "Compression failed: \(done.label)")
        snap(app, "15-compressor-done")
    }

    func testZ2CleanOneGroupDeletesAndUsesQuota() {
        let app = launch()
        scan(app)
        app.buttons["similarRow"].tap()
        let keepBest = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Keep best, delete'")).firstMatch
        XCTAssertTrue(keepBest.waitForExistence(timeout: 5))
        // The list is lazy, so count groups via the "Keep best in all N groups" bar, not visible rows.
        let cleanAll = app.buttons["cleanAllSimilar"]
        XCTAssertTrue(cleanAll.waitForExistence(timeout: 5))
        let before = cleanAll.label
        keepBest.tap()
        confirmSystemDelete()
        let changed = NSPredicate(format: "label != %@", before)
        expectation(for: changed, evaluatedWith: cleanAll)
        waitForExpectations(timeout: 10)
        XCTAssertNotEqual(cleanAll.label, before, "Group count did not drop after delete")
        snap(app, "16-after-group-delete")
        back(app)
        let result = app.staticTexts["resultText"]
        XCTAssertTrue(result.waitForExistence(timeout: 5), "No result card on the dashboard")
        XCTAssertTrue(result.label.hasSuffix("moved to Recently Deleted"), "Unexpected result: \(result.label)")
        let quota = app.staticTexts["freeQuotaLabel"].label
        XCTAssertFalse(quota.contains("15 of 15"), "Free quota did not go down: \(quota)")
        snap(app, "17-dashboard-after-delete")
        app.buttons["resultClose"].tap()
        XCTAssertTrue(result.waitForNonExistence(timeout: 5), "Result card did not close")
    }

    func testZ3CleanAllOverFreeLimitShowsPaywall() {
        let app = launch(deletedToday: 14)
        scan(app)
        app.buttons["similarRow"].tap()
        let cleanAll = app.buttons["cleanAllSimilar"]
        XCTAssertTrue(cleanAll.waitForExistence(timeout: 5))
        cleanAll.tap()
        // One delete is left today, and several groups have at least one extra each.
        XCTAssertTrue(app.staticTexts["ClearSpace Pro"].waitForExistence(timeout: 8), "Paywall should appear over the free limit")
        snap(app, "18-paywall-over-limit")
    }

    func testZ4SwipeReviewAndDelete() {
        let app = launch()
        XCTAssertTrue(app.buttons["swipeRow"].waitForExistence(timeout: 10))
        app.buttons["swipeRow"].tap()
        allowPhotosIfAsked(app)
        let firstMonth = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'month-'")).firstMatch
        XCTAssertTrue(firstMonth.waitForExistence(timeout: 10))
        firstMonth.tap()
        XCTAssertTrue(app.buttons["swipeDelete"].waitForExistence(timeout: 5))
        app.buttons["swipeDelete"].tap(); sleep(1)
        app.buttons["swipeDelete"].tap(); sleep(1)
        app.buttons["swipeKeep"].tap(); sleep(1)
        // Swipe gesture on the card counts as keep.
        app.descendants(matching: .any)["swipeCard"].firstMatch.swipeRight(); sleep(1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Review'")).firstMatch.tap()
        let confirm = app.buttons["swipeConfirmDelete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(confirm.label.hasPrefix("Delete 2"), "Expected 2 photos marked, got: \(confirm.label)")
        snap(app, "19-swipe-review")
        confirm.tap()
        confirmSystemDelete()
        XCTAssertTrue(app.staticTexts["All done"].waitForExistence(timeout: 10))
        snap(app, "20-swipe-done")
    }

    func testPreviewOfSimilarPhoto() {
        let app = launch()
        scan(app)
        app.buttons["similarRow"].tap()
        let photo = app.buttons.matching(identifier: "groupPhoto").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        photo.tap()
        XCTAssertTrue(app.buttons["previewClose"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["previewSelect"].exists, "Similar photos are chosen by group, not in the preview")
        snap(app, "21-preview-similar")
        app.buttons["previewClose"].tap()
        XCTAssertTrue(app.navigationBars["Similar Photos"].waitForExistence(timeout: 5))
    }

    func testGridSelectionAndVideoPreview() {
        let app = launch()
        scan(app)
        app.buttons["videosRow"].tap()
        let item = app.buttons.matching(identifier: "gridItem").firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["gridDelete"].exists, "Nothing is selected yet")
        item.tap()
        let delete = app.buttons["gridDelete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertTrue(delete.label.hasPrefix("Delete 1"), "Expected 1 selected, got: \(delete.label)")
        snap(app, "22-grid-selected")

        app.buttons.matching(identifier: "gridExpand").firstMatch.tap()
        let select = app.buttons["previewSelect"]
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        XCTAssertEqual(select.label, "Selected")
        XCTAssertTrue(app.buttons["previewPlay"].exists)
        snap(app, "23-preview-video")
        select.tap()
        app.buttons["previewClose"].tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout: 5), "Unticking in the preview should clear the selection")
    }

    func testDashboardLoads() {
        let app = launch()
        XCTAssertTrue(app.buttons["smartScanButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["freeQuotaLabel"].exists)
        snap(app, "01-dashboard")
    }

    func testSmartScanFindsClutter() {
        let app = launch()
        let scan = app.buttons["smartScanButton"]
        XCTAssertTrue(scan.waitForExistence(timeout: 10))
        scan.tap()
        allowPhotosIfAsked(app)

        XCTAssertTrue(app.staticTexts["reclaimableLabel"].waitForExistence(timeout: 120), "Scan did not finish")
        snap(app, "02-scan-results")

        app.buttons["similarRow"].tap()
        XCTAssertTrue(app.navigationBars["Similar Photos"].waitForExistence(timeout: 5))
        snap(app, "03-similar-photos")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["screenshotsRow"].tap()
        XCTAssertTrue(app.navigationBars["Screenshots"].waitForExistence(timeout: 5))
        snap(app, "04-screenshots")
    }

    func testPaywallOpensAndCloses() {
        let app = launch()
        let goPro = app.buttons["goProButton"]
        XCTAssertTrue(goPro.waitForExistence(timeout: 10))
        goPro.tap()
        XCTAssertTrue(app.staticTexts["ClearSpace Pro"].waitForExistence(timeout: 5))
        for id in ["weekly", "monthly", "yearly", "lifetime"] {
            XCTAssertTrue(app.buttons["plan-clearspace_\(id == "lifetime" ? "lifetime" : "pro_\(id)")"].exists, "missing \(id) plan")
        }
        // Weekly (free trial) is pre-selected, so the CTA offers the trial.
        XCTAssertEqual(app.buttons["paywallCTA"].label, "Start Free Trial")
        snap(app, "05-paywall")
        app.buttons["plan-clearspace_pro_yearly"].tap()
        XCTAssertEqual(app.buttons["paywallCTA"].label, "Continue")
        snap(app, "06-paywall-yearly")
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["smartScanButton"].waitForExistence(timeout: 5))
    }

    func testToolsOpen() {
        let app = launch()
        XCTAssertTrue(app.buttons["smartScanButton"].waitForExistence(timeout: 10))
        app.buttons["vaultRow"].tap()
        XCTAssertTrue(app.buttons["Unlock"].waitForExistence(timeout: 5))
        snap(app, "07-vault")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["compressorRow"].waitForExistence(timeout: 5))
        app.buttons["compressorRow"].tap()
        XCTAssertTrue(app.navigationBars["Video Compressor"].waitForExistence(timeout: 5))
        snap(app, "08-compressor")
    }

    func testSwipeToClean() {
        let app = launch()
        XCTAssertTrue(app.buttons["swipeRow"].waitForExistence(timeout: 10))
        app.buttons["swipeRow"].tap()
        allowPhotosIfAsked(app)
        XCTAssertTrue(app.navigationBars["Swipe to Clean"].waitForExistence(timeout: 10))
        snap(app, "09-swipe-months")

        let firstMonth = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'month-'")).firstMatch
        XCTAssertTrue(firstMonth.waitForExistence(timeout: 10), "No month buckets — sample photos missing?")
        firstMonth.tap()

        XCTAssertTrue(app.buttons["swipeKeep"].waitForExistence(timeout: 5))
        snap(app, "10-swipe-card")
        app.buttons["swipeDelete"].tap()
        app.buttons["swipeKeep"].tap()
        sleep(1)
        app.buttons["swipeUndo"].tap()
        sleep(1)
        snap(app, "11-swipe-after-undo")
    }

    func testBlurryAndCleanAll() {
        let app = launch()
        let scan = app.buttons["smartScanButton"]
        XCTAssertTrue(scan.waitForExistence(timeout: 10))
        scan.tap()
        allowPhotosIfAsked(app)
        XCTAssertTrue(app.staticTexts["reclaimableLabel"].waitForExistence(timeout: 240))
        app.buttons["blurryRow"].tap()
        XCTAssertTrue(app.navigationBars["Blurry Photos"].waitForExistence(timeout: 5))
        snap(app, "12-blurry")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["similarRow"].tap()
        XCTAssertTrue(app.buttons["cleanAllSimilar"].waitForExistence(timeout: 5), "Expected several similar groups from sample photos")
        snap(app, "13-similar-clean-all")
    }
}
