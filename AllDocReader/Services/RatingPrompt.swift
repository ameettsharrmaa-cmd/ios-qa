import Foundation

/// When to ask for a rating with Apple's own dialog: after the third file that was saved or converted without a
/// problem, once per app version, and only on Home, never in the middle of a task.
@MainActor
enum RatingPrompt {
    static let needed = 3
    private static let countKey = "rating_successes"
    private static let versionKey = "rating_asked_version"
    /// Set by a success in this run of the app, so the dialog never greets someone who has just opened the app.
    private static var freshSuccess = false

    /// Tests must not be interrupted by a system dialog.
    static var isTestRun: Bool {
        LaunchSetup.resetData || LaunchSetup.sampleData || LaunchSetup.mockPicker || LaunchSetup.realDocs
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1"
    }

    static func recordSuccess(defaults: UserDefaults = .standard) {
        defaults.set(defaults.integer(forKey: countKey) + 1, forKey: countKey)
        freshSuccess = true
    }

    /// True at most once per version. The caller then shows the dialog.
    static func takeTurn(defaults: UserDefaults = .standard, version: String) -> Bool {
        guard freshSuccess, defaults.integer(forKey: countKey) >= needed,
              defaults.string(forKey: versionKey) != version else { return false }
        freshSuccess = false
        defaults.set(version, forKey: versionKey)
        defaults.set(0, forKey: countKey)
        return true
    }
}
