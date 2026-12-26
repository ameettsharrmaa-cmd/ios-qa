import Foundation
import Combine

enum AuthUiState: Equatable {
    case idle
    case loading
    case success(isGuest: Bool)
    case error(String)
    case loggedOut
}

/// Port of `AuthViewModel`: login, register, skip, logout.
@MainActor
final class AuthModel: ObservableObject {
    @Published private(set) var state: AuthUiState = .idle

    private let api: BackendAPI
    private let session: SessionStore

    init(api: BackendAPI, session: SessionStore) {
        self.api = api
        self.session = session
    }

    func checkAuthState() {
        if session.hasServerAccess() {
            state = .success(isGuest: false)
        } else if session.isGuest() {
            state = .success(isGuest: true)
        } else {
            state = .idle
        }
    }

    func login(email: String, password: String) async {
        if isBlank(email) || isBlank(password) {
            state = .error("Email and password are required")
            return
        }
        state = .loading
        do {
            let request = LoginRequest(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            let response = try await api.login(request)
            if response.isSuccessful {
                if let body = response.body {
                    session.saveAuth(token: body.token, userId: body.userId, email: body.email)
                    state = .success(isGuest: false)
                } else {
                    state = .error("Empty response from server")
                }
            } else {
                switch response.code {
                case 401: state = .error("Invalid email or password")
                case 400: state = .error("Bad request")
                default: state = .error("Login failed (\(response.code))")
                }
            }
        } catch {
            state = .error("Cannot reach server: \(error.localizedDescription)")
        }
    }

    func register(email: String, password: String, username: String) async {
        if isBlank(email) || isBlank(password) || isBlank(username) {
            state = .error("All fields are required")
            return
        }
        if password.utf16.count < 6 {
            state = .error("Password must be at least 6 characters")
            return
        }
        state = .loading
        do {
            let request = RegisterRequest(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password,
                                          username: username.trimmingCharacters(in: .whitespacesAndNewlines))
            let response = try await api.register(request)
            if response.isSuccessful {
                if let body = response.body {
                    session.saveAuth(token: body.token, userId: body.userId, email: body.email)
                    state = .success(isGuest: false)
                } else {
                    state = .error("Empty response from server")
                }
            } else {
                switch response.code {
                case 400: state = .error("Email already registered or invalid input")
                default: state = .error("Registration failed (\(response.code))")
                }
            }
        } catch {
            state = .error("Cannot reach server: \(error.localizedDescription)")
        }
    }

    func skipLogin() {
        session.setGuestMode(true)
        state = .success(isGuest: true)
    }

    func logout() {
        session.clearAuth()
        state = .loggedOut
    }

    func clearError() {
        if case .error = state { state = .idle }
    }

    private func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
