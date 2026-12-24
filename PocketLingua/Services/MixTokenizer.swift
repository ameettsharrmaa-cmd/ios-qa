import Foundation

struct MixToken: Equatable {
    let range: Range<String.Index>
    /// Lower-case, normalised text used for matching.
    let key: String
    /// Part of a web address, code or hyphenated word: never swapped.
    let isProtected: Bool
    /// French "l'", "j'" and so on, joined to the next word.
    let isElision: Bool
    let isDigits: Bool
    let startsSentence: Bool
}

/// Splits a sentence into words without breaking Devanagari or Gurmukhi vowel signs.
enum MixTokenizer {
    private static let enders: Set<Character> = [".", "!", "?", "।", "॥", "¿", "¡", ":", "\n", "…"]
    private static let elisions: Set<String> = ["l", "d", "j", "m", "t", "s", "c", "n", "qu", "jusqu", "lorsqu", "puisqu"]

    static func key(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    static func tokens(in text: String, language: String) -> [MixToken] {
        var tokens: [MixToken] = []
        var startsSentence = true
        var index = text.startIndex
        while index < text.endIndex {
            if text[index].isWhitespace {
                if text[index].isNewline { startsSentence = true }
                index = text.index(after: index)
                continue
            }
            var end = index
            while end < text.endIndex, !text[end].isWhitespace { end = text.index(after: end) }
            read(text, index..<end, language, &startsSentence, &tokens)
            index = end
        }
        return tokens
    }

    /// Reads one run of non-space characters.
    private static func read(_ text: String, _ chunk: Range<String.Index>, _ language: String,
                             _ startsSentence: inout Bool, _ tokens: inout [MixToken]) {
        let protected = isCode(text[chunk])
        var i = chunk.lowerBound
        while i < chunk.upperBound {
            guard isWord(text[i]) else {
                if enders.contains(text[i]) { startsSentence = true }
                i = text.index(after: i)
                continue
            }
            let start = i
            var elision = false
            while i < chunk.upperBound {
                if isWord(text[i]) {
                    i = text.index(after: i)
                } else if isApostrophe(text[i]) {
                    let next = text.index(after: i)
                    guard next < chunk.upperBound, text[next].isLetter else { break }
                    i = next
                    if language == "fr", elisions.contains(key(String(text[start..<text.index(before: next)]))) {
                        elision = true
                        break
                    }
                } else {
                    break
                }
            }
            let word = key(String(text[start..<i]))
            tokens.append(MixToken(range: start..<i, key: word, isProtected: protected, isElision: elision,
                                   isDigits: word.allSatisfy { $0.isNumber }, startsSentence: startsSentence))
            startsSentence = false
        }
    }

    private static func isApostrophe(_ c: Character) -> Bool { c == "'" || c == "’" }

    private static func isWord(_ c: Character) -> Bool {
        if c.isLetter || c.isNumber { return true }
        guard let scalar = c.unicodeScalars.first else { return false }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark: return true
        default: return false
        }
    }

    /// Web addresses, emails, tags, codes such as "A12" and hyphenated words.
    private static func isCode(_ chunk: Substring) -> Bool {
        let characters = Array(chunk)
        var hasLetter = false
        var hasDigit = false
        for (i, c) in characters.enumerated() {
            if "@#/_\\=".contains(c) { return true }
            if c.isNumber { hasDigit = true } else if c.isLetter { hasLetter = true }
            if c == "." || c == "-" || c == "‑" {
                let before = i > 0 && isWord(characters[i - 1])
                let after = i + 1 < characters.count && isWord(characters[i + 1])
                if before && after { return true }
            }
        }
        return hasLetter && hasDigit
    }
}
