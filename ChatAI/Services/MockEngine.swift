import Foundation

/// A deterministic stand-in for the on-device model. Used with `-mockAI` and by unit tests.
@MainActor
final class MockEngine: ChatEngine {
    var availability: AIAvailability
    let wordDelay: Double
    var failure: ChatEngineError?
    private(set) var resetCount = 0
    private(set) var lastInstructions = ""
    private(set) var prompts: [String] = []

    init(availability: AIAvailability = .available, wordDelay: Double = 0, failure: ChatEngineError? = nil) {
        self.availability = availability
        self.wordDelay = wordDelay
        self.failure = failure
    }

    nonisolated static func launchAvailability(_ arguments: [String]) -> AIAvailability {
        arguments.contains("-mockUnavailable") ? .appleIntelligenceNotEnabled : .available
    }

    nonisolated static func reply(to prompt: String, hasDocument: Bool) -> String {
        let firstLine = prompt.components(separatedBy: .newlines).first ?? prompt
        let topic = String(firstLine.trimmingCharacters(in: .whitespaces).prefix(60))
        let lead = hasDocument ? "Based on your document, here is" : "Here is"
        return "\(lead) a short answer about **\(topic)**.\n\n- The key idea in one line.\n- A practical next step.\n- One thing worth double-checking.\n\nWant me to go deeper on any point?"
    }

    func reset(instructions: String, history: [ChatMessage]) {
        resetCount += 1
        lastInstructions = instructions
    }

    func stream(prompt: String) -> AsyncThrowingStream<String, Error> {
        prompts.append(prompt)
        let reply = Self.reply(to: prompt, hasDocument: lastInstructions.contains(InstructionComposer.documentMarker))
        let words: [String] = reply.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let delay = wordDelay
        let failure = failure
        return AsyncThrowingStream { continuation in
            let task = Task {
                var text = ""
                for (index, word) in words.enumerated() {
                    if Task.isCancelled { break }
                    text += (index == 0 ? "" : " ") + word
                    continuation.yield(text)
                    if let failure, index == 2 {
                        continuation.finish(throwing: failure)
                        return
                    }
                    if delay > 0 {
                        let nanos = UInt64(delay * 1_000_000_000)
                        try? await Task.sleep(nanoseconds: nanos)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
