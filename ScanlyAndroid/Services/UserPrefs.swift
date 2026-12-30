import Foundation

/// The three saved settings of the Android DataStore, kept in UserDefaults under the same names.
enum PrefKeys {
    static let onboardingDone = "onboarding_done"
    static let isPremium = "is_premium"
    static let premiumProduct = "premium_product"
    static let all = [onboardingDone, isPremium, premiumProduct]
}

@MainActor
final class UserPrefs: ObservableObject {

    @Published private(set) var onboardingDone: Bool
    /// Premium entitlement, kept in step by `BillingManager`.
    @Published private(set) var isPremium: Bool
    @Published private(set) var premiumProduct: String?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        onboardingDone = defaults.bool(forKey: PrefKeys.onboardingDone)
        isPremium = defaults.bool(forKey: PrefKeys.isPremium)
        premiumProduct = defaults.string(forKey: PrefKeys.premiumProduct)
    }

    func setOnboardingDone() {
        defaults.set(true, forKey: PrefKeys.onboardingDone)
        onboardingDone = true
    }

    func setPremium(_ premium: Bool, productId: String? = nil) {
        defaults.set(premium, forKey: PrefKeys.isPremium)
        if let productId {
            defaults.set(productId, forKey: PrefKeys.premiumProduct)
        } else {
            defaults.removeObject(forKey: PrefKeys.premiumProduct)
        }
        if isPremium != premium { isPremium = premium }
        if premiumProduct != productId { premiumProduct = productId }
    }

    nonisolated static func wipe(_ defaults: UserDefaults = .standard) {
        for key in PrefKeys.all { defaults.removeObject(forKey: key) }
    }
}
