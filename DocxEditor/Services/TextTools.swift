import Foundation

/// Pure text helpers: word count, statistics, find & replace.
enum TextTools {
    struct Stats: Equatable {
        var words: Int
        var characters: Int
        var charactersWithoutSpaces: Int
        var paragraphs: Int
        var readingMinutes: Int
    }

    static func wordCount(_ text: String) -> Int {
        let ns = text as NSString
        var count = 0
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }

    static func stats(_ text: String) -> Stats {
        let clean = text.replacingOccurrences(of: "\u{FFFC}", with: "")
        let words = wordCount(clean)
        let characters = clean.filter { $0 != "\n" }.count
        let noSpaces = clean.filter { !$0.isWhitespace }.count
        let paragraphs = clean.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        let minutes = words == 0 ? 0 : max(1, Int((Double(words) / 230).rounded(.up)))
        return Stats(words: words, characters: characters, charactersWithoutSpaces: noSpaces,
                     paragraphs: paragraphs, readingMinutes: minutes)
    }

    static func ranges(of query: String, in text: String, caseSensitive: Bool) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let ns = text as NSString
        let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var found: [NSRange] = []
        var search = NSRange(location: 0, length: ns.length)
        while search.length > 0 {
            let r = ns.range(of: query, options: options, range: search)
            if r.location == NSNotFound || r.length == 0 { break }
            found.append(r)
            let next = NSMaxRange(r)
            search = NSRange(location: next, length: ns.length - next)
        }
        return found
    }

    /// Replaces every match, keeping the formatting of the first character of each match.
    @discardableResult
    static func replaceAll(_ query: String, with replacement: String, in text: NSMutableAttributedString,
                           caseSensitive: Bool) -> Int {
        let found = ranges(of: query, in: text.string, caseSensitive: caseSensitive)
        guard !found.isEmpty else { return 0 }
        text.beginEditing()
        for r in found.reversed() { text.replaceCharacters(in: r, with: replacement) }
        text.endEditing()
        return found.count
    }
}
