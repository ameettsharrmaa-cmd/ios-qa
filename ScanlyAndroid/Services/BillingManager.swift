import StoreKit

/// App Store subscriptions (StoreKit 2). After a purchase or a restore the premium entitlement
/// is saved through `UserPrefs`, like the Android app does with Google Play Billing.
@MainActor
final class BillingManager: ObservableObject {
    static let monthly = "scanly_monthly_99"
    static let quarterly = "scanly_quarterly_269"
    static let yearly = "scanly_yearly_599"
    /// Must match the subscriptions created in App Store Connect.
    static let allProducts = [monthly, quarterly, yearly]

    @Published private(set) var products: [Product] = []
    @Published private(set) var purchasing = false

    private let prefs: UserPrefs
    private var updates: Task<Void, Never>?

    init(prefs: UserPrefs) {
        self.prefs = prefs
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self?.restorePurchases()
                }
            }
        }
    }

    deinit { updates?.cancel() }

    /// Reads the purchases on this iPhone, then asks the store for the plans.
    func connect() async {
        await restorePurchases()
        if !products.isEmpty { return }
        do {
            let loaded = try await Product.products(for: BillingManager.allProducts)
            products = loaded
        } catch {
            products = []
        }
    }

    func product(_ productId: String) -> Product? {
        products.first { $0.id == productId }
    }

    /// The store's price for a plan, or nil while the store has not answered.
    func displayPrice(_ productId: String) -> String? {
        product(productId)?.displayPrice
    }

    /// Returns true when the purchase completed.
    func purchase(_ product: Product) async -> Bool {
        Analytics.log("subscribe_start", ["product": product.id])
        purchasing = true
        defer { purchasing = false }
        let result: Product.PurchaseResult
        do {
            result = try await product.purchase()
        } catch {
            return false
        }
        if case .success(let verification) = result, case .verified(let transaction) = verification {
            await transaction.finish()
            prefs.setPremium(true, productId: transaction.productID)
            Analytics.log("subscribe_success", ["product": transaction.productID])
            return true
        }
        return false
    }

    /// Re-checks the active subscriptions and updates the entitlement.
    func restorePurchases(sync: Bool = false) async {
        if LaunchSetup.allFree {
            prefs.setPremium(true, productId: nil)
            return
        }
        if LaunchSetup.forcePro {
            prefs.setPremium(true, productId: BillingManager.yearly)
            return
        }
        // AppStore.sync() can ask for the Apple ID password: not in a test run.
        if sync && !LaunchSetup.mockPlans { try? await AppStore.sync() }
        var active: String?
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               BillingManager.allProducts.contains(transaction.productID),
               transaction.revocationDate == nil {
                if active == nil { active = transaction.productID }
            }
        }
        prefs.setPremium(active != nil, productId: active)
    }
}
