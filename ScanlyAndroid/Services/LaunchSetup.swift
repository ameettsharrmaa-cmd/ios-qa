import Foundation

/// Launch arguments used by the tests, read in one place.
enum LaunchSetup {
    private static let arguments = ProcessInfo.processInfo.arguments

    /// Deletes every stored document, page, signature, export and setting.
    static let resetData = arguments.contains("-resetData")
    /// Adds three invented documents.
    static let sampleData = arguments.contains("-sampleData")
    /// Starts on the main screen instead of onboarding.
    static let skipOnboarding = arguments.contains("-skipOnboarding")
    /// The simulator has no camera: scanner, gallery, OCR picker and QR camera deliver invented content.
    static let sampleScan = arguments.contains("-sampleScan")
    /// Test runs: the three plans are always listed with their fallback prices anyway; with this switch
    /// "Restore purchases" also does not ask the App Store to sign in.
    static let mockPlans = arguments.contains("-mockPlans")

    /// Imports every picture of the bundled `RealDocs` folder (CI only) as its own document.
    static let realDocs = arguments.contains("-realDocs")
    /// Shows the QR screen's "camera permission is required" state.
    static let denyCamera = arguments.contains("-denyCamera")
    /// Links that would leave the app (Terms, Privacy, Manage subscription, Open a scanned link, Settings)
    /// show a toast with the address instead.
    static let noExternal = arguments.contains("-noExternal")

    /// Test runs: Save opens the real Files "choose where to save" screen even with `-noExternal`.
    static let realSavePicker = arguments.contains("-realSavePicker")

    /// The whole app is free: every tool is open, and no paywall, PRO chip or purchase row is shown.
    /// The subscription code stays in the app; `-paidPlans` (tests) switches the paid plans back on.
    static let allFree = !arguments.contains("-paidPlans")

    /// Premium without a purchase. Debug builds only.
    static var forcePro: Bool {
        #if DEBUG
        return arguments.contains("-forcePro")
        #else
        return false
        #endif
    }

    /// True in a test run: messages stay longer, because a slow Mac needs seconds to look at the screen.
    static var slowMessages: Bool { resetData }

    /// Runs before the stores are made.
    static func prepareDefaults() {
        if resetData { UserPrefs.wipe() }
        if skipOnboarding { UserDefaults.standard.set(true, forKey: PrefKeys.onboardingDone) }
    }
}
