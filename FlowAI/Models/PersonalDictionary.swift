import Foundation
import Combine

/// A word or name that must always be spelled one way, plus how it tends to be misheard.
struct DictionaryTerm: Codable, Identifiable, Hashable {
    var id: UUID
    var term: String
    var soundsLike: [String]

    init(id: UUID = UUID(), term: String, soundsLike: [String] = []) {
        self.id = id
        self.term = term
        self.soundsLike = soundsLike
    }
}

/// Pure replace-map logic. Tested.
enum PersonalDictionary {
    /// Rewrites every whole-word match of a term (any case) or one of its variants to the term's spelling.
    static func apply(_ terms: [DictionaryTerm], to text: String) -> String {
        var out = text
        for t in terms {
            let target = t.term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { continue }
            var variants = t.soundsLike
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            variants.append(target)
            // Longest first, so "grad exa" wins over "exa".
            for v in variants.sorted(by: { $0.count > $1.count }) {
                out = replaceWholeWord(v, with: target, in: out)
            }
        }
        return out
    }

    static func replaceWholeWord(_ word: String, with replacement: String, in text: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: word).replacingOccurrences(of: " ", with: "\\s+")
        let pattern = "(?<![\\p{L}\\p{N}])" + escaped + "(?![\\p{L}\\p{N}])"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return re.stringByReplacingMatches(in: text, options: [], range: range,
                                           withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }

    /// Hints for the speech recognizer.
    static func contextualStrings(_ terms: [DictionaryTerm]) -> [String] {
        terms.map { $0.term.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// "a naya, ananya" → ["a naya", "ananya"].
    static func parseVariants(_ s: String) -> [String] {
        s.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

@MainActor
final class DictionaryStore: ObservableObject {
    @Published private(set) var terms: [DictionaryTerm] = []
    let fileURL: URL
    /// The saved words exist but can't be read yet, so they must not be replaced.
    private var isLocked = false

    init(directory: URL? = nil) {
        let dir = directory ?? FlowShared.containerURL()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = Self.fileURL(in: dir)
        load()
    }

    private func load() {
        switch SavedFile<[DictionaryTerm]>(fileURL) {
        case .missing: isLocked = false
        case .locked: isLocked = true
        case .loaded(let list):
            isLocked = false
            terms = list
        }
    }

    /// iOS can start the app before the iPhone was unlocked. Call this once files can be read.
    func reloadIfLocked() {
        if isLocked { load() }
    }

    func add(term: String, soundsLike: String) {
        let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        reloadIfLocked()
        terms.removeAll { $0.term.caseInsensitiveCompare(clean) == .orderedSame }
        terms.append(DictionaryTerm(term: clean, soundsLike: PersonalDictionary.parseVariants(soundsLike)))
        terms.sort { $0.term.localizedCaseInsensitiveCompare($1.term) == .orderedAscending }
        save()
    }

    func delete(_ id: UUID) {
        terms.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if !isLocked { Self.write(terms, to: fileURL) }
    }

    nonisolated static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("dictionary.json")
    }

    nonisolated static func read(from url: URL) -> [DictionaryTerm] {
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([DictionaryTerm].self, from: data) else { return [] }
        return list
    }

    nonisolated static func write(_ list: [DictionaryTerm], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: url, options: [.atomic])
    }
}
