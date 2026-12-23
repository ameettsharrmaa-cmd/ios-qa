import Foundation
import Combine

/// What polishing needs from the rest of the app.
struct PolishContext {
    let isPro: Bool
    let terms: [DictionaryTerm]
    let polisher: FlowPolisher
    let history: FlowHistoryStore
    let usage: UsageStore
}

/// Drives one dictation: listen → transcribe live → polish → result card.
@MainActor
final class DictationController: ObservableObject {

    enum Phase: Equatable { case idle, listening, polishing, done }

    enum Outcome: Equatable {
        case polished(DictationEntry)
        case empty
        case limitReached
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var liveText = ""
    @Published private(set) var levels: [Float] = []
    @Published private(set) var startedAt: Date?
    @Published private(set) var current: DictationEntry?
    /// True when the free weekly limit stopped polishing; the card then shows the raw transcript.
    @Published private(set) var limitHit = false
    /// Listening ended without a tap, for example by a phone call. The screen then stops and polishes.
    @Published private(set) var endedByItself = false
    /// The text after a change by hand. Another style starts from it, so the change isn't lost.
    private(set) var editedText: String?

    let transcriber: LiveTranscriber

    init(mockSpeech: Bool = ProcessInfo.processInfo.arguments.contains("-mockSpeech")) {
        transcriber = LiveTranscriber(mock: mockSpeech)
        transcriber.onUpdate = { [weak self] text in self?.liveText = text }
        transcriber.onLevel = { [weak self] level in self?.push(level) }
        transcriber.onEnded = { [weak self] in
            if self?.phase == .listening { self?.endedByItself = true }
        }
    }

    private func push(_ level: Float) {
        levels.append(level)
        if levels.count > 48 { levels.removeFirst(levels.count - 48) }
    }

    private var canStart: Bool { phase == .idle || phase == .done }

    /// Returns an error message, or nil when listening started.
    func start(contextualStrings: [String]) async -> String? {
        guard canStart else { return nil }
        if !transcriber.isMock {
            guard await LiveTranscriber.requestPermissions() else {
                return LiveTranscriber.Failure.notAuthorized.errorDescription
            }
            guard canStart else { return nil } // something else began while iOS was asking
        }
        liveText = ""
        levels = []
        current = nil
        editedText = nil
        limitHit = false
        endedByItself = false
        do {
            try transcriber.start(contextualStrings: contextualStrings)
        } catch {
            transcriber.cancel()
            phase = .idle
            return error.localizedDescription
        }
        startedAt = Date()
        phase = .listening
        return nil
    }

    func stop(style: FlowStyle, context: PolishContext) async -> Outcome {
        guard phase == .listening else { return .empty }
        phase = .polishing
        let raw = await transcriber.stop().trimmingCharacters(in: .whitespacesAndNewlines)
        startedAt = nil
        liveText = raw
        guard !raw.isEmpty else {
            phase = .idle
            if let failure = transcriber.failure { return .failed(failure.localizedDescription) }
            return .empty
        }
        return await polish(raw: raw, style: style, context: context, replacing: nil)
    }

    func cancel() {
        transcriber.cancel()
        startedAt = nil
        phase = .idle
    }

    /// Polishes text (a new dictation, typed/imported text, or a re-style of `existing`).
    func polish(raw: String, style: FlowStyle, context c: PolishContext, replacing existing: DictationEntry?) async -> Outcome {
        let style: FlowStyle = (style.isPro && !c.isPro) ? .clean : style
        if !c.isPro && c.usage.isExhausted {
            let entry = existing ?? DictationEntry(raw: raw, polished: raw, style: .clean, words: 0)
            // Not polished, but what was said must not get lost.
            if existing == nil { c.history.add(entry) }
            current = entry
            limitHit = true
            phase = .done
            return .limitReached
        }
        limitHit = false
        phase = .polishing
        if existing == nil { editedText = nil }
        let text = await c.polisher.polish(raw, style: style, terms: c.isPro ? c.terms : [])
        guard !text.isEmpty else {
            phase = current == nil ? .idle : .done
            return .empty
        }
        let words = WordAllowance.countWords(text)
        c.usage.record(words)
        let entry: DictationEntry
        if var e = existing {
            e.polished = text
            e.style = style
            e.words = words
            entry = e
            c.history.update(entry)
        } else {
            entry = DictationEntry(raw: raw, polished: text, style: style, words: words)
            c.history.add(entry)
        }
        current = entry
        phase = .done
        return .polished(entry)
    }

    func saveEdit(_ text: String, history: FlowHistoryStore) {
        guard var e = current else { return }
        e.polished = text
        e.words = WordAllowance.countWords(text)
        current = e
        editedText = text
        if history.entry(e.id) != nil { history.update(e) }
    }

    func clear() {
        current = nil
        editedText = nil
        liveText = ""
        levels = []
        limitHit = false
        phase = .idle
    }
}

/// Set by `DictateIntent`; the home screen starts recording when it flips on.
@MainActor
final class DictationLaunch: ObservableObject {
    static let shared = DictationLaunch()
    @Published var pending = ProcessInfo.processInfo.arguments.contains("-startDictation")

    /// Text is being typed in a sheet. Starting now would throw it away, so the request is ignored.
    var isTyping = false

    func request() { pending = true }
}
