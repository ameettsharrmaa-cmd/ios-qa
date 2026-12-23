import Foundation
import NaturalLanguage

enum MixLevel: Int, CaseIterable, Codable, Identifiable {
    case few, half, most
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .few: return "A few"
        case .half: return "Half"
        case .most: return "Most"
        }
    }
}

struct MixSwap: Codable, Hashable, Identifiable {
    var id: String { conceptID }
    let conceptID: String
    let original: String
    /// As shown in the sentence, for example "Agua" at the start.
    let shown: String
    let isPlural: Bool
}

struct MixSegment: Codable, Hashable, Identifiable {
    let id: Int
    let text: String
    let swap: MixSwap?
}

struct MixResult: Equatable {
    var segments: [MixSegment]
    /// Swappable words that were held back by the daily limit on new words.
    var heldBackNewWords = 0

    var swaps: [MixSwap] { segments.compactMap { $0.swap } }
    var text: String { segments.map { $0.text }.joined() }
}

/// What the learner has already seen, as concept ids in the learning language.
struct MixMemory {
    var met: Set<String> = []
    var known: Set<String> = []
    var newWordsAllowed = 5
}

/// Replaces words in a sentence with the learning language. No randomness: the same input gives the same result.
enum MixEngine {
    /// Word class for each range, nil where unknown.
    typealias Classifier = (_ text: String, _ language: String, _ ranges: [Range<String.Index>]) -> [WordClass?]

    struct Match {
        let entry: BankEntry
        let range: Range<String.Index>
        let isPlural: Bool
        let startsSentence: Bool
    }

    // MARK: Finding words

    static func matches(in text: String, source: String, bank: WordBank, classify: Classifier? = nil) -> [Match] {
        let tokens = MixTokenizer.tokens(in: text, language: source)
        var classes: [WordClass?] = Array(repeating: nil, count: tokens.count)
        if let classify {
            let found = classify(text, source, tokens.map { $0.range })
            if found.count == tokens.count { classes = found }
        }
        let shouting = text == text.uppercased() && text != text.lowercased()
        var result: [Match] = []
        var i = 0
        while i < tokens.count {
            let forms = longestForms(at: i, tokens, text, source, bank)
            guard let length = forms.first?.tokens.count else {
                i += 1
                continue
            }
            if let match = resolve(forms, i, length, tokens, classes, text, source, shouting) { result.append(match) }
            i += length // also when left alone, so parts of a longer phrase are never swapped
        }
        return result
    }

    private static func longestForms(at i: Int, _ tokens: [MixToken], _ text: String, _ source: String,
                                     _ bank: WordBank) -> [BankForm] {
        var best: [BankForm] = []
        for form in bank.forms(startingWith: tokens[i].key, language: source) {
            if let first = best.first, form.tokens.count < first.tokens.count { break } // sorted longest first
            if fits(form, i, tokens, text) { best.append(form) }
        }
        return best
    }

    private static func fits(_ form: BankForm, _ i: Int, _ tokens: [MixToken], _ text: String) -> Bool {
        guard i + form.tokens.count <= tokens.count else { return false }
        for k in form.tokens.indices {
            let token = tokens[i + k]
            if token.key != form.tokens[k] || token.isProtected { return false }
            if k > 0 {
                let gap = text[tokens[i + k - 1].range.upperBound..<token.range.lowerBound]
                if !gap.allSatisfy({ $0.isWhitespace }) { return false }
            }
        }
        return true
    }

    private static func resolve(_ forms: [BankForm], _ i: Int, _ length: Int, _ tokens: [MixToken], _ classes: [WordClass?],
                                _ text: String, _ source: String, _ shouting: Bool) -> Match? {
        let token = tokens[i]
        if i > 0 && tokens[i - 1].isElision { return nil } // "l'eau" would become "l'water"
        let isCapital = text[token.range.lowerBound].isUppercase

        var possible: [BankForm] = []
        for form in forms {
            guard let entry = form.entry, let word = entry.words[source], word.match != .never, !form.isBoth else { continue }
            let formIsCapital = form.text.first?.isUppercase ?? false
            if !shouting && !token.startsSentence {
                // A capital in the middle of a sentence is usually a name. German nouns are the exception.
                if isCapital && !formIsCapital { continue }
                if source == "de" && formIsCapital && !isCapital { continue }
            }
            let wordClass = length == 1 ? classes[i] : nil
            if word.match == .strict && wordClass != entry.pos { continue }
            if length == 1 && !agrees(wordClass, entry.pos) { continue }
            guard contextFits(entry, i, length, tokens, text, source) else { continue }
            possible.append(form)
        }
        // Two meanings left: don't guess.
        guard possible.count == 1, let form = possible.first, let entry = form.entry else { return nil }
        let end = tokens[i + length - 1].range.upperBound
        return Match(entry: entry, range: token.range.lowerBound..<end, isPlural: form.isPlural,
                     startsSentence: token.startsSentence)
    }

    /// False only when the tagger clearly says something else.
    private static func agrees(_ found: WordClass?, _ expected: WordClass) -> Bool {
        guard let found, found != .other else { return true }
        switch expected {
        case .noun, .verb, .adjective: return found == expected
        case .number, .time, .greeting, .phrase: return true
        default: return false
        }
    }

    // MARK: Grammar

    private static let beforeVerb: [String: Set<String>] = [
        "en": ["to", "can", "can't", "cannot", "could", "couldn't", "will", "won't", "would", "wouldn't", "should",
               "shouldn't", "must", "may", "might", "i'll", "we'll", "you'll", "they'll", "i'd", "we'd", "let's"],
    ]
    private static let germanModals: Set<String> = [
        "will", "willst", "wollen", "wollt", "möchte", "möchtest", "möchten", "kann", "kannst", "können", "muss", "musst",
        "müssen", "soll", "sollst", "sollen", "darf", "darfst", "dürfen", "werde", "wirst", "wird", "zu",
    ]
    /// Singular forms of "to be" (and "very") that come right before an adjective.
    private static let singularBe: [String: Set<String>] = [
        "en": ["am", "is", "was", "i'm", "it's", "he's", "she's", "that's", "isn't", "wasn't"],
        "es": ["estoy", "está", "es", "soy", "era", "estaba", "estás", "eres"],
        "fr": ["suis", "est", "était", "étais", "es"],
        "de": ["bin", "bist", "ist", "war"],
    ]
    private static let degree: Set<String> = ["very", "so", "really", "too", "not", "muy", "très", "trop", "sehr", "zu", "nicht"]
    /// In Hindi and Punjabi the verb follows the adjective.
    private static let singularBeAfter: [String: Set<String>] = ["hi": ["हूँ", "है", "था", "थी"], "pa": ["ਹਾਂ", "ਹੈ", "ਸੀ"]]

    private static func contextFits(_ entry: BankEntry, _ i: Int, _ length: Int, _ tokens: [MixToken],
                                    _ text: String, _ source: String) -> Bool {
        let previous = i > 0 ? tokens[i - 1].key : ""
        let next = i + length < tokens.count ? tokens[i + length] : nil
        switch entry.pos {
        case .verb:
            if source == "en" { return beforeVerb["en"]?.contains(previous) ?? false }
            if source == "de" {
                // Infinitives close the clause after a modal verb; elsewhere the form can mean "we" or "they".
                let last = tokens[i + length - 1].range.upperBound
                let rest = text[last..<(next?.range.lowerBound ?? text.endIndex)]
                let closes = next == nil || rest.contains { !$0.isWhitespace }
                return closes && tokens[..<i].contains { germanModals.contains($0.key) }
            }
            return true // infinitives have their own form in the other languages
        case .adjective:
            if let after = singularBeAfter[source] { return next.map { after.contains($0.key) } ?? false }
            var k = i - 1
            while k > 0, degree.contains(tokens[k].key) { k -= 1 }
            return k >= 0 && (singularBe[source]?.contains(tokens[k].key) ?? false)
        case .number:
            // Leave "twenty five" and "10 two" whole.
            let isNumber = { (token: MixToken) -> Bool in token.isDigits || numberKeys.contains(token.key) }
            if i > 0 && isNumber(tokens[i - 1]) { return false }
            if let next, isNumber(next) { return false }
            return true
        default:
            return true
        }
    }

    private static let numberKeys: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "twenty", "thirty",
        "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "million", "half", "point",
        "uno", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "veinte", "treinta", "cien", "mil", "y",
        "un", "deux", "trois", "quatre", "cinq", "sept", "huit", "neuf", "dix", "vingt", "trente", "cent", "mille",
        "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "hundert", "tausend",
        "एक", "दो", "तीन", "चार", "पाँच", "छह", "सात", "आठ", "नौ", "दस", "बीस", "सौ", "हज़ार",
        "ਇੱਕ", "ਦੋ", "ਤਿੰਨ", "ਚਾਰ", "ਪੰਜ", "ਛੇ", "ਸੱਤ", "ਅੱਠ", "ਨੌਂ", "ਦਸ", "ਵੀਹ", "ਸੌ", "ਹਜ਼ਾਰ",
    ]

    // MARK: Mixing

    /// `extra` holds single nouns from another engine for languages outside the bank: concept id to word.
    static func mix(_ text: String, source: String, target: String, level: MixLevel, memory: MixMemory, bank: WordBank,
                    extra: [String: String] = [:], classify: Classifier? = nil) -> MixResult {
        var options: [(match: Match, word: String)] = []
        for match in matches(in: text, source: source, bank: bank, classify: classify) {
            if let word = translation(of: match, target, bank, extra) { options.append((match: match, word: word)) }
        }
        let wordCount = MixTokenizer.tokens(in: text, language: source).count
        let choice = choose(options.map { $0.match.entry }, wordCount: wordCount, level: level, memory: memory)

        let shouting = text == text.uppercased() && text != text.lowercased()
        var segments: [MixSegment] = []
        var position = text.startIndex
        for option in options where choice.ids.contains(option.match.entry.id) {
            let range = option.match.range
            if position < range.lowerBound {
                segments.append(MixSegment(id: segments.count, text: String(text[position..<range.lowerBound]), swap: nil))
            }
            let original = String(text[range])
            var shown = option.word
            if shouting {
                shown = shown.uppercased()
            } else if option.match.startsSentence, original.first?.isUppercase == true || !hasCase(original) && position == text.startIndex {
                shown = shown.prefix(1).uppercased() + shown.dropFirst()
            }
            let swap = MixSwap(conceptID: option.match.entry.id, original: original, shown: shown, isPlural: option.match.isPlural)
            segments.append(MixSegment(id: segments.count, text: shown, swap: swap))
            position = range.upperBound
        }
        if position < text.endIndex {
            segments.append(MixSegment(id: segments.count, text: String(text[position...]), swap: nil))
        }
        return MixResult(segments: segments, heldBackNewWords: choice.heldBack)
    }

    /// Devanagari and Gurmukhi have no capitals.
    private static func hasCase(_ text: String) -> Bool { text.lowercased() != text.uppercased() }

    private static func translation(of match: Match, _ target: String, _ bank: WordBank, _ extra: [String: String]) -> String? {
        if let word = match.entry.words[target] {
            if match.entry.pos == .adjective && word.fixed != true && target != "en" { return nil }
            return match.isPlural ? word.plurals?.first : word.text
        }
        if match.entry.pos == .noun && !match.isPlural { return extra[match.entry.id] }
        return nil
    }

    private static func choose(_ entries: [BankEntry], wordCount: Int, level: MixLevel,
                               memory: MixMemory) -> (ids: Set<String>, heldBack: Int) {
        var unique: [BankEntry] = []
        for entry in entries where !unique.contains(where: { $0.id == entry.id }) { unique.append(entry) }

        func isEasy(_ entry: BankEntry) -> Bool { entry.pos != .verb && entry.pos != .adjective }
        func rank(_ entry: BankEntry) -> Int {
            let familiarity = memory.known.contains(entry.id) ? 0 : (memory.met.contains(entry.id) ? 1 : 2)
            return (isEasy(entry) ? 0 : 10) + familiarity
        }
        let ordered = unique.enumerated().sorted { a, b in
            let left = rank(a.element)
            let right = rank(b.element)
            return left != right ? left < right : a.offset < b.offset
        }.map { $0.element }

        let limit: Int
        switch level {
        case .few: limit = max(2, (wordCount + 4) / 5)
        case .half: limit = max(3, (wordCount + 1) / 2)
        case .most: limit = Int.max
        }
        var ids: Set<String> = []
        var counted = 0
        var newWords = 0
        var heldBack = 0
        for entry in ordered {
            if level == .few && !isEasy(entry) { continue }
            let isKnown = memory.known.contains(entry.id)
            // Known words come on top of the limit, to keep them fresh.
            if !isKnown && counted >= limit { continue }
            if !isKnown && !memory.met.contains(entry.id) {
                if newWords >= memory.newWordsAllowed {
                    heldBack += 1
                    continue
                }
                newWords += 1
            }
            ids.insert(entry.id)
            if !isKnown { counted += 1 }
        }
        return (ids: ids, heldBack: heldBack)
    }

    // MARK: Tagger

    /// Apple's word classes, where iOS has them for the language (not for Hindi or Punjabi).
    static func tagWords(_ text: String, _ language: String, _ ranges: [Range<String.Index>]) -> [WordClass?] {
        let code = NLLanguage(rawValue: language)
        let scheme = NLTagScheme.nameTypeOrLexicalClass
        guard !text.isEmpty, NLTagger.availableTagSchemes(for: .word, language: code).contains(.lexicalClass) else {
            return Array(repeating: nil, count: ranges.count)
        }
        let tagger = NLTagger(tagSchemes: [scheme])
        tagger.string = text
        tagger.setLanguage(code, range: text.startIndex..<text.endIndex)
        return ranges.map { range in
            guard let tag = tagger.tag(at: range.lowerBound, unit: .word, scheme: scheme).0 else { return nil }
            switch tag {
            case .noun: return .noun
            case .verb: return .verb
            case .adjective: return .adjective
            case .number: return .number
            case .personalName, .placeName, .organizationName: return .name
            default: return .other
            }
        }
    }
}

/// Groups the pieces of a mixed sentence so that punctuation stays with its word when lines wrap.
enum MixLayout {
    struct Piece: Identifiable, Hashable {
        let id: Int
        let text: String
        let swap: MixSwap?
    }

    struct Word: Identifiable, Hashable {
        let id: Int
        var pieces: [Piece]
    }

    static func words(_ segments: [MixSegment]) -> [Word] {
        var words: [Word] = []
        var current: [Piece] = []
        var nextID = 0
        func piece(_ text: String, _ swap: MixSwap?) {
            current.append(Piece(id: nextID, text: text, swap: swap))
            nextID += 1
        }
        func close() {
            if !current.isEmpty { words.append(Word(id: words.count, pieces: current)) }
            current = []
        }
        for segment in segments {
            if let swap = segment.swap {
                piece(segment.text, swap)
                continue
            }
            var run = ""
            for character in segment.text {
                if character.isWhitespace {
                    if !run.isEmpty { piece(run, nil) }
                    run = ""
                    close()
                } else {
                    run.append(character)
                }
            }
            if !run.isEmpty { piece(run, nil) }
        }
        close()
        return words
    }
}

/// Compares what iOS heard with the word on the card.
enum SpeechMatch {
    enum Grade { case good, close, different }

    static func grade(expected: String, heard: String) -> Grade {
        let want = clean(expected)
        let got = clean(heard)
        guard !want.isEmpty, !got.isEmpty else { return .different }
        // "el agua" is fine for "agua".
        if got == want || (" " + got + " ").contains(" " + want + " ") { return .good }
        let distance = editDistance(Array(want), Array(got))
        let similarity = 1 - Double(distance) / Double(max(want.count, got.count))
        return similarity >= 0.6 ? .close : .different
    }

    private static func clean(_ text: String) -> String {
        MixTokenizer.tokens(in: text, language: "").map { $0.key }.joined(separator: " ")
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let above = row[j]
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                row[j] = min(above + 1, row[j - 1] + 1, diagonal + cost)
                diagonal = above
            }
        }
        return row[b.count]
    }
}
