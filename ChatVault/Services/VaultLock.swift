import Foundation
import LocalAuthentication
import SwiftUI
import UIKit

/// Face ID / Touch ID / passcode lock. Locks when the app goes to the background and hides the
/// app-switcher preview while the lock is on.
@MainActor
final class VaultLock: ObservableObject {
    static let enabledKey = "vaultLockEnabled"

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.enabledKey) }
    }
    @Published var isLocked: Bool
    @Published var authenticating = false
    /// Why the vault can't be opened.
    @Published var problem: String?

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        if arguments.contains("-resetData") { UserDefaults.standard.removeObject(forKey: Self.enabledKey) }
        let on = UserDefaults.standard.bool(forKey: Self.enabledKey)
        enabled = on
        isLocked = on
    }

    var methodName: String {
        let ctx = LAContext()
        var error: NSError?
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "Passcode"
        }
    }

    var canAuthenticate: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    /// Biometrics with the device passcode as fallback.
    func authenticate(reason: String) async -> Bool {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        authenticating = true
        defer { authenticating = false }
        do {
            return try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }

    func unlock() async {
        guard isLocked, !authenticating else { return }
        problem = canAuthenticate ? nil : "Set a passcode in iPhone Settings, then try again."
        if await authenticate(reason: "Unlock your chat vault") { isLocked = false }
    }

    func lockIfEnabled() {
        if enabled { isLocked = true }
    }
}

/// A window above everything (sheets included) that covers the app while locked or in the app switcher.
final class CVCoverWindow {
    private var window: UIWindow?

    @MainActor
    func show(_ content: AnyView) {
        if let window {
            window.isHidden = false
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let w = UIWindow(windowScene: scene)
        w.windowLevel = UIWindow.Level.alert + 1
        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .clear
        w.rootViewController = host
        w.isHidden = false
        window = w
    }

    @MainActor
    func hide() {
        window?.isHidden = true
        window = nil
    }
}
