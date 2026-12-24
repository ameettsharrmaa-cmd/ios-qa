import AppIntents

/// "Start SayNeat dictation": opens the app straight into recording.
/// Works from Shortcuts, Siri, the Action Button and (via a Shortcuts control) Control Center.
struct DictateIntent: AppIntent {
    static let title: LocalizedStringResource = "Start SayNeat dictation"
    static let description = IntentDescription("Opens SayNeat and starts listening right away.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DictationLaunch.shared.request()
        return .result()
    }
}

struct FlowAIShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: DictateIntent(),
            phrases: [
                "Start \(.applicationName) dictation",
                "Dictate with \(.applicationName)",
            ],
            shortTitle: "Dictate",
            systemImageName: "waveform"
        )
    }
}
