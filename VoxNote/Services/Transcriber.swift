import Foundation
import Speech

/// On-device speech-to-text.
enum Transcriber {
    enum Failure: LocalizedError {
        case notAuthorized, unavailable, failed(String)
        var errorDescription: String? {
            switch self {
            case .notAuthorized: return "Allow Speech Recognition in Settings to transcribe."
            case .unavailable: return "This iPhone can't turn this language into text right now. Try again later or choose another language."
            case .failed(let m): return m
            }
        }
    }

    /// The language chosen in Settings, or the phone's own.
    static var locale: Locale { Locale(identifier: SpeechLanguage.current) }

    static func authorize() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
    }

    static func transcribe(_ url: URL, locale: Locale = Transcriber.locale) async throws -> (text: String, lines: [TranscriptLine]?) {
        guard await authorize() else { throw Failure.notAuthorized }
        // Without on-device support Apple would transcribe on its servers, which the app promises never to do.
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else { throw Failure.unavailable }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = true // finished sentences arrive as partial results, see WordCollector
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = true
        let collector = WordCollector(recognizer: recognizer)
        let words: [TimedWord] = try await withCheckedThrowingContinuation { cont in
            _ = recognizer.recognitionTask(with: request) { result, error in
                collector.receive(result, error: error, continuation: cont)
            }
        }
        let space = SpeechLanguage.space(locale.identifier)
        return (words.map(\.text).joined(separator: space), TimedText.lines(from: words, space: space))
    }
}

/// Collects recognised words until the recogniser is done. Callbacks arrive one at a time on the main queue.
private final class WordCollector: @unchecked Sendable {
    private let recognizer: SFSpeechRecognizer // kept alive while the task runs
    private var words: [TimedWord] = []
    private var finished = false

    init(recognizer: SFSpeechRecognizer) { self.recognizer = recognizer }

    func receive(_ result: SFSpeechRecognitionResult?, error: Error?, continuation: CheckedContinuation<[TimedWord], Error>) {
        guard !finished else { return }
        if let error {
            finished = true
            continuation.resume(throwing: Transcriber.Failure.failed(error.localizedDescription))
            return
        }
        guard let result else { return }
        // Metadata marks a finished sentence. On some iOS versions the last result holds only the last sentence.
        if result.isFinal || result.speechRecognitionMetadata != nil {
            words = TimedText.merge(words, with: TimedText.words(from: result.bestTranscription))
        }
        if result.isFinal {
            finished = true
            continuation.resume(returning: words)
        }
    }
}

struct TimedWord: Equatable {
    var text: String
    var start: TimeInterval
    var duration: TimeInterval = 0
}

/// Pure helpers that turn recognised words into tappable lines.
enum TimedText {
    static func words(from t: SFTranscription) -> [TimedWord] {
        let full = t.formattedString as NSString
        let segments = t.segments
        return segments.indices.map { i in
            let segment = segments[i]
            let from = segment.substringRange.location
            let to = i + 1 < segments.count ? segments[i + 1].substringRange.location : full.length
            var text = segment.substring
            // Cut from the full text, which has the punctuation.
            if from != NSNotFound, to != NSNotFound, from < to, to <= full.length {
                text = full.substring(with: NSRange(location: from, length: to - from))
            }
            return TimedWord(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                             start: segment.timestamp, duration: segment.duration)
        }
    }

    /// The new result replaces everything from its first word on; earlier words stay.
    static func merge(_ old: [TimedWord], with new: [TimedWord]) -> [TimedWord] {
        guard let first = new.first else { return old }
        return old.filter { $0.start < first.start - 0.01 } + new
    }

    /// Lines end at a sentence end, a long pause or 30 words. Nil when the words carry no usable times.
    static func lines(from words: [TimedWord], space: String = " ") -> [TranscriptLine]? {
        guard words.count > 1, words.contains(where: { $0.start > 0 }) else { return nil }
        for i in 1..<words.count where words[i].start < words[i - 1].start { return nil }
        var result: [TranscriptLine] = []
        var current: [TimedWord] = []
        for (i, word) in words.enumerated() {
            current.append(word)
            let isLast = i == words.count - 1
            let pause = isLast ? 0 : words[i + 1].start - (word.start + word.duration)
            let sentenceEnd = word.text.last.map { ".?!。？！".contains($0) } ?? false
            if isLast || (sentenceEnd && current.count >= 3) || pause > 1.5 || current.count >= 30 {
                result.append(TranscriptLine(start: current[0].start, text: current.map(\.text).joined(separator: space)))
                current = []
            }
        }
        return result
    }

    /// The line being spoken at `time`.
    static func index(at time: TimeInterval, in lines: [TranscriptLine]) -> Int? {
        lines.lastIndex { $0.start <= time + 0.05 }
    }
}
