import Foundation

enum AppLinks {
    /// Apple's standard EULA — accepted by App Review as Terms of Use.
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// TODO before submission: host the privacy policy and put its public URL here.
    static let privacy = URL(string: "https://digitalamit4.github.io/plantid-legal/privacy.html")!
    /// Identification data provider (credited in the results screen).
    static let plantnet = URL(string: "https://plantnet.org")!
}
