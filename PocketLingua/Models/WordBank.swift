import Foundation

enum WordClass: String, Codable {
    case noun, verb, adjective, number, time, greeting, phrase
    case name, other   // only from the tagger
}

/// One language's cell in the word bank.
struct BankWord: Codable, Hashable {
    enum MatchRule: String, Codable { case strict, never }

    var forms: [String]
    var plurals: [String]?
    var article: String?
    var gender: String?
    var roman: String?
    /// Whether this word may be swapped out of a sentence. nil: normal.
    var match: MatchRule?
    /// The adjective keeps this form after any singular subject.
    var fixed: Bool?

    var text: String { forms.first ?? "" }

    /// "el agua", "l'eau", "Wasser".
    var withArticle: String {
        guard let article else { return text }
        return article.hasSuffix("'") ? article + text : article + " " + text
    }

    var genderName: String? {
        switch gender {
        case "m": return "masculine"
        case "f": return "feminine"
        case "n": return "neuter"
        default: return nil
        }
    }
}

struct BankEntry: Codable, Identifiable, Hashable {
    let id: String
    let topic: String
    let pos: WordClass
    let words: [String: BankWord]
}

/// Words that share a spelling, found by their first token.
struct BankForm {
    let tokens: [String]
    let entry: BankEntry?   // nil: a word group that must be left alone
    let text: String
    let isPlural: Bool
    /// Singular and plural look the same.
    let isBoth: Bool
}

/// The bundled words. Any language can be the source or the target.
final class WordBank {
    let languages: [String]
    let entries: [BankEntry]
    private let byID: [String: BankEntry]
    private let blocks: [String: [String]]
    private var indexes: [String: [String: [BankForm]]] = [:]

    private struct File: Codable {
        let languages: [String]
        let blocks: [String: [String]]
        let entries: [BankEntry]
    }

    init(data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        languages = file.languages
        entries = file.entries
        blocks = file.blocks
        byID = Dictionary(file.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for language in languages { indexes[language] = Self.makeIndex(language, entries, file.blocks[language] ?? []) }
    }

    static func bundled() -> WordBank? {
        guard let url = Bundle.main.url(forResource: "word_bank", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? WordBank(data: data)
    }

    func entry(_ id: String) -> BankEntry? { byID[id] }
    func word(_ id: String, _ language: String) -> BankWord? { byID[id]?.words[language] }
    func has(_ language: String) -> Bool { languages.contains(language) }

    /// Forms starting with this token, longest first.
    func forms(startingWith key: String, language: String) -> [BankForm] { indexes[language]?[key] ?? [] }

    private static func makeIndex(_ language: String, _ entries: [BankEntry], _ blocks: [String]) -> [String: [BankForm]] {
        var index: [String: [BankForm]] = [:]
        func add(_ text: String, _ entry: BankEntry?, isPlural: Bool, isBoth: Bool) {
            let tokens = MixTokenizer.tokens(in: text, language: language).map { $0.key }
            guard let first = tokens.first else { return }
            index[first, default: []].append(BankForm(tokens: tokens, entry: entry, text: text,
                                                      isPlural: isPlural, isBoth: isBoth))
        }
        for entry in entries {
            guard let word = entry.words[language] else { continue }
            let plurals = word.plurals ?? []
            for form in word.forms { add(form, entry, isPlural: false, isBoth: plurals.contains(form)) }
            for form in plurals where !word.forms.contains(form) { add(form, entry, isPlural: true, isBoth: false) }
        }
        for block in blocks { add(block, nil, isPlural: false, isBoth: false) }
        return index.mapValues { list in list.sorted { $0.tokens.count > $1.tokens.count } }
    }
}
