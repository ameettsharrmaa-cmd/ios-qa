import StoreKit

/// StoreKit 2 for the premium subscription (the Android BillingManager). Loads the product, buys it,
/// restores it on launch, and updates `Subscription`.
@MainActor
final class ProStore: ObservableObject {
    /// Create this product id (a subscription) in App Store Connect. The same id as on Google Play.
    static let productID = "doc_premium"

    @Published private(set) var product: Product?
    @Published private(set) var purchasing = false
    /// Something the paywall has to tell: a failed or waiting purchase, nothing to restore.
    @Published var message: String?

    private var updates: Task<Void, Never>?

    init() {
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self?.refreshEntitlement()
                }
            }
        }
    }

    deinit { updates?.cancel() }

    static var useSamples: Bool { ProcessInfo.processInfo.arguments.contains("-mockPlans") }

    /// True when the store can sell the product (or the tests show a sample price).
    var billingAvailable: Bool { product != nil || ProStore.useSamples }

    /// Price for the paywall button, or nil if not loaded.
    var priceText: String? {
        if let product { return product.displayPrice }
        return ProStore.useSamples ? "$4.99" : nil
    }

    func load() async {
        await refreshEntitlement()
        do {
            let loaded = try await Product.products(for: [ProStore.productID])
            product = loaded.first
        } catch {
            product = nil
        }
    }

    /// Restores an existing subscription so the entitlement survives a reinstall.
    func refreshEntitlement() async {
        #if DEBUG
        // UI-test switch. Not compiled into Release builds.
        if ProcessInfo.processInfo.arguments.contains("-forcePro") {
            Subscription.shared.setSubscribed(true)
            return
        }
        #endif
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.productID == ProStore.productID,
               transaction.revocationDate == nil {
                owned = true
            }
        }
        if owned { Subscription.shared.setSubscribed(true) }
    }

    /// Returns true when the purchase completed.
    func purchase() async -> Bool {
        guard let product else { return false }
        purchasing = true
        defer { purchasing = false }
        message = nil
        let result: Product.PurchaseResult
        do {
            result = try await product.purchase()
        } catch {
            message = "The purchase didn't go through. Please check your connection and try again."
            return false
        }
        if case .pending = result { message = "The purchase is waiting for approval. Premium turns on by itself once it is approved." }
        if case .success(let verification) = result, case .verified(let transaction) = verification {
            await transaction.finish()
            Subscription.shared.setSubscribed(true)
            return true
        }
        if case .success = result { message = "Apple could not confirm the purchase. Please try Restore in a moment." }
        return false
    }

    func restore() async {
        try? await AppStore.sync()
        await refreshEntitlement()
        if !Subscription.shared.isSubscribed { message = "No purchase was found for this Apple ID." }
    }
}
