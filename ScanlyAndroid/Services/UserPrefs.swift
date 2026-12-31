import Foundation

/// The saved settings, kept in UserDefaults.
enum PrefKeys {
    static let onboardingDone = "onboarding_done"
    /// Not in the Android app: the printer steps were shown before the first print.
    static let printHelpSeen = "print_help_seen"
    /// Documents saved or printed so far, and the app version that already asked for a rating.
    static let finishedDocs = "finished_docs"
    static let ratingAsked = "rating_asked_version"
    static let all = [onboardingDone, printHelpSeen, finishedDocs, ratingAsked]
}

@MainActor
final class UserPrefs: ObservableObject {

    @Published private(set) var onboardingDone: Bool
    @Published private(set) var printHelpSeen: Bool

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        onboardingDone = defaults.bool(forKey: PrefKeys.onboardingDone)
        printHelpSeen = defaults.bool(forKey: PrefKeys.printHelpSeen)
    }

    func setPrintHelpSeen() {
        defaults.set(true, forKey: PrefKeys.printHelpSeen)
        printHelpSeen = true
    }

    func setOnboardingDone() {
        defaults.set(true, forKey: PrefKeys.onboardingDone)
        onboardingDone = true
    }

    nonisolated static func wipe(_ defaults: UserDefaults = .standard) {
        for key in PrefKeys.all { defaults.removeObject(forKey: key) }
    }
}
