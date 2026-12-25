import Foundation
import NaturalLanguage

/// Splits a chapter into the sentences that are spoken, highlighted and skipped. Pure, unit-tested.
enum SentenceSplitter {
    /// Longer runs (tables, text without punctuation) are cut at a space so skipping stays useful.
    static let maxLength = 420

    private static let abbreviations: Set<String> = [
        "mr.", "mrs.", "ms.", "dr.", "prof.", "sr.", "jr.", "st.", "vs.", "e.g.", "i.e.", "fig.",
        "vol.", "pp.", "capt.", "col.", "gen.", "lt.", "sgt.", "rev.", "hon.", "mt.", "approx.", "dept."
    ]

    static func ranges(in text: String) -> [NSRange] {
        let ns = text as NSString
        var out: [NSRange] = []
        var start = 0
        while start < ns.length {
            let rest = NSRange(location: start, length: ns.length - start)
            let newline = ns.range(of: "\n", options: [], range: rest)
            let end = newline.location == NSNotFound ? ns.length : newline.location
            if end > start {
                paragraph(ns, NSRange(location: start, length: end - start), into: &out)
            }
            start = end + 1
        }
        return out
    }

    private static func paragraph(_ ns: NSString, _ range: NSRange, into out: inout [NSRange]) {
        var found: [NSRange] = []
        ns.enumerateSubstrings(in: range, options: [.bySentences, .substringNotRequired]) { _, r, _, _ in
            found.append(r)
        }
        if found.isEmpty { found = [range] }

        var merged: [NSRange] = []
        for r in found {
            if let last = merged.last, endsWithAbbreviation(ns.substring(with: last)) {
                merged[merged.count - 1] = NSUnionRange(last, r)
            } else {
                merged.append(r)
            }
        }
        for r in merged {
            for piece in pieces(ns, r, limit: maxLength) {
                let t = trimmed(ns, piece)
                // "* * *" and similar decoration stays visible but isn't spoken.
                guard t.length > 0,
                      ns.rangeOfCharacter(from: .alphanumerics, options: [], range: t).location != NSNotFound
                else { continue }
                out.append(t)
            }
        }
    }

    static func endsWithAbbreviation(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("."),
              let word = trimmed.split(whereSeparator: { $0 == " " || $0 == "(" || $0 == "“" || $0 == "\"" }).last
        else { return false }
        if abbreviations.contains(word.lowercased()) { return true }
        // A single initial, as in "J. Smith". "I." is far more often the end of a sentence.
        return word.count == 2 && word.first?.isUppercase == true && word.first != "I"
    }

    static func trimmed(_ ns: NSString, _ range: NSRange) -> NSRange {
        let spaces = CharacterSet.whitespacesAndNewlines
        let visible = spaces.inverted
        let first = ns.rangeOfCharacter(from: visible, options: [], range: range)
        guard first.location != NSNotFound else { return NSRange(location: range.location, length: 0) }
        let last = ns.rangeOfCharacter(from: visible, options: .backwards, range: range)
        return NSRange(location: first.location, length: NSMaxRange(last) - first.location)
    }

    /// Cuts a range into pieces of at most `limit` UTF-16 units, at a space where possible.
    static func pieces(_ ns: NSString, _ range: NSRange, limit: Int) -> [NSRange] {
        guard range.length > limit else { return [range] }
        var out: [NSRange] = []
        var start = range.location
        let end = NSMaxRange(range)
        while end - start > limit {
            let window = NSRange(location: start, length: limit)
            let space = ns.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards, range: window)
            var cut = start + limit
            if space.location != NSNotFound, space.location > start {
                cut = NSMaxRange(space)
            } else {
                // Never cut through an emoji or accented letter.
                let character = ns.rangeOfComposedCharacterSequence(at: cut)
                if character.location > start { cut = character.location }
            }
            out.append(NSRange(location: start, length: cut - start))
            start = cut
        }
        if end > start { out.append(NSRange(location: start, length: end - start)) }
        return out
    }

    /// The sentence at (or just before) an offset.
    static func index(at offset: Int, in sentences: [NSRange]) -> Int {
        var low = 0
        var high = sentences.count - 1
        var best = 0
        while low <= high {
            let middle = (low + high) / 2
            if sentences[middle].location <= offset {
                best = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return best
    }
}

enum TextDecoding {
    /// Decodes the encodings text files commonly use.
    static func string(_ data: Data) -> String? {
        let head = [UInt8](data.prefix(2))
        if head == [0xFF, 0xFE] || head == [0xFE, 0xFF] { return String(data: data, encoding: .utf16) }
        if let s = String(data: data, encoding: .utf8) {
            return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
        }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    /// UTF-8 bytes for the markup scanner, whatever the file was saved in.
    static func utf8Bytes(_ data: Data) -> [UInt8] {
        let head = [UInt8](data.prefix(2))
        if head != [0xFF, 0xFE], head != [0xFE, 0xFF], String(data: data, encoding: .utf8) != nil {
            return [UInt8](data)
        }
        return Array((string(data) ?? "").utf8)
    }

    static func language(of sample: String) -> String? {
        guard sample.count >= 20 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(sample.prefix(2_000)))
        return recognizer.dominantLanguage?.rawValue
    }
}

/// Turns the text layer of a PDF page back into paragraphs. Pure, unit-tested.
enum PDFPageText {
    static func clean(_ raw: String) -> String {
        var lines = raw.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        while let first = lines.first, first.isEmpty { lines.removeFirst() }
        // Page numbers printed at the top or bottom.
        if lines.count > 1, let last = lines.last, isPageNumber(last) { lines.removeLast() }
        if lines.count > 1, let first = lines.first, isPageNumber(first) { lines.removeFirst() }

        let longest = lines.map(\.count).max() ?? 0
        var paragraphs: [String] = []
        var current = ""
        var previousCount = 0
        for line in lines {
            if line.isEmpty {
                if !current.isEmpty { paragraphs.append(current); current = "" }
                continue
            }
            if current.isEmpty {
                current = line
            } else if let last = current.last, ".!?:”\"".contains(last), previousCount * 4 < longest * 3 {
                paragraphs.append(current) // a short line that ends a sentence ends the paragraph
                current = line
            } else if current.hasSuffix("-"), line.first?.isLowercase == true, current.dropLast().last?.isLetter == true {
                current.removeLast()
                current += line
            } else {
                current += " " + line
            }
            previousCount = line.count
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n")
    }

    static func isPageNumber(_ line: String) -> Bool {
        let core = line.trimmingCharacters(in: CharacterSet(charactersIn: " -–—|"))
        return !core.isEmpty && core.count <= 4 && core.allSatisfy { $0.isNumber }
    }

    static func hasWords(_ s: String) -> Bool {
        s.rangeOfCharacter(from: .alphanumerics) != nil
    }
}
