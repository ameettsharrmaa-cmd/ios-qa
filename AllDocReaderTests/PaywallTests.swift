import StoreKitTest
import XCTest
@testable import AllDocReader

/// The rules of the paywall, and real StoreKit purchases against a local test store (OFC.storekit).
@MainActor
final class PaywallTests: XCTestCase {

    override func setUp() async throws {
        Subscription.shared.paywallOn = true
        Subscription.shared.setSubscribed(false)
    }

    override func tearDown() async throws {
        Subscription.shared.setSubscribed(false)
        Subscription.shared.paywallOn = false
        L10n.savedTag = ""
    }

    // MARK: Rules

    func testAmitsPrices() {
        let usa = ProStore.samples(india: false, trial: true)
        XCTAssertEqual(usa.map(\.plan), [.weekly, .pass14, .monthly, .yearly])
        XCTAssertEqual(usa.map(\.price), ["$1.99", "$3.99", "$6.99", "$19.99"])
        XCTAssertEqual(usa.map(\.trial), [true, false, true, true])
        XCTAssertEqual(ProStore.yearlySaving(usa), 76)
        let india = ProStore.samples(india: true, trial: true)
        XCTAssertEqual(india.map(\.price), ["₹19", "₹50", "₹199"])
        XCTAssertEqual(ProStore.yearlySaving(india), 66)
        XCTAssertNil(ProStore.yearlySaving([india[0]]))
    }

    func testAPassEndsAfter14Days() {
        let bought = Date(timeIntervalSince1970: 1_800_000_000)
        func counts(_ plan: Plan, days: Double, revoked: Bool = false) -> Bool {
            ProStore.counts(productID: plan.productID, bought: bought, revoked: revoked, now: bought.addingTimeInterval(days * 86_400))
        }
        XCTAssertTrue(counts(.pass14, days: 13.9))
        XCTAssertFalse(counts(.pass14, days: 14))
        XCTAssertFalse(counts(.pass14, days: 1, revoked: true), "refunded")
        XCTAssertTrue(counts(.weekly, days: 300), "Apple lists it only while it runs")
        XCTAssertFalse(ProStore.counts(productID: "something.else", bought: bought, revoked: false, now: bought))
    }

    func testTheWordsSayWhatIsChargedInEveryLanguage() {
        for tag in StringTables.all.keys {
            L10n.savedTag = tag
            for offer in ProStore.samples(india: false, trial: true) + ProStore.samples(india: true, trial: false) {
                XCTAssertTrue(PaywallText.note(offer).contains(offer.price), "\(tag) \(offer.plan)")
                XCTAssertFalse(PaywallText.note(offer).contains("%@"), tag)
                XCTAssertFalse(PaywallText.button(offer).contains("_"), "\(tag): a missing text")
                XCTAssertFalse(PaywallText.price(offer).contains("_"), tag)
            }
            for plan in Plan.allCases { XCTAssertNotNil(StringTables.all[tag]?["plan_" + plan.rawValue], "\(tag) \(plan)") }
        }
    }

    func testEveryPremiumFeatureAsksAndClosingGoesBack() {
        let app = AppModel()
        let file = URL(fileURLWithPath: "/tmp/a.pdf")
        let doors: [(String, () -> Void)] = [
            ("word", { app.onTool("Word → PDF") }), ("excel", { app.onTool("Excel → PDF") }), ("ppt", { app.onTool("PPT → PDF") }),
            ("pdf to word", { app.confirmPdfToWord() }), ("image", { app.onTool("Image → PDF") }), ("sign", { app.onTool("Sign") }),
            ("gallery", { app.pickFromGallery() }), ("sign pdf", { app.signPdf(url: file, page: 0) }), ("sign word", { app.signOpenDocx() }),
            ("export", { app.runExport(.word, ExportFile(url: file, name: "a.pdf", format: .pdf)) }),
            ("save", { app.editorVM.save(isSubscribed: app.entitled, asCopy: false) }),
        ]
        for (name, open) in doors {
            app.screen = .liveEdit
            open()
            XCTAssertEqual(app.screen, .paywall, name)
            app.closePaywall()
            XCTAssertEqual(app.screen, .liveEdit, name)
            XCTAssertNil(app.pickRequest, name)
        }
        for (tool, screen) in [("Merge files", AppScreen.pdfMerge), ("Split PDF", .pdfSplit), ("Compress PDF", .pdfCompress), ("Scan", .cameraScan)] {
            app.onTool(tool)
            XCTAssertEqual(app.screen, screen, "\(tool) stays free")
        }
        Subscription.shared.setSubscribed(true)
        app.onTool("Sign")
        XCTAssertEqual(app.screen, .signaturePad)
    }

    func testThePlansAreShownOnceAfterTheFirstStart() throws {
        let name = "paywall-tests"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        store.removePersistentDomain(forName: name)
        Subscription.shared.setSubscribed(true)
        XCTAssertFalse(Subscription.shared.takeIntro(defaults: store))
        Subscription.shared.setSubscribed(false)
        XCTAssertTrue(Subscription.shared.takeIntro(defaults: store))
        XCTAssertFalse(Subscription.shared.takeIntro(defaults: store))
    }

    // MARK: The test store

    private func session() throws -> SKTestSession {
        let session = try SKTestSession(configurationFileNamed: "OFC")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        return session
    }

    private func loaded() async -> ProStore {
        let store = ProStore()
        for _ in 0..<10 {
            await store.load()
            if !store.offers.isEmpty { break }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return store
    }

    func testStoreTrialThenChargedThenEnded() async throws {
        let session = try session()
        let store = await loaded()
        XCTAssertEqual(store.offers.map(\.plan), [.weekly, .pass14, .monthly, .yearly])
        XCTAssertEqual(store.offers.map(\.price), ["$1.99", "$3.99", "$6.99", "$19.99"])
        XCTAssertEqual(store.offers.map(\.trial), [true, false, true, true])
        XCTAssertFalse(Subscription.shared.isSubscribed)

        let bought = await store.purchase(.yearly)
        XCTAssertTrue(bought, store.message ?? "")
        await store.refreshEntitlement()
        XCTAssertTrue(Subscription.shared.isSubscribed, "Premium during the 7 free days")

        // The 7 days are over: Apple charges by itself, and Premium stays on.
        try session.forceRenewalOfSubscription(productIdentifier: Plan.yearly.productID)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        await store.refreshEntitlement()
        XCTAssertTrue(Subscription.shared.isSubscribed, "Premium after the first charge")
        XCTAssertGreaterThanOrEqual(session.allTransactions().count, 2, "a second transaction: the charge")

        try session.expireSubscription(productIdentifier: Plan.yearly.productID)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        await store.load()
        XCTAssertFalse(Subscription.shared.isSubscribed, "Premium ends with the subscription")
        XCTAssertEqual(store.offers.map(\.trial), [false, false, false, false], "the free days are given once")
    }

    func testStorePass() async throws {
        let session = try session()
        let store = await loaded()
        let bought = await store.purchase(.pass14)
        XCTAssertTrue(bought, store.message ?? "")
        await store.refreshEntitlement()
        XCTAssertTrue(Subscription.shared.isSubscribed)
        session.clearTransactions()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await store.refreshEntitlement()
        XCTAssertFalse(Subscription.shared.isSubscribed)
    }

    func testStoreFailureUnlocksNothing() async throws {
        let session = try session()
        let store = await loaded()
        session.failTransactionsEnabled = true
        let bought = await store.purchase(.monthly)
        XCTAssertFalse(bought)
        XCTAssertFalse(Subscription.shared.isSubscribed)
    }
}
