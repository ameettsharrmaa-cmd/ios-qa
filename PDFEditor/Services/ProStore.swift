import StoreKit

@MainActor
final class ProStore: ObservableObject {
    /// A plan is active, or its 7 free days are. Apple starts the free days with a plan and charges after them.
    @Published private(set) var isPro = false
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
        passID,
        "pdfeditor_pro_monthly",
        "pdfeditor_pro_yearly"
    ]
    /// 7 days, paid once. Unlike the weekly plan it does not renew.
    static let passID = "pdfeditor_pass_7days"

    private var updates: Task<Void, Never>?

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-resetData") { UserDefaults.standard.removeObject(forKey: Self.introKey) }
        #endif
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

    private static let introKey = "plansShown"

    /// True once, on the first launch: the plans are shown then, and can be closed.
    func takeIntro() -> Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let unitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if arguments.contains("-skipIntro") || unitTests { return false }
        #endif
        guard !isPro, !UserDefaults.standard.bool(forKey: Self.introKey) else { return false }
        UserDefaults.standard.set(true, forKey: Self.introKey)
        return true
    }

    /// Waits until it is known whether the user has Pro. Reads this iPhone only, no network needed.
    func settle() async {
        if !checked { await refreshEntitlement() }
    }

    func load() async {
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
        #if DEBUG
        // UI-test switch to screenshot Pro-only screens. Not compiled into Release builds.
        if ProcessInfo.processInfo.arguments.contains("-forcePro") { isPro = true; return }
        #endif
        #if TESTER
        // Direct-install copy for the owner's iPhone: every tool open. Never set for App Store uploads (ci/testflight.sh).
        isPro = true
        #else
        var paid = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, Self.productIDs.contains(t.productID), t.productID != Self.passID, t.revocationDate == nil {
                paid = true
            }
        }
        // Apple never ends a pass by itself: the app counts the 7 days.
        var passes: [Date] = []
        for await result in Transaction.all {
            if case .verified(let t) = result, t.productID == Self.passID, t.revocationDate == nil { passes.append(t.purchaseDate) }
        }
        if let end = Pass.end(boughtOn: passes), end > Date() { paid = true }
        isPro = paid
        #endif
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

    /// What to say after Restore. nil = nothing: a plan is paid, or the user cancelled.
    static func restoreMessage(paid: Bool, error: Error?) -> String? {
        if paid { return nil }
        guard let error else { return "No purchase was found for this Apple ID." }
        if case StoreKitError.userCancelled = error { return nil }
        return "Couldn't reach the App Store. Please check your connection and try again."
    }

    /// Asks the App Store for earlier purchases. Returns what to tell the user, if anything.
    func restore() async -> String? {
        var problem: Error?
        do { try await AppStore.sync() } catch { problem = error }
        await refreshEntitlement()
        return Self.restoreMessage(paid: isPro, error: problem)
    }
}
