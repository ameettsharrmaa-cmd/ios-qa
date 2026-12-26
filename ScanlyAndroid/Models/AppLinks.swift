import Foundation

enum AppLinks {
    /// Apple's standard EULA, accepted by App Review as Terms of Use.
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let privacy = URL(string: "https://digitalamit4.github.io/scanlyandroid-legal/privacy.html")!
    /// The App Store page where subscriptions are managed.
    static let manageSubscriptions = "https://apps.apple.com/account/subscriptions"
}
