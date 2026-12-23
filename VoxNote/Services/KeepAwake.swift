import UIKit

/// Keeps the screen on while something runs. Recording and transcribing can overlap, so the first one
/// that ends must not let the phone sleep under the other.
@MainActor
enum KeepAwake {
    private(set) static var reasons: Set<String> = []

    static func set(_ reason: String, _ on: Bool) {
        if on { reasons.insert(reason) } else { reasons.remove(reason) }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}

/// Asks iOS for a little more time, so saving can finish when the app is left at that moment.
@MainActor
final class ExtraTime {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
