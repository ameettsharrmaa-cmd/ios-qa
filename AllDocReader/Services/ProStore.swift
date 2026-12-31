import StoreKit

/// What the user can buy. Weekly, monthly and yearly renew by themselves and start with 7 free days.
/// Apple has no 14-day renewing period, so that plan is a pass: paid once, over after 14 days, no free days.
/// The pass is not sold in India: App Store Connect leaves it out there, and the paywall then does not show it.
enum Plan: String, CaseIterable, Identifiable {
    case weekly, pass14, monthly, yearly

    var id: String { rawValue }
    /// The product ids in App Store Connect.
    var productID: String { "com.digitalamit4.alldocreader." + rawValue }
    var renews: Bool { self != .pass14 }
    static let passDays = 14

    static func of(productID: String) -> Plan? { allCases.first { $0.productID == productID } }
}

/// A plan with the price of the user's own App Store.
struct PlanOffer: Identifiable, Equatable {
    let plan: Plan
    let price: String
    let amount: Decimal
    /// 7 free days first. Apple gives them once per person.
    let trial: Bool
    var id: String { plan.id }
}

/// StoreKit 2: loads the plans, buys, restores, and keeps `Subscription` true to what Apple says.
@MainActor
final class ProStore: ObservableObject {
    @Published private(set) var offers: [PlanOffer] = []
    @Published private(set) var loading = false
    @Published private(set) var purchasing = false
    /// Something the paywall has to tell: a failed or waiting purchase, nothing to restore.
    @Published var message: String?

    private var products: [Plan: Product] = [:]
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

    /// Invented plans for the screen tests. Never in the App Store build.
    static var useSamples: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-mockPlans")
        #else
        return false
        #endif
    }

    static func samples(india: Bool, trial: Bool) -> [PlanOffer] {
        if india {
            return [PlanOffer(plan: .weekly, price: "₹19", amount: 19, trial: trial),
                    PlanOffer(plan: .monthly, price: "₹50", amount: 50, trial: trial),
                    PlanOffer(plan: .yearly, price: "₹199", amount: 199, trial: trial)]
        }
        return [PlanOffer(plan: .weekly, price: "$1.99", amount: Decimal(string: "1.99")!, trial: trial),
                PlanOffer(plan: .pass14, price: "$3.99", amount: Decimal(string: "3.99")!, trial: false),
                PlanOffer(plan: .monthly, price: "$6.99", amount: Decimal(string: "6.99")!, trial: trial),
                PlanOffer(plan: .yearly, price: "$19.99", amount: Decimal(string: "19.99")!, trial: trial)]
    }

    /// How much less a year costs than twelve months, in whole percent; nil when it is not less.
    static func yearlySaving(_ offers: [PlanOffer]) -> Int? {
        guard let year = offers.first(where: { $0.plan == .yearly })?.amount,
              let month = offers.first(where: { $0.plan == .monthly })?.amount, month > 0 else { return nil }
        let share = 1 - NSDecimalNumber(decimal: year / (month * 12)).doubleValue
        let percent = Int(share * 100)
        return percent > 0 ? percent : nil
    }

    func load() async {
        await refreshEntitlement()
        await loadPlans()
    }

    func loadPlans() async {
        if ProStore.useSamples {
            let arguments = ProcessInfo.processInfo.arguments
            offers = arguments.contains("-mockNoPlans") ? []
                : ProStore.samples(india: arguments.contains("-mockIndia"), trial: !arguments.contains("-mockTrialUsed"))
            return
        }
        loading = true
        defer { loading = false }
        guard let loaded = try? await Product.products(for: Plan.allCases.map(\.productID)) else { return }
        var found: [Plan: Product] = [:]
        for product in loaded {
            if let plan = Plan.of(productID: product.id) { found[plan] = product }
        }
        var list: [PlanOffer] = []
        for plan in Plan.allCases {
            guard let product = found[plan] else { continue }
            var trial = false
            if let subscription = product.subscription, subscription.introductoryOffer?.paymentMode == .freeTrial {
                trial = await subscription.isEligibleForIntroOffer
            }
            list.append(PlanOffer(plan: plan, price: product.displayPrice, amount: product.price, trial: trial))
        }
        products = found
        offers = list
    }

    /// Whether a purchase Apple lists still counts. Apple drops an ended subscription from its list by itself,
    /// but keeps a pass there for ever: its 14 days are counted here.
    static func counts(productID: String, bought: Date, revoked: Bool, now: Date) -> Bool {
        guard !revoked, let plan = Plan.of(productID: productID) else { return false }
        if plan.renews { return true }
        return now < bought.addingTimeInterval(Double(Plan.passDays) * 86_400)
    }

    /// Asks Apple what this person owns now. Also turns Premium off when a subscription or a pass has ended.
    func refreshEntitlement() async {
        if ProStore.useSamples { return }
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               ProStore.counts(productID: transaction.productID, bought: transaction.purchaseDate,
                               revoked: transaction.revocationDate != nil, now: Date()) {
                owned = true
            }
        }
        if owned != Subscription.shared.isSubscribed { Subscription.shared.setSubscribed(owned) }
    }

    /// Opens Apple's payment sheet. `Subscription` is on when this returns true.
    @discardableResult
    func purchase(_ plan: Plan) async -> Bool {
        if purchasing { return false }
        message = nil
        if ProStore.useSamples {
            Subscription.shared.setSubscribed(true)
            return true
        }
        guard let product = products[plan] else { return false }
        purchasing = true
        defer { purchasing = false }
        let result: Product.PurchaseResult
        do {
            result = try await product.purchase()
        } catch {
            message = "The purchase didn't go through. Please check your connection and try again."
            return false
        }
        switch result {
        case .success(.verified(let transaction)):
            await transaction.finish()
            Subscription.shared.setSubscribed(true)
            return true
        case .success:
            message = "Apple could not confirm the purchase. Please try Restore in a moment."
        case .pending:
            message = "The purchase is waiting for approval. Premium turns on by itself once it is approved."
        case .userCancelled:
            break
        @unknown default:
            break
        }
        return false
    }

    func restore() async {
        message = nil
        if !ProStore.useSamples { try? await AppStore.sync() }
        await refreshEntitlement()
        if !Subscription.shared.isSubscribed { message = "No active subscription was found for this Apple ID." }
    }
}
