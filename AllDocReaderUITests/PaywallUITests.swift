import XCTest

/// The paywall as the user meets it. The plans and the purchase are stand-ins (`-mockPlans`).
final class PaywallUITests: UITestBase {

    private func start(_ extra: [String] = []) -> XCUIApplication {
        launch(extra: ["-noPro"] + extra)
    }

    func testFirstStartThenAnEditIsNotLost() {
        let app = start()
        // Once after the first start, and it can be closed.
        waitLabel(need(app, "paywallTitle", timeout: 40), contains: "OFC Premium")
        for plan in ["weekly", "pass14", "monthly", "yearly"] { need(app, "plan-\(plan)") }
        waitLabel(need(app, "paywallNote"), contains: "After 7 days $19.99 / year")
        waitLabel(need(app, "paywallCTA"), contains: "Start 7 days free")
        snap(app, "200-paywall-usa")
        tap(app, "plan-pass14")
        waitLabel(need(app, "paywallNote"), contains: "No free days")
        waitLabel(need(app, "paywallCTA"), contains: "Buy the 14-day pass")
        snap(app, "201-paywall-pass")
        tap(app, "paywallClose")
        home(app)

        // Reading is free, saving is not; the typed words are still there after closing and after buying.
        openFromHome(app, "Marketing Plan 2026.docx")
        tap(app, "docxEditButton")
        typeInto(need(app, "para-1", timeout: 30), "Zebra7 ")
        tap(app, "editorSave")
        need(app, "paywallTitle")
        tap(app, "paywallClose")
        XCTAssertTrue(((need(app, "para-1").value as? String) ?? "").contains("Zebra7"), "the edit is kept")
        snap(app, "202-back-with-the-edit")
        tap(app, "editorMore")
        tapButton(app, "Share")
        need(app, "paywallTitle")
        tap(app, "paywallCTA")
        XCTAssertTrue(((need(app, "para-1").value as? String) ?? "").contains("Zebra7"), "the edit is kept after buying")
        tap(app, "editorSave")
        expectToast(app, "Saved")
        snap(app, "203-saved-with-a-plan")
        app.terminate()

        // The plan and "shown once" are remembered.
        let again = XCUIApplication()
        again.launchArguments = ["-mockPicker", "-sampleScan", "-mockPlans", "-noPro"]
        again.launch()
        home(again)
        tap(again, "nav-Settings")
        waitLabel(need(again, "settingsPremium"), contains: "Your plan is active")
        snap(again, "204-settings-with-a-plan")
    }

    func testIndiaUsedTrialNoPlansAndHindi() {
        var app = start(["-mockIndia"])
        need(app, "paywallTitle", timeout: 40)
        waitLabel(need(app, "plan-weekly"), contains: "₹19")
        waitLabel(need(app, "plan-monthly"), contains: "₹50")
        waitLabel(need(app, "plan-yearly"), contains: "₹199")
        XCTAssertFalse(el(app, "plan-pass14").exists, "no 14-day pass in India")
        snap(app, "205-paywall-india")
        tap(app, "paywallClose")
        home(app)
        tap(app, "nav-Settings")
        tap(app, "lang-hi")
        tap(app, "settingsPremium")
        waitLabel(need(app, "paywallNote"), contains: "₹199")
        snap(app, "206-paywall-hindi")
        tap(app, "paywallClose")
        need(app, "settingsPremium")
        tools(app)
        tap(app, "tool-Sign")
        need(app, "paywallTitle")
        app.terminate()

        app = start(["-mockTrialUsed"])
        waitLabel(need(app, "paywallCTA", timeout: 40), contains: "Subscribe")
        waitLabel(need(app, "paywallNote"), contains: "charged today")
        snap(app, "207-paywall-trial-used")
        app.terminate()

        app = start(["-mockNoPlans"])
        need(app, "paywallNoPlans", timeout: 40)
        XCTAssertFalse(el(app, "paywallCTA").exists, "nothing unlocks without the store")
        snap(app, "208-paywall-no-connection")
        tap(app, "paywallClose")
        home(app)
    }
}
