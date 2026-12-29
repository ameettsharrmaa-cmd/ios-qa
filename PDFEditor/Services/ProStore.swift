import StoreKit

@MainActor
final class ProStore: ObservableObject {
    /// Everything is free for now: no locks, no paywall, no purchases.
    /// `-paidMode` (debug builds only) brings the paid plan back, for the tests that cover it.
    static let everythingFree: Bool = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-paidMode") { return false }
        #endif
        return true
    }()

    @Published var isPro = ProStore.everythingFree
    @Published var products: [Product] = []
    @Published var loadFailed = false
    @Published var purchasing = false
    /// Something the paywall has to tell: a failed or waiting purchase, nothing to restore.
    @Published var message: String?
    /// Plans whose free trial this Apple ID has had already.
    @Published private(set) var trialUsed: Set<String> = []
    /// False until the purchases on this iPhone were read once.
    private(set) var checked = false

    /// Must match the products created in App Store Connect.
    static let productIDs = [
        "pdfeditor_pro_weekly",
        "pdfeditor_pro_monthly",
        "pdfeditor_pro_yearly",
        "pdfeditor_lifetime"
    ]

    private var updates: Task<Void, Never>?

    init() {
        if Self.everythingFree { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result {
                    await t.finish()
                    await self?.refreshEntitlement()
                }
            }
        }
    }

    deinit { updates?.cancel() }

    /// Waits until it is known whether the user has Pro. Reads this iPhone only, no network needed.
    func settle() async {
        if !checked { await refreshEntitlement() }
    }

    func load() async {
        if Self.everythingFree { checked = true; return }
        await refreshEntitlement() // first: the list of plans can take long on a slow network
        do {
            let loaded = try await Product.products(for: Self.productIDs)
            var used: Set<String> = []
            for product in loaded {
                guard let plan = product.subscription, plan.introductoryOffer != nil else { continue }
                if !(await plan.isEligibleForIntroOffer) { used.insert(product.id) }
            }
            trialUsed = used
            products = loaded.sorted { $0.price < $1.price }
            loadFailed = loaded.isEmpty
        } catch {
            loadFailed = true
        }
        await refreshEntitlement()
    }

    func refreshEntitlement() async {
        defer { checked = true }
        if Self.everythingFree { isPro = true; return }
        #if DEBUG
        // UI-test switch to screenshot Pro-only screens. Not compiled into Release builds.
        if ProcessInfo.processInfo.arguments.contains("-forcePro") { isPro = true; return }
        #endif
        var pro = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, Self.productIDs.contains(t.productID), t.revocationDate == nil {
                pro = true
            }
        }
        isPro = pro
    }

    /// Returns true when the purchase completed.
    func purchase(_ product: Product) async -> Bool {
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
        if case .pending = result { message = "The purchase is waiting for approval. Pro turns on by itself once it is approved." }
        if case .success(let verification) = result, case .verified(let t) = verification {
            await t.finish()
            await refreshEntitlement()
            return true
        }
        if case .success = result { message = "Apple could not confirm the purchase. Please try Restore in a moment." }
        return false
    }

    /// What to say after Restore. nil = nothing: Pro is on, or the user cancelled.
    static func restoreMessage(isPro: Bool, error: Error?) -> String? {
        if isPro { return nil }
        guard let error else { return "No purchase was found for this Apple ID." }
        if case StoreKitError.userCancelled = error { return nil }
        return "Couldn't reach the App Store. Please check your connection and try again."
    }

    /// Asks the App Store for earlier purchases. Returns what to tell the user, if anything.
    func restore() async -> String? {
        var problem: Error?
        do { try await AppStore.sync() } catch { problem = error }
        await refreshEntitlement()
        return Self.restoreMessage(isPro: isPro, error: problem)
    }
}
