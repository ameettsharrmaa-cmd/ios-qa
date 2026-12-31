import Foundation

/// One place where the searched words stand in the Word editor. Places count UTF-16 units, as NSString does.
struct FindMatch: Equatable {
    /// The id of the paragraph.
    let paragraph: Int
    let location: Int
    let length: Int
}

/// Find and replace in the paragraphs of the Word editor. Texts in tables are not among them.
enum DocxFind {
    static func matches(_ query: String, in paras: [DocxEditor.EditableParagraph]) -> [FindMatch] {
        if query.trimmingCharacters(in: .whitespaces).isEmpty { return [] }
        var out: [FindMatch] = []
        for item in paras where !item.isTable {
            for range in ranges(query, in: item.text) {
                out.append(FindMatch(paragraph: item.id, location: range.location, length: range.length))
            }
        }
        return out
    }

    /// Every place of the words in a text, whatever their capitals, none overlapping another.
    static func ranges(_ query: String, in text: String) -> [NSRange] {
        let whole = text as NSString
        var out: [NSRange] = []
        var start = 0
        while start < whole.length {
            let rest = NSRange(location: start, length: whole.length - start)
            let found: NSRange = whole.range(of: query, options: [.caseInsensitive], range: rest)
            if found.location == NSNotFound || found.length == 0 { break }
            out.append(found)
            start = found.location + found.length
        }
        return out
    }

    /// The words around a match, on one line: a little text before it, the match, a little after it.
    static func snippet(_ match: FindMatch, in text: String) -> (before: String, hit: String, after: String) {
        let whole = text as NSString
        guard match.location + match.length <= whole.length else { return (before: "", hit: "", after: "") }
        var from: Int = max(match.location - 18, 0)
        if from > 0 { from = whole.rangeOfComposedCharacterSequence(at: from).location }
        let end: Int = match.location + match.length
        var to: Int = min(end + 26, whole.length)
        if to < whole.length { to = whole.rangeOfComposedCharacterSequence(at: to).location }
        func line(_ start: Int, _ stop: Int) -> String {
            if stop <= start { return "" }
            return whole.substring(with: NSRange(location: start, length: stop - start)).replacingOccurrences(of: "\n", with: " ")
        }
        return (before: (from > 0 ? "…" : "") + line(from, match.location), hit: line(match.location, end),
                after: line(end, to) + (to < whole.length ? "…" : ""))
    }

    /// The match to show after one was replaced: the next one behind the new text, else the first of all.
    static func indexAfter(_ replaced: FindMatch, newLength: Int, matches: [FindMatch], paras: [DocxEditor.EditableParagraph]) -> Int {
        var order: [Int: Int] = [:]
        for (index, item) in paras.enumerated() { order[item.id] = index }
        let here: Int = order[replaced.paragraph] ?? 0
        for (index, match) in matches.enumerated() {
            let place: Int = order[match.paragraph] ?? 0
            if place > here || (place == here && match.location >= replaced.location + newLength) { return index }
        }
        return 0
    }
}
