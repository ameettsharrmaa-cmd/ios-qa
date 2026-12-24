import Foundation

/// App-level view of whether the on-device model can be used. Mapped from FoundationModels in AIEngine.swift.
enum AIAvailability: Equatable {
    case available
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unknown

    var isAvailable: Bool { self == .available }

    var title: String {
        switch self {
        case .available: return "Ready"
        case .deviceNotEligible: return "This iPhone can't run Chat AI"
        case .appleIntelligenceNotEnabled: return "Turn on Apple Intelligence"
        case .modelNotReady: return "Getting the model ready"
        case .unknown: return "AI isn't available right now"
        }
    }

    var message: String {
        switch self {
        case .available:
            return "The on-device model is ready."
        case .deviceNotEligible:
            return "Needs an iPhone with Apple Intelligence: iPhone 15 Pro or newer."
        case .appleIntelligenceNotEnabled:
            return "Chat AI uses Apple Intelligence on your iPhone. Open Settings › Apple Intelligence & Siri, turn on Apple Intelligence, then come back."
        case .modelNotReady:
            return "Apple Intelligence is still downloading or getting ready. Keep your iPhone on Wi-Fi and charging, then check again in a few minutes."
        case .unknown:
            return "The on-device model isn't available at the moment. Please try again later."
        }
    }

    var icon: String {
        switch self {
        case .available: return "checkmark.seal.fill"
        case .deviceNotEligible: return "iphone.slash"
        case .appleIntelligenceNotEnabled: return "gearshape.fill"
        case .modelNotReady: return "arrow.down.circle.fill"
        case .unknown: return "exclamationmark.triangle.fill"
        }
    }
}

enum ChatEngineError: Error, Equatable {
    case contextTooLong
    case guardrail
    case unavailable
    case unsupportedLanguage
    case busy
    case generation(String)

    static let genericMessage = "Something went wrong. Please try again."
    static let textTooLongMessage = "This text is too long. Try again with a shorter part of it."

    var friendlyMessage: String {
        switch self {
        case .contextTooLong:
            return "This chat got too long for the on-device model. Start a new chat to keep going."
        case .guardrail:
            return "I can't help with that request. Try rephrasing it."
        case .unavailable:
            return "The on-device model isn't available right now."
        case .unsupportedLanguage:
            return "This language isn't supported yet. Try asking in another language."
        case .busy:
            return "Your iPhone is busy right now. Wait a moment and try again."
        case .generation:
            return Self.genericMessage
        }
    }
}

/// Everything the UI needs from a language model. The real one is `FoundationEngine` (AIEngine.swift);
/// `MockEngine` is used with `-mockAI` and in unit tests.
@MainActor
protocol ChatEngine: AnyObject {
    var availability: AIAvailability { get }
    /// Starts a fresh session with these instructions, carrying a short summary of `history`.
    func reset(instructions: String, history: [ChatMessage])
    /// Streams snapshots: each element is the full reply text so far.
    func stream(prompt: String) -> AsyncThrowingStream<String, Error>
}
