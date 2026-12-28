import Foundation
import Combine

/// Port of `TokenManager` (DataStore `auth_prefs`): the login token and the guest flag, in UserDefaults.
@MainActor
final class SessionStore: ObservableObject {
    static let tokenKey = "jwt_token"
    static let userIdKey = "user_id"
    static let emailKey = "user_email"
    static let guestModeKey = "guest_mode"
    static let allKeys = [tokenKey, userIdKey, emailKey, guestModeKey]

    private let defaults: UserDefaults

    @Published private(set) var token: String?
    @Published private(set) var userId: String?
    @Published private(set) var email: String?
    @Published private(set) var isGuestMode = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        read()
    }

    /// The session of the running app.
    static func live() -> SessionStore {
        LaunchSetup.prepare()
        let session = SessionStore()
        if LaunchSetup.skipLogin && !session.isLoggedIn() { session.setGuestMode(true) }
        return session
    }

    private func read() {
        token = defaults.string(forKey: SessionStore.tokenKey)
        userId = defaults.string(forKey: SessionStore.userIdKey)
        email = defaults.string(forKey: SessionStore.emailKey)
        isGuestMode = defaults.bool(forKey: SessionStore.guestModeKey)
    }

    func getToken() -> String? { token }

    func isGuest() -> Bool { isGuestMode }

    func saveAuth(token: String, userId: String, email: String) {
        defaults.set(token, forKey: SessionStore.tokenKey)
        defaults.set(userId, forKey: SessionStore.userIdKey)
        defaults.set(email, forKey: SessionStore.emailKey)
        defaults.set(false, forKey: SessionStore.guestModeKey)
        read()
    }

    /// Sets or clears guest mode. Turning it on also removes a saved login.
    func setGuestMode(_ enabled: Bool) {
        defaults.set(enabled, forKey: SessionStore.guestModeKey)
        if enabled {
            defaults.removeObject(forKey: SessionStore.tokenKey)
            defaults.removeObject(forKey: SessionStore.userIdKey)
            defaults.removeObject(forKey: SessionStore.emailKey)
        }
        read()
    }

    func clearAuth() {
        for key in SessionStore.allKeys { defaults.removeObject(forKey: key) }
        read()
    }

    func isLoggedIn() -> Bool { token != nil || isGuestMode }

    func hasServerAccess() -> Bool { token != nil && !isGuestMode }

    func bearer() -> String? {
        guard let token else { return nil }
        return "Bearer \(token)"
    }
}
