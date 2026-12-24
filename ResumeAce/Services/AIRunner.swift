import SwiftUI

/// Runs one writing request at a time and applies the free limit: past it, the paywall opens instead.
@MainActor
final class AIRunner: ObservableObject {
    @Published private(set) var working = false
    @Published var showPaywall = false

    /// `action` returns whether it changed anything: a rewrite that did nothing is free.
    func run(isPro: Bool, _ action: @escaping @MainActor () async -> Bool) {
        guard !working else { return }
        let usage = AIUsage()
        guard usage.canUse(isPro: isPro) else { showPaywall = true; return }
        working = true
        Task {
            if await action() { usage.record(isPro: isPro) }
            working = false
        }
    }
}
