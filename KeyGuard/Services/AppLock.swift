import Foundation
import LocalAuthentication

/// Optional Face ID / passcode lock. Off by default; when on, the app locks every time it goes
/// to the background.
@MainActor
final class AppLock: ObservableObject {
    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: "lockEnabled") }
    }
    @Published private(set) var locked: Bool
    @Published var lastError: String?
    private var asking = false

    init() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetData") { UserDefaults.standard.removeObject(forKey: "lockEnabled") }
        var on = UserDefaults.standard.bool(forKey: "lockEnabled")
        #if DEBUG
        if args.contains("-showLock") { on = true }
        #endif
        enabled = on
        locked = on
    }

    var biometryName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Passcode"
        }
    }

    /// The device must have a passcode for the lock to mean anything.
    var available: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    func lockIfNeeded() { if enabled { locked = true } }

    func unlock() async {
        guard locked, !asking else { return }
        asking = true
        defer { asking = false }
        lastError = nil
        let ctx = LAContext()
        ctx.localizedFallbackTitle = "Use Passcode"
        do {
            if try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your codes") {
                locked = false
            }
        } catch {
            switch (error as? LAError)?.code {
            case .userCancel?, .systemCancel?, .appCancel?: break
            case .passcodeNotSet?: lastError = "Set a passcode in iPhone Settings, then try again."
            default: lastError = "Couldn't unlock. Try again."
            }
        }
    }

    /// Turning the lock on asks for authentication first so nobody can lock you out by accident.
    func setEnabled(_ on: Bool) async {
        lastError = nil
        guard on else { enabled = false; return }
        let ctx = LAContext()
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            lastError = "Set a passcode on this iPhone first."
            return
        }
        if (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Turn on the app lock")) == true {
            enabled = true
        }
    }
}
