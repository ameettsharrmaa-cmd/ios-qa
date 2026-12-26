import StoreKit

@MainActor
final class ProStore: ObservableObject {
    @Published var isPro = false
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
        "manifestaloud_pro_weekly",
        "manifestaloud_pro_monthly",
        "manifestaloud_pro_yearly",
        "manifestaloud_lifetime"
    ]

    /// Voice recordings the free tier may keep.
    static let freeRecordings = 3

    /// Free: writing, Dump, the library and a few recordings. Pro: unlimited recordings, Loop, Sleep timer, Dictate.
    static func canRecord(isPro: Bool, voiceCount: Int) -> Bool {
        isPro || voiceCount < freeRecordings
    }

    private var updates: Task<Void, Never>?

    init() {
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
        // UI-test switch for the Pro-only features. Not compiled into Release builds.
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

    static func restoreResult(isPro: Bool) -> String {
        isPro ? "Pro is active on this iPhone." : "No purchase was found for this Apple ID."
    }

    func restore() async {
        try? await AppStore.sync()
        await refreshEntitlement()
    }
}

enum AppLinks {
    /// Apple's standard EULA, accepted by App Review as Terms of Use.
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let privacy = URL(string: "https://digitalamit4.github.io/manifestaloud-legal/privacy.html")!
}
