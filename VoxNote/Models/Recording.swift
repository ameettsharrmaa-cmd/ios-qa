import Foundation

struct Recording: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var fileName: String
    var createdAt = Date()
    var duration: TimeInterval = 0
    var transcript: String?
    var imported = false

    // Added later. All optional, so index files written by older versions still load.
    var folderID: UUID?
    /// Transcript split into timed lines. Nil for older transcripts and when the recogniser gave no times.
    var lines: [TranscriptLine]?
    var summary: String?
    var todos: [TodoItem]?
    var notesSource: NotesSource?
    /// 0…1 loudness samples read from the audio file. Nil until measured, empty if the file can't be read.
    var levels: [Float]?

    /// Stored as the transcript when the recogniser heard nothing.
    static let noSpeech = "(No speech detected)"

    var wordCount: Int { transcript.map(Format.wordCount) ?? 0 }
    /// The transcript when it holds real words.
    var spokenText: String? {
        guard let t = transcript, t != Self.noSpeech, Format.wordCount(t) > 0 else { return nil }
        return t
    }
}

struct TranscriptLine: Codable, Hashable {
    var start: TimeInterval
    var text: String
}

struct TodoItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var done = false
}

/// Who wrote the summary, so the app can label it honestly.
enum NotesSource: String, Codable, Hashable {
    case appleIntelligence   // written by the on-device model
    case keySentences        // sentences copied from the transcript by simple rules
}

struct Folder: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var createdAt = Date()
}

/// Small pure helpers, unit-tested.
enum Format {
    /// 65 → "1:05", 3725 → "1:02:05".
    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func defaultTitle(date: Date = Date(), locale: Locale = Locale(identifier: "en_US")) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.dateFormat = "MMM d, h:mm a"
        return "Recording \(f.string(from: date))"
    }

    static func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    /// "9:12 · 35 words"
    static func details(_ r: Recording) -> String {
        let text: String
        if r.transcript == nil {
            text = "No text yet"
        } else if r.spokenText == nil {
            text = "No speech"
        } else {
            text = count(r.wordCount, "word")
        }
        return "\(duration(r.duration)) · \(text)"
    }

    static func count(_ n: Int, _ singular: String) -> String {
        n == 1 ? "1 \(singular)" : "\(n.formatted()) \(singular)s"
    }

    /// Summary and to-dos as plain text for copy and share.
    static func notesText(_ r: Recording) -> String {
        var parts: [String] = [r.title]
        if let s = r.summary, !s.isEmpty { parts.append(s) }
        if let todos = r.todos, !todos.isEmpty {
            parts.append(todos.map { ($0.done ? "[x] " : "[ ] ") + $0.text }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    /// Squeezes or stretches levels to a fixed number of bars, keeping the loudest value of each group.
    static func bars(_ levels: [Float], count: Int) -> [CGFloat] {
        guard count > 0 else { return [] }
        guard !levels.isEmpty else { return Array(repeating: 0.12, count: count) }
        return (0..<count).map { i in
            let from = min(i * levels.count / count, levels.count - 1)
            let to = min(max(from + 1, (i + 1) * levels.count / count), levels.count)
            return CGFloat(levels[from..<to].max() ?? 0)
        }
    }

    /// Title, transcript, summary and to-do search, case-insensitive.
    static func matches(_ r: Recording, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        if r.title.localizedCaseInsensitiveContains(q) { return true }
        if r.transcript?.localizedCaseInsensitiveContains(q) ?? false { return true }
        if r.summary?.localizedCaseInsensitiveContains(q) ?? false { return true }
        return r.todos?.contains { $0.text.localizedCaseInsensitiveContains(q) } ?? false
    }
}

/// Free users get a few transcripts to try the feature; Pro is unlimited.
/// Stored in UserDefaults (declared in PrivacyInfo.xcprivacy, reason CA92.1).
struct TranscriptQuota {
    static let freeLimit = 3
    private static let key = "transcriptsUsed"
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var used: Int { defaults.integer(forKey: Self.key) }
    var remaining: Int { max(0, Self.freeLimit - used) }
    func canUse(isPro: Bool) -> Bool { isPro || remaining > 0 }
    func record(isPro: Bool) { if !isPro { defaults.set(used + 1, forKey: Self.key) } }
    func reset() { defaults.removeObject(forKey: Self.key) }
}

/// Same idea for summaries: one use makes both the summary and the to-dos of a recording.
struct NotesQuota {
    static let freeLimit = 3
    private static let key = "notesUsed"
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var used: Int { defaults.integer(forKey: Self.key) }
    var remaining: Int { max(0, Self.freeLimit - used) }
    func canUse(isPro: Bool) -> Bool { isPro || remaining > 0 }
    func record(isPro: Bool) { if !isPro { defaults.set(used + 1, forKey: Self.key) } }
    func reset() { defaults.removeObject(forKey: Self.key) }
}
