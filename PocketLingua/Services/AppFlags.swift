import Foundation

/// Launch arguments used by the UI tests.
enum AppFlags {
    static func has(_ name: String) -> Bool { ProcessInfo.processInfo.arguments.contains(name) }

    static var resetData: Bool { has("-resetData") }
    static var sampleData: Bool { has("-sampleData") }

    /// Always false in Release builds: mock output must never reach a user.
    static var mockTranslation: Bool {
        #if DEBUG
        return has("-mockTranslation")
        #else
        return false
        #endif
    }

    static var samplePhoto: Bool { mockTranslation && has("-samplePhoto") }
    static var quotaUsedUp: Bool { mockTranslation && has("-quotaUsedUp") }
}
