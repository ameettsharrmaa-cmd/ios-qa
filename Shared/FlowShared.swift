import Foundation

/// Code shared by the app and the SayNeat Keyboard extension (compiled into both targets).
enum FlowShared {
    static let appGroup = "group.com.digitalamit4.flowai"
    /// Free users see this many recent dictations in the keyboard.
    static let freeKeyboardItems = 3
    static let proKey = "flow.isPro"

    /// The shared App Group folder. Falls back to the app's own Application Support folder when the
    /// App Group isn't provisioned (for example unsigned simulator builds in CI).
    static func containerURL() -> URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            return url.appendingPathComponent("FlowAI", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("FlowAI", isDirectory: true)
    }

    static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }
}

/// Output styles. Clean is free; the rest are Pro.
enum FlowStyle: String, Codable, CaseIterable, Identifiable {
    case clean, formal, casual, email, bullets, message

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clean: return "Clean"
        case .formal: return "Formal"
        case .casual: return "Casual"
        case .email: return "Email"
        case .bullets: return "Bullets"
        case .message: return "Message"
        }
    }

    var icon: String {
        switch self {
        case .clean: return "sparkles"
        case .formal: return "briefcase"
        case .casual: return "face.smiling"
        case .email: return "envelope"
        case .bullets: return "list.bullet"
        case .message: return "message"
        }
    }

    var isPro: Bool { self != .clean }
}

/// One polished dictation.
struct DictationEntry: Codable, Identifiable, Hashable {
    var id: UUID
    var created: Date
    var raw: String
    var polished: String
    var style: FlowStyle
    var words: Int

    init(id: UUID = UUID(), created: Date = Date(), raw: String, polished: String, style: FlowStyle, words: Int) {
        self.id = id
        self.created = created
        self.raw = raw
        self.polished = polished
        self.style = style
        self.words = words
    }

    /// Saved at the weekly limit: only what was said, not polished.
    var isRaw: Bool { words == 0 && raw == polished }

    var label: String { isRaw ? "Raw transcript" : style.title }
}
