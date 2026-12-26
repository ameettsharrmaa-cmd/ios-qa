import Foundation

enum EntryType: String, CaseIterable, Hashable {
    case voice, written, dump
}

/// A single affirmation: a recorded voice note, a written passage or a freeform dump.
struct Entry: Identifiable, Equatable, Hashable {
    /// UUID string.
    var id: String
    var name: String
    var type: EntryType
    /// Body text for written and dump entries; nil for voice entries.
    var text: String?
    /// Absolute path of the audio file for voice entries, rebuilt on every read.
    var audioPath: String?
    var transcript: String?
    /// Audio length in milliseconds. 0 for text entries.
    var durationMs: Int
    /// Creation time as epoch milliseconds.
    var createdAt: Int
    var loopEnabled: Bool

    var isVoice: Bool { type == .voice }
    var isWritten: Bool { type == .written }
    var isDump: Bool { type == .dump }
    /// Written and dump entries can be edited in place.
    var isEditableText: Bool { type == .written || type == .dump }

    var wordCount: Int { Entry.wordCount(of: text ?? "") }

    static func wordCount(of text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    static func wordsLabel(_ count: Int) -> String {
        "\(count) \(count == 1 ? "word" : "words")"
    }

    /// The second line of a row on Home.
    var subtitle: String {
        let date = Format.date(createdAt)
        switch type {
        case .voice: return "\(Format.duration(durationMs))  ·  \(date)"
        case .written: return "\(Entry.wordsLabel(wordCount))  ·  \(date)"
        // Dumps stay neutral: just the date.
        case .dump: return date
        }
    }
}
