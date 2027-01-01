import StoreKit
import StoreKitTest
import XCTest
@testable import PDFEditor

/// Buys every plan from Apple's test shop on the simulator (LucyPDF.storekit). No real App Store, no money.
@MainActor
final class PurchaseTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        let file = try XCTUnwrap(Bundle(for: PurchaseTests.self).url(forResource: "LucyPDF", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: file)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
    }

    override func tearDown() async throws {
        session?.clearTransactions()
        session = nil
    }

    private func store() async -> ProStore {
        let store = ProStore()
        await store.load()
        return store
    }

    func testTheShopHasTheFourPlansInOrder() async {
        let store = await self.store()
        XCTAssertFalse(store.loadFailed)
        XCTAssertEqual(store.products.map(\.id), ProStore.productIDs)
        let plans = store.products.map { PlanInfo(product: $0) }
        XCTAssertEqual(plans.map(\.price), PlanInfo.samples.map(\.price))
        XCTAssertEqual(plans.map(\.period), PlanInfo.samples.map(\.period))
        XCTAssertEqual(plans.map(\.trial), PlanInfo.samples.map(\.trial))
        XCTAssertEqual(plans.map(\.title), PlanInfo.samples.map(\.title))
        XCTAssertFalse(store.isPro)
    }

    func testEveryPlanOpensTheApp() async throws {
        for id in ProStore.productIDs {
            session.clearTransactions()
            let store = await self.store()
            XCTAssertFalse(store.isPro, id)
            let product = try XCTUnwrap(store.products.first { $0.id == id }, id)
            let bought = await store.purchase(product)
            XCTAssertTrue(bought, "\(id): \(store.message ?? "")")
            XCTAssertTrue(store.isPro, id)
            // Still there after the next launch.
            let again = await self.store()
            XCTAssertTrue(again.isPro, "\(id) after a restart")
        }
    }

    /// 7 days free, then the first charge by itself. The free days are given once.
    func testFreeDaysThenTheFirstCharge() async throws {
        let store = await self.store()
        let weekly = try XCTUnwrap(store.products.first { $0.id == "pdfeditor_pro_weekly" })
        let started = await store.purchase(weekly)
        XCTAssertTrue(started)
        let latest = await weekly.latestTransaction
        guard case .verified(let trial)? = latest else { return XCTFail("no transaction") }
        XCTAssertEqual(trial.offerType, .introductory, "starts as a free trial")
        let end = try XCTUnwrap(trial.expirationDate)
        print("TRIAL|\(end.timeIntervalSince(trial.purchaseDate) / 86_400) days")

        try session.forceRenewalOfSubscription(productIdentifier: weekly.id)
        var paid: Transaction?
        for _ in 0..<20 where paid == nil {
            try await Task.sleep(nanoseconds: 500_000_000)
            if case .verified(let next)? = await weekly.latestTransaction, next.id != trial.id { paid = next }
        }
        let charge = try XCTUnwrap(paid, "nothing was charged after the free days")
        XCTAssertNil(charge.offerType, "charged at the full price")
        await store.refreshEntitlement()
        XCTAssertTrue(store.isPro)

        let later = await self.store()
        XCTAssertTrue(later.trialUsed.contains("pdfeditor_pro_yearly"), "no second free trial with another plan")
    }

    func testARefundLocksAgain() async throws {
        let store = await self.store()
        let pass = try XCTUnwrap(store.products.first { $0.id == ProStore.passID })
        let bought = await store.purchase(pass)
        XCTAssertTrue(bought)
        let sale = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: sale.identifier)
        for _ in 0..<20 where store.isPro {
            try await Task.sleep(nanoseconds: 500_000_000)
            await store.refreshEntitlement()
        }
        XCTAssertFalse(store.isPro)
    }
}
