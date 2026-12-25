import AVFoundation
import Foundation
import NaturalLanguage

/// One sentence to speak. `unit` is the page (PDF) or paragraph (reader mode) it belongs to,
/// and `range` is its NSRange inside that unit's text, used for highlighting.
struct SpeechSegment: Equatable {
    let index: Int
    let unit: Int
    let range: NSRange
    let text: String
}

enum SpeechSettings {
    static let speedKey = "speech.speed"
    static let voiceKey = "speech.voice"
    static let speeds: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    /// Maps a user-facing speed multiplier to an AVSpeechUtterance rate.
    static func rate(forSpeed speed: Double) -> Float {
        let base = AVSpeechUtteranceDefaultSpeechRate
        let value = base * Float(max(speed, 0.1).squareRoot())
        return min(max(value, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }

    static func speedLabel(_ speed: Double) -> String {
        speed == speed.rounded() ? "\(Int(speed))×" : String(format: "%g×", speed)
    }

    static var speed: Double {
        let v = UserDefaults.standard.double(forKey: speedKey)
        return v > 0 ? v : 1
    }

    static var voiceIdentifier: String? {
        guard let v = UserDefaults.standard.string(forKey: voiceKey), !v.isEmpty else { return nil }
        return v
    }

    /// The language a text is written in ("en", "hi"), or nil when it isn't clear. Pure, unit-tested.
    static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1500)))
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.key != .undetermined, best.value > 0.7 else { return nil }
        return languagePart(best.key.rawValue)
    }

    /// "en-US" → "en".
    static func languagePart(_ code: String) -> String { String(code.prefix { $0 != "-" }) }

    /// The chosen voice, or one that speaks the document's language: an English voice can't read a Hindi text.
    static func voice(for text: String) -> AVSpeechSynthesisVoice? {
        let phone = AVSpeechSynthesisVoice.currentLanguageCode()
        let chosen = voiceIdentifier.flatMap { AVSpeechSynthesisVoice(identifier: $0) }
        guard let detected = language(of: text) else { return chosen ?? AVSpeechSynthesisVoice(language: phone) }
        if let chosen, languagePart(chosen.language) == detected { return chosen }
        if languagePart(phone) == detected { return AVSpeechSynthesisVoice(language: phone) }
        let match = AVSpeechSynthesisVoice.speechVoices().first { languagePart($0.language) == detected }
        return match.flatMap { AVSpeechSynthesisVoice(language: $0.language) } ?? chosen ?? AVSpeechSynthesisVoice(language: phone)
    }

    /// The sentence to go to when skipping, kept inside the queue. Pure, unit-tested.
    static func skipTarget(from index: Int, by delta: Int, count: Int) -> Int {
        min(max(0, index + delta), max(0, count - 1))
    }

    /// Splits each unit's text into sentences. Pure, unit-tested.
    static func segments(units: [(unit: Int, text: String)]) -> [SpeechSegment] {
        var out: [SpeechSegment] = []
        for entry in units {
            let ns = entry.text as NSString
            for range in SentenceSplitter.ranges(in: entry.text) {
                let sentence = ns.substring(with: range)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sentence.isEmpty else { continue }
                out.append(SpeechSegment(index: out.count, unit: entry.unit, range: range, text: sentence))
            }
        }
        return out
    }
}

/// Read aloud with AVSpeechSynthesizer, one utterance per sentence so the current sentence
/// can be highlighted.
@MainActor
final class SpeechReader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var isActive = false
    @Published private(set) var isPaused = false
    @Published private(set) var current: SpeechSegment?
    /// A short message for the viewer to show (for example, when there is nothing to read).
    @Published var notice: String?

    private let synthesizer = AVSpeechSynthesizer()
    private var segments: [SpeechSegment] = []
    private var utterances: [AVSpeechUtterance] = []
    private var lookup: [ObjectIdentifier: Int] = [:]
    /// Gives the sentences from a page or paragraph on, so reading goes on after the queued part.
    private var more: ((Int) -> [SpeechSegment])?
    /// A phone call stopped the voice: it has to be started again instead of continued.
    private var interrupted = false
    private var resumeAfterInterruption = false

    override init() {
        super.init()
        synthesizer.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
    }

    func speak(_ newSegments: [SpeechSegment], from start: Int = 0, more: ((Int) -> [SpeechSegment])? = nil) {
        guard !newSegments.isEmpty, newSegments.indices.contains(start) else {
            stop()
            notice = "There's no readable text here."
            return
        }
        // The audio session stays on: with the screen locked it might not start again.
        halt()
        segments = newSegments
        self.more = more
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)

        let voice = SpeechSettings.voice(for: newSegments[start...].prefix(20).map(\.text).joined(separator: " "))
        let rate = SpeechSettings.rate(forSpeed: SpeechSettings.speed)
        for i in start..<newSegments.count {
            let utterance = AVSpeechUtterance(string: newSegments[i].text)
            utterance.rate = rate
            utterance.voice = voice
            utterance.postUtteranceDelay = 0.04
            lookup[ObjectIdentifier(utterance)] = i
            utterances.append(utterance)
            synthesizer.speak(utterance)
        }
        isActive = true
        isPaused = false
        current = newSegments[start]
    }

    /// Re-queues the remaining sentences, e.g. after the speed or voice changed.
    func restartWithNewSettings() {
        guard isActive, let current, let i = segments.firstIndex(of: current) else { return }
        let remaining = segments
        speak(remaining, from: i, more: more)
    }

    /// How many sentences are queued, for the player's progress.
    var sentenceCount: Int { segments.count }

    /// Share of the queued sentences that is done (0...1).
    var progress: Double {
        guard let current, !segments.isEmpty else { return 0 }
        return Double(current.index + 1) / Double(segments.count)
    }

    /// Jumps back or forward by whole sentences and keeps reading from there.
    func skip(by delta: Int) {
        guard isActive, let current else { return }
        let target = SpeechSettings.skipTarget(from: current.index, by: delta, count: segments.count)
        let queue = segments
        speak(queue, from: target, more: more)
    }

    func togglePause() {
        guard isActive else { return }
        if isPaused {
            if interrupted {
                restartWithNewSettings()
                return
            }
            synthesizer.continueSpeaking()
            isPaused = false
        } else {
            synthesizer.pauseSpeaking(at: .word)
            isPaused = true
        }
    }

    func stop() {
        let wasActive = isActive
        halt()
        isActive = false
        current = nil
        if wasActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    /// Silences the voice and empties the queue.
    private func halt() {
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isPaused = false
        segments = []
        utterances = []
        lookup = [:]
        more = nil
        interrupted = false
        resumeAfterInterruption = false
    }

    private func interruptionBegan() {
        guard isActive else { return }
        interrupted = true
        guard !isPaused else { return }
        synthesizer.pauseSpeaking(at: .immediate)
        isPaused = true
        resumeAfterInterruption = true
    }

    private func interruptionEnded(shouldResume: Bool) {
        guard isActive, resumeAfterInterruption else { return }
        resumeAfterInterruption = false
        if shouldResume { restartWithNewSettings() } // reads the sentence again from its start
    }

    @objc nonisolated private func audioInterrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        let began = type == .began, shouldResume = options.contains(.shouldResume)
        Task { @MainActor [weak self] in
            if began { self?.interruptionBegan() } else { self?.interruptionEnded(shouldResume: shouldResume) }
        }
    }

    private func started(_ key: ObjectIdentifier) {
        guard let i = lookup[key], segments.indices.contains(i) else { return }
        current = segments[i]
    }

    private func finished(_ key: ObjectIdentifier) {
        guard let i = lookup[key], i == segments.count - 1 else { return }
        if let more {
            let next = more(segments[i].unit + 1)
            if !next.isEmpty {
                speak(next, more: more)
                return
            }
        }
        stop()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.started(key) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.finished(key) }
    }
}
