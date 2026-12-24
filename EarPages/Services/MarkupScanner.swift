import Foundation

/// A forgiving tag scanner for the XML and XHTML inside EPUB files. Real books contain HTML entities, unclosed tags and
/// undeclared prefixes that make XMLParser give up, so this one never fails: it reports what it can.
/// Names are lowercased and lose their prefix ("dc:title" -> "title"). Pure, unit-tested.
enum MarkupScanner {
    enum Event: Equatable {
        case open(name: String, attributes: [String: String], selfClosing: Bool)
        case close(name: String)
        case text(String)
    }

    private static let lt: UInt8 = 60
    private static let gt: UInt8 = 62
    private static let slash: UInt8 = 47
    private static let equals: UInt8 = 61
    private static let bang: UInt8 = 33
    private static let question: UInt8 = 63

    static func scan(_ bytes: [UInt8], _ handle: (Event) -> Void) {
        let n = bytes.count
        var i = 0
        var textStart = 0

        func flush(_ end: Int) {
            guard end > textStart else { return }
            handle(.text(decodeEntities(String(decoding: bytes[textStart..<end], as: UTF8.self))))
        }

        while i < n {
            guard bytes[i] == lt, i + 1 < n else { i += 1; continue }
            let c = bytes[i + 1]
            if c == bang {
                flush(i)
                i = skipDeclaration(bytes, at: i, handle)
                textStart = i
            } else if c == question {
                flush(i)
                i = (find("?>", in: bytes, from: i + 2).map { $0 + 2 }) ?? n
                textStart = i
            } else if c == slash {
                flush(i)
                var j = i + 2
                while j < n, bytes[j] != gt { j += 1 }
                let raw = String(decoding: bytes[min(i + 2, j)..<j], as: UTF8.self)
                handle(.close(name: localName(raw.trimmingCharacters(in: .whitespacesAndNewlines))))
                i = min(j + 1, n)
                textStart = i
            } else if isLetter(c) {
                flush(i)
                let tag = parseTag(bytes, from: i + 1)
                handle(.open(name: tag.name, attributes: tag.attributes, selfClosing: tag.selfClosing))
                i = tag.end
                if !tag.selfClosing, tag.name == "script" || tag.name == "style" {
                    // Raw content: a "<" in here isn't a tag.
                    i = find("</" + tag.name, in: bytes, from: i) ?? n
                }
                textStart = i
            } else {
                i += 1 // a stray "<" in the text
            }
        }
        flush(n)
    }

    // MARK: - Pieces

    /// Comments, CDATA and DOCTYPE (with an internal subset). Returns the index after it.
    private static func skipDeclaration(_ bytes: [UInt8], at i: Int, _ handle: (Event) -> Void) -> Int {
        let n = bytes.count
        if matches("<!--", in: bytes, at: i) {
            return (find("-->", in: bytes, from: i + 4).map { $0 + 3 }) ?? n
        }
        if matches("<![CDATA[", in: bytes, at: i) {
            let start = i + 9
            let end = find("]]>", in: bytes, from: start) ?? n
            handle(.text(String(decoding: bytes[start..<end], as: UTF8.self)))
            return min(end + 3, n)
        }
        var depth = 0
        var j = i + 2
        while j < n {
            if bytes[j] == 91 { depth += 1 }
            if bytes[j] == 93 { depth -= 1 }
            if bytes[j] == gt, depth <= 0 { return j + 1 }
            j += 1
        }
        return n
    }

    private static func parseTag(_ bytes: [UInt8], from start: Int)
        -> (name: String, attributes: [String: String], selfClosing: Bool, end: Int) {
        let n = bytes.count
        var i = start
        while i < n, !isSpace(bytes[i]), bytes[i] != gt, bytes[i] != slash { i += 1 }
        let name = localName(String(decoding: bytes[start..<i], as: UTF8.self))
        var attributes: [String: String] = [:]
        while i < n {
            while i < n, isSpace(bytes[i]) { i += 1 }
            guard i < n else { break }
            if bytes[i] == gt { return (name, attributes, false, i + 1) }
            if bytes[i] == slash {
                if i + 1 < n, bytes[i + 1] == gt { return (name, attributes, true, i + 2) }
                i += 1
                continue
            }
            let keyStart = i
            while i < n, !isSpace(bytes[i]), bytes[i] != equals, bytes[i] != gt, bytes[i] != slash { i += 1 }
            guard i > keyStart else { i += 1; continue } // a stray "="
            let key = String(decoding: bytes[keyStart..<i], as: UTF8.self).lowercased()
            while i < n, isSpace(bytes[i]) { i += 1 }
            var value = ""
            if i < n, bytes[i] == equals {
                i += 1
                while i < n, isSpace(bytes[i]) { i += 1 }
                if i < n, bytes[i] == 34 || bytes[i] == 39 {
                    let quote = bytes[i]
                    let valueStart = i + 1
                    var j = valueStart
                    while j < n, bytes[j] != quote { j += 1 }
                    value = String(decoding: bytes[valueStart..<j], as: UTF8.self)
                    i = min(j + 1, n)
                } else {
                    let valueStart = i
                    while i < n, !isSpace(bytes[i]), bytes[i] != gt { i += 1 }
                    value = String(decoding: bytes[valueStart..<i], as: UTF8.self)
                }
            }
            let decoded = decodeEntities(value)
            attributes[key] = decoded
            let short = localName(key)
            if attributes[short] == nil { attributes[short] = decoded }
        }
        return (name, attributes, false, n)
    }

    private static func localName(_ raw: String) -> String {
        let lower = raw.lowercased()
        guard let colon = lower.lastIndex(of: ":") else { return lower }
        return String(lower[lower.index(after: colon)...])
    }

    private static func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 10 || b == 13 || b == 9 || b == 12 }

    private static func isLetter(_ b: UInt8) -> Bool { (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 }

    private static func matches(_ word: String, in bytes: [UInt8], at i: Int) -> Bool {
        let w = Array(word.utf8)
        guard i >= 0, i + w.count <= bytes.count else { return false }
        for k in 0..<w.count where asciiLower(bytes[i + k]) != asciiLower(w[k]) { return false }
        return true
    }

    private static func asciiLower(_ b: UInt8) -> UInt8 { (b >= 65 && b <= 90) ? b + 32 : b }

    private static func find(_ word: String, in bytes: [UInt8], from start: Int) -> Int? {
        let w = Array(word.utf8).map { asciiLower($0) }
        guard let first = w.first else { return nil }
        var i = max(start, 0)
        while i + w.count <= bytes.count {
            if asciiLower(bytes[i]) == first {
                var k = 1
                while k < w.count, asciiLower(bytes[i + k]) == w[k] { k += 1 }
                if k == w.count { return i }
            }
            i += 1
        }
        return nil
    }

    // MARK: - Entities

    static func decodeEntities(_ s: String) -> String {
        guard s.utf8.contains(38) else { return s }
        var out = ""
        var rest = s[s.startIndex...]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semi = after.prefix(12).firstIndex(of: ";"), let decoded = entity(String(after[..<semi])) {
                out += decoded
                rest = after[after.index(after: semi)...]
            } else {
                out += "&"
                rest = after
            }
        }
        out += rest
        return out
    }

    private static func entity(_ name: String) -> String? {
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let code: UInt32?
            if let first = digits.first, first == "x" || first == "X" {
                code = UInt32(digits.dropFirst(), radix: 16)
            } else {
                code = UInt32(digits)
            }
            guard let code, code != 0, let scalar = Unicode.Scalar(code) else { return nil }
            return String(Character(scalar))
        }
        return named[name]
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "shy": "\u{00AD}",
        "ndash": "–", "mdash": "—", "hellip": "…", "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“",
        "rdquo": "”", "bdquo": "„", "laquo": "«", "raquo": "»", "bull": "•", "middot": "·", "copy": "©", "reg": "®",
        "trade": "™", "deg": "°", "plusmn": "±", "times": "×", "divide": "÷", "frac12": "½", "frac14": "¼",
        "frac34": "¾", "sect": "§", "para": "¶", "dagger": "†", "Dagger": "‡", "cent": "¢", "pound": "£", "euro": "€",
        "yen": "¥", "iexcl": "¡", "iquest": "¿", "ordf": "ª", "ordm": "º", "ensp": " ", "emsp": " ", "thinsp": " ",
        "zwnj": "\u{200C}", "zwj": "\u{200D}", "szlig": "ß", "aelig": "æ", "AElig": "Æ", "oelig": "œ", "OElig": "Œ",
        "agrave": "à", "aacute": "á", "acirc": "â", "atilde": "ã", "auml": "ä", "aring": "å", "ccedil": "ç",
        "egrave": "è", "eacute": "é", "ecirc": "ê", "euml": "ë", "igrave": "ì", "iacute": "í", "icirc": "î",
        "iuml": "ï", "ntilde": "ñ", "ograve": "ò", "oacute": "ó", "ocirc": "ô", "otilde": "õ", "ouml": "ö",
        "oslash": "ø", "ugrave": "ù", "uacute": "ú", "ucirc": "û", "uuml": "ü", "yacute": "ý", "yuml": "ÿ",
        "Agrave": "À", "Aacute": "Á", "Acirc": "Â", "Atilde": "Ã", "Auml": "Ä", "Aring": "Å", "Ccedil": "Ç",
        "Egrave": "È", "Eacute": "É", "Ecirc": "Ê", "Euml": "Ë", "Igrave": "Ì", "Iacute": "Í", "Icirc": "Î",
        "Iuml": "Ï", "Ntilde": "Ñ", "Ograve": "Ò", "Oacute": "Ó", "Ocirc": "Ô", "Otilde": "Õ", "Ouml": "Ö",
        "Oslash": "Ø", "Ugrave": "Ù", "Uacute": "Ú", "Ucirc": "Û", "Uuml": "Ü", "Yacute": "Ý"
    ]
}

/// The readable text of one XHTML file: paragraphs separated by "\n".
struct MarkupText {
    var text: String
    /// UTF-16 offsets in `text` of the element ids that were asked for.
    var anchors: [String: Int]
    var firstHeading: String?

    private static let skipped: Set<String> = ["head", "script", "style", "svg", "math", "rt", "rp", "audio", "video",
                                               "object", "iframe", "template"]
    private static let blocks: Set<String> = [
        "p", "div", "section", "article", "aside", "header", "footer", "main", "nav", "h1", "h2", "h3", "h4", "h5",
        "h6", "li", "ul", "ol", "dl", "dt", "dd", "blockquote", "pre", "figure", "figcaption", "table", "tr", "hr",
        "br", "body", "address", "center", "caption"
    ]
    private static let headings: Set<String> = ["h1", "h2", "h3"]

    static func convert(_ bytes: [UInt8], anchors wanted: Set<String> = []) -> MarkupText {
        var builder = Builder(wanted: wanted)
        MarkupScanner.scan(bytes) { event in builder.handle(event) }
        return MarkupText(text: builder.out, anchors: builder.anchors, firstHeading: builder.heading)
    }

    private struct Builder {
        let wanted: Set<String>
        var out = ""
        var anchors: [String: Int] = [:]
        var heading: String?
        private var length = 0
        private var pendingBreak = false
        private var pendingSpace = false
        private var skipName: String?
        private var skipDepth = 0
        private var headingText: String?

        init(wanted: Set<String>) { self.wanted = wanted }

        mutating func handle(_ event: MarkupScanner.Event) {
            switch event {
            case .open(let name, let attributes, let selfClosing):
                open(name, attributes, selfClosing)
            case .close(let name):
                close(name)
            case .text(let s):
                if skipName == nil { append(s) }
            }
        }

        private mutating func open(_ name: String, _ attributes: [String: String], _ selfClosing: Bool) {
            if name == "body" { skipName = nil } // an unclosed <head> must not swallow the page
            if let skipping = skipName {
                if name == skipping && !selfClosing { skipDepth += 1 }
                return
            }
            // Footnote markers ("12") would be read out in the middle of a sentence.
            let isNoteMark = name == "a" && (attributes["epub:type"] ?? "").contains("noteref")
            if MarkupText.skipped.contains(name) || isNoteMark {
                if !selfClosing { skipName = name; skipDepth = 1 }
                return
            }
            if MarkupText.blocks.contains(name) { breakLine() }
            if name == "td" || name == "th" { pendingSpace = length > 0 }
            for key in ["id", "name"] {
                if let id = attributes[key], wanted.contains(id), anchors[id] == nil {
                    anchors[id] = (pendingBreak && length > 0) ? length + 1 : length
                }
            }
            if MarkupText.headings.contains(name), heading == nil, !selfClosing { headingText = "" }
        }

        private mutating func close(_ name: String) {
            if let skipping = skipName {
                if name == skipping {
                    skipDepth -= 1
                    if skipDepth <= 0 { skipName = nil }
                }
                return
            }
            if MarkupText.headings.contains(name), let text = headingText {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { heading = trimmed }
                headingText = nil
            }
            if MarkupText.blocks.contains(name) { breakLine() }
        }

        private mutating func breakLine() {
            pendingBreak = true
            pendingSpace = false
            if headingText?.isEmpty == false { headingText?.append(" ") }
        }

        private mutating func append(_ s: String) {
            var run = String.UnicodeScalarView()
            var units = 0
            for scalar in s.unicodeScalars {
                if scalar.properties.isWhitespace {
                    pendingSpace = true
                    continue
                }
                let v = scalar.value
                if v == 0xAD || v == 0x200B || v == 0xFEFF || v < 32 { continue } // soft hyphens, zero-width space
                if pendingBreak {
                    if length + units > 0 { run.append("\n"); units += 1 }
                } else if pendingSpace, length + units > 0 {
                    run.append(" ")
                    units += 1
                }
                pendingBreak = false
                pendingSpace = false
                run.append(scalar)
                units += v > 0xFFFF ? 2 : 1
            }
            guard units > 0 else { return }
            let piece = String(run)
            out += piece
            length += units
            headingText?.append(piece.replacingOccurrences(of: "\n", with: " "))
        }
    }
}
