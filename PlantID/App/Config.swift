import Foundation

/// Server settings for the identification proxy (see server/README.md).
/// The Pl@ntNet API key lives only on the server; the app never sees it.
enum Config {
    /// TODO before release: point this at the deployed proxy (e.g. https://plantid.appryze.in).
    static let apiBaseURL = URL(string: "https://plantid.appryze.in")!
    /// Must match APP_TOKEN in the server's .env. Not a real secret, just abuse friction.
    /// TODO before release: replace with the value set on the server.
    static let appToken = "replace-with-server-app-token"
    /// Free plan limits.
    static let freeIdentificationsPerDay = 3
    static let freeGardenPlants = 3
}
