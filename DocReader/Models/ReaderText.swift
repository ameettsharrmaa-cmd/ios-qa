import Foundation

/// One block of text in reader mode.
struct ReaderParagraph: Identifiable, Equatable {
    enum Style: Equatable {
        case body
        case heading(Int)
        case bullet(String)
        case quote
        case code
    }

    let id: Int
    let text: String
    let style: Style
    /// Goes on from the paragraph before it: a long block of text cut into parts.
    var continues = false
}

/// Turns plain text or Markdown into reader paragraphs. Markdown syntax is removed so that
/// what is shown, searched and spoken is the same plain text. Pure, unit-tested.
enum ReaderParser {
    static func paragraphs(from raw: String, markdown: Bool) -> [ReaderParagraph] {
        var out: [ReaderParagraph] = []
        var buffer: [String] = []
        var inCode = false
        var bufferLength = 0
        var continuing = false

        func append(_ value: String, _ style: ReaderParagraph.Style) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            out.append(ReaderParagraph(id: out.count, text: trimmed, style: style, continues: continuing))
        }

        func flush(_ style: ReaderParagraph.Style) {
            defer { buffer = []; bufferLength = 0 }
            guard !buffer.isEmpty else { return }
            if style == .code {
                append(buffer.joined(separator: "\n"), .code)
            } else if markdown {
                append(inlinePlain(buffer.joined(separator: " ")), style)
            } else {
                append(buffer.joined(separator: "\n"), style)
            }
        }

        // Split on any newline (\r\n, \r, \n) into Substrings. This used to make two full copies of the text
        // (CRLF replacing) plus an array of every line as its own String: well over 100 MB extra for a 20 MB file.
        for line in raw.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if markdown {
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    flush(inCode ? .code : .body)
                    inCode.toggle()
                    continue
                }
                if inCode { buffer.append(String(line)); continue }
                if let heading = heading(trimmed) {
                    flush(.body)
                    append(inlinePlain(heading.text), .heading(heading.level))
                    continue
                }
                if let item = listItem(trimmed) {
                    flush(.body)
                    append(inlinePlain(item.text), .bullet(item.marker))
                    continue
                }
                if trimmed.hasPrefix(">") {
                    flush(.body)
                    append(inlinePlain(String(trimmed.dropFirst())), .quote)
                    continue
                }
                if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                    flush(.body)
                    continue
                }
            }
            if trimmed.isEmpty {
                flush(.body)
                continuing = false
            } else {
                // A text without blank lines would be one endless paragraph: slow to draw, and with no place to keep.
                if !markdown && (buffer.count >= 40 || bufferLength >= 2000) {
                    flush(.body)
                    continuing = true
                }
                buffer.append(markdown ? trimmed : String(line))
                bufferLength += line.utf8.count
            }
        }
        flush(inCode ? .code : .body)
        return out
    }

    /// Where a saved place is now. Places saved before long blocks were cut into parts count whole blocks. Pure, unit-tested.
    static func index(for saved: ReadingPosition, in paragraphs: [ReaderParagraph]) -> Int {
        if saved.total != paragraphs.count {
            let blocks = paragraphs.indices.filter { !paragraphs[$0].continues }
            if saved.total == blocks.count, blocks.indices.contains(saved.index) { return blocks[saved.index] }
        }
        return max(0, min(saved.index, paragraphs.count - 1))
    }

    static func heading(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        return (hashes, String(rest).trimmingCharacters(in: .whitespaces))
    }

    static func listItem(_ line: String) -> (marker: String, text: String)? {
        for prefix in ["- ", "* ", "+ "] where line.hasPrefix(prefix) {
            return ("•", String(line.dropFirst(prefix.count)))
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3 {
            let rest = line.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                return ("\(digits).", String(rest.dropFirst(2)))
            }
        }
        return nil
    }

    /// Strips inline Markdown (bold, italics, links, code spans) and keeps the visible text.
    static func inlinePlain(_ s: String) -> String {
        // Most lines have no inline syntax at all; skip the Markdown parser for them (a 20 MB file has 100,000+ lines).
        if !s.utf8.contains(where: inlineSyntaxBytes.contains) { return s }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let attributed = try? AttributedString(markdown: s, options: options) else { return s }
        return String(attributed.characters)
    }

    /// Bytes that can start or end inline Markdown: * _ ` [ ] ! < > & \ ~
    private static let inlineSyntaxBytes: Set<UInt8> = Set("*_`[]!<>&\\~".utf8)
}

/// Find-in-document for reader mode. Ranges are NSRanges so they line up with NSString,
/// PDFKit and the speech highlighter. Pure, unit-tested.
enum TextSearch {
    struct Hit: Identifiable, Equatable {
        let id: Int
        let paragraph: Int
        let range: NSRange
        let snippet: String
    }

    static func ranges(of query: String, in text: String) -> [NSRange] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let ns = text as NSString
        var found: [NSRange] = []
        var searchRange = NSRange(location: 0, length: ns.length)
        while searchRange.length > 0 {
            let r = ns.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange)
            if r.location == NSNotFound { break }
            found.append(r)
            let next = r.location + max(r.length, 1)
            guard next < ns.length else { break }
            searchRange = NSRange(location: next, length: ns.length - next)
        }
        return found
    }

    static func hits(for query: String, in paragraphs: [String], limit: Int = 500) -> [Hit] {
        var hits: [Hit] = []
        for (index, text) in paragraphs.enumerated() {
            for r in ranges(of: query, in: text) {
                hits.append(Hit(id: hits.count, paragraph: index, range: r, snippet: snippet(text, around: r)))
                if hits.count >= limit { return hits }
            }
        }
        return hits
    }

    static func snippet(_ text: String, around range: NSRange, radius: Int = 36) -> String {
        let ns = text as NSString
        let start = max(0, range.location - radius)
        let end = min(ns.length, NSMaxRange(range) + radius)
        var s = ns.substring(with: NSRange(location: start, length: end - start))
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if start > 0 { s = "…" + s }
        if end < ns.length { s += "…" }
        return s
    }
}

/// Splits text into sentences for read aloud.
enum SentenceSplitter {
    static func ranges(in text: String) -> [NSRange] {
        let ns = text as NSString
        var out: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.bySentences]) { sub, range, _, _ in
            if let sub, !sub.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(range)
            }
        }
        if out.isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out.append(NSRange(location: 0, length: ns.length))
        }
        return out
    }
}

/// Reads a text file in whatever common encoding it uses.
enum TextLoader {
    static func load(_ url: URL) throws -> String {
        // Mapped: a 20 MB file's bytes are paged in from disk instead of being a second dirty copy next to the String.
        try decode(try Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func decode(_ data: Data) throws -> String {
        let bytes = [UInt8](data.prefix(3))
        if bytes.count >= 2, (bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF),
           let s = String(data: data, encoding: .utf16) {
            return s
        }
        if let s = String(data: data, encoding: .utf8) {
            return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
        }
        if let s = String(data: data, encoding: .windowsCP1252) { return s }
        if let s = String(data: data, encoding: .isoLatin1) { return s }
        throw CocoaError(.fileReadInapplicableStringEncoding)
    }
}
