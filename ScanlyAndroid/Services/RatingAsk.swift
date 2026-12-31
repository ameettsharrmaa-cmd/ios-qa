import StoreKit
import UIKit

/// Asks for a rating with Apple's own small window: once per app version, after the second document that was
/// really saved or printed. Nothing depends on the answer, and Apple may choose not to show the window.
@MainActor
enum RatingAsk {
    nonisolated static let needed = 2

    /// Counts one finished document. True when this is the moment to ask.
    nonisolated static func countAndCheck(version: String, defaults: UserDefaults = .standard) -> Bool {
        let done = defaults.integer(forKey: PrefKeys.finishedDocs) + 1
        defaults.set(done, forKey: PrefKeys.finishedDocs)
        guard done >= needed, defaults.string(forKey: PrefKeys.ratingAsked) != version else { return false }
        defaults.set(version, forKey: PrefKeys.ratingAsked)
        return true
    }

    static func documentFinished() {
        // Test runs save many files: Apple's window would cover the screen.
        if LaunchSetup.resetData || LaunchSetup.noExternal { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
        guard countAndCheck(version: version) else { return }
        Task { @MainActor in
            // After the "Saved" message, and never over another screen.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard await ScreenReady.wait() else { return }
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return }
            AppStore.requestReview(in: scene)
        }
    }
}
