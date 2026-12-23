import Foundation

/// Free users get a few AI rewrites to try the feature; Pro is unlimited.
/// Stored in UserDefaults (declared in PrivacyInfo.xcprivacy, reason CA92.1).
struct AIUsage {
    static let freeLimit = 3
    static let key = "aiRewritesUsed"

    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var used: Int { defaults.integer(forKey: Self.key) }
    var remaining: Int { max(0, Self.freeLimit - used) }

    func canUse(isPro: Bool) -> Bool { isPro || remaining > 0 }

    func record(isPro: Bool) {
        guard !isPro else { return }
        defaults.set(used + 1, forKey: Self.key)
    }

    func reset() { defaults.removeObject(forKey: Self.key) }
}
