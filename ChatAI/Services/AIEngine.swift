import Foundation
import FoundationModels

/// The only file that uses Apple's on-device Foundation Models framework.
@MainActor
final class FoundationEngine: ChatEngine {
    private var session: LanguageModelSession?
    private var instructions = InstructionComposer.base
    private var history: [ChatMessage] = []

    var availability: AIAvailability { Self.systemAvailability() }

    nonisolated static func systemAvailability() -> AIAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return .deviceNotEligible
            case .appleIntelligenceNotEnabled:
                return .appleIntelligenceNotEnabled
            case .modelNotReady:
                return .modelNotReady
            @unknown default:
                return .unknown
            }
        @unknown default:
            return .unknown
        }
    }

    func reset(instructions: String, history: [ChatMessage]) {
        self.instructions = instructions
        self.history = history
        session = makeSession()
    }

    private func makeSession() -> LanguageModelSession {
        let full: String = InstructionComposer.withHistory(instructions, history: history)
        return LanguageModelSession(instructions: full)
    }

    func stream(prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                do {
                    let reply = try await self.respond(to: prompt, allowFreshStart: true) { partial in
                        continuation.yield(partial)
                    }
                    self.history.append(ChatMessage(role: .user, text: prompt))
                    self.history.append(ChatMessage(role: .assistant, text: reply))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func respond(to prompt: String,
                         allowFreshStart: Bool,
                         onPartial: (String) -> Void) async throws -> String {
        let active = session ?? makeSession()
        session = active
        do {
            var latest = ""
            let responseStream = active.streamResponse(to: prompt)
            // iOS 26 SDK: each element is a snapshot whose `content` is the full text so far.
            for try await snapshot in responseStream {
                latest = snapshot.content
                onPartial(latest)
            }
            return latest
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize:
                guard allowFreshStart else { throw ChatEngineError.contextTooLong }
                // Start a fresh session that carries only a short summary of the chat, then retry once.
                session = makeSession()
                return try await respond(to: prompt, allowFreshStart: false, onPartial: onPartial)
            case .guardrailViolation, .refusal:
                throw ChatEngineError.guardrail
            case .unsupportedLanguageOrLocale:
                throw ChatEngineError.unsupportedLanguage
            case .rateLimited, .concurrentRequests:
                throw ChatEngineError.busy
            case .assetsUnavailable:
                throw ChatEngineError.unavailable
            default:
                throw ChatEngineError.generation(error.localizedDescription)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ChatEngineError {
            throw error
        } catch {
            throw ChatEngineError.generation(error.localizedDescription)
        }
    }
}

/// Picks the real engine or the mock (`-mockAI`, used by UI tests because the CI simulator has no model).
enum EngineFactory {
    static var arguments: [String] { ProcessInfo.processInfo.arguments }
    static var usesMock: Bool { arguments.contains("-mockAI") }

    static func currentAvailability() -> AIAvailability {
        usesMock ? MockEngine.launchAvailability(arguments) : FoundationEngine.systemAvailability()
    }

    @MainActor
    static func make() -> any ChatEngine {
        if usesMock {
            let delay: Double = arguments.contains("-mockSlow") ? 0.25 : 0.03
            return MockEngine(availability: MockEngine.launchAvailability(arguments), wordDelay: delay)
        }
        return FoundationEngine()
    }
}
