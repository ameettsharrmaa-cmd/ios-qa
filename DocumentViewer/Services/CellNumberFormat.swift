import Foundation

/// Shows a number the way Excel would for a cell's number format (the job of POI's DataFormatter on Android).
enum CellNumberFormat {
    static let builtIn: [Int: String] = [
        1: "0", 2: "0.00", 3: "#,##0", 4: "#,##0.00", 5: "#,##0", 6: "#,##0", 7: "#,##0.00", 8: "#,##0.00", 9: "0%", 10: "0.00%", 11: "0.00E+00",
        14: "m/d/yy", 15: "d-mmm-yy", 16: "d-mmm", 17: "mmm-yy", 18: "h:mm AM/PM", 19: "h:mm:ss AM/PM",
        20: "h:mm", 21: "h:mm:ss", 22: "m/d/yy h:mm", 37: "#,##0;(#,##0)", 38: "#,##0;(#,##0)",
        39: "#,##0.00;(#,##0.00)", 40: "#,##0.00;(#,##0.00)", 41: "#,##0", 42: "#,##0", 43: "#,##0.00", 44: "#,##0.00", 45: "mm:ss", 46: "h:mm:ss", 47: "mm:ss.0",
    ]

    /// A number without a format: whole numbers without decimals, others with up to 10 significant digits.
    static func general(_ value: Double) -> String {
        if !value.isFinite { return "" }
        if value == value.rounded() && abs(value) < 1e15 { return String(Int64(value)) }
        return String(format: "%.10g", value)
    }

    /// One piece of a format code: literal text or a run of format letters.
    private struct Piece {
        var literal: Bool
        var text: String
    }

    /// Splits the first (or negative) section of a format code into literal text and code letters.
    private static func pieces(_ code: String) -> [Piece] {
        var out: [Piece] = []
        func add(_ text: String, literal: Bool) {
            if text.isEmpty { return }
            if let last = out.last, last.literal == literal {
                out[out.count - 1].text += text
            } else {
                out.append(Piece(literal: literal, text: text))
            }
        }
        let chars = Array(code)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                var j = i + 1
                var text = ""
                while j < chars.count && chars[j] != "\"" { text.append(chars[j]); j += 1 }
                add(text, literal: true)
                i = j + 1
            } else if ch == "[" {
                var j = i + 1
                var inside = ""
                while j < chars.count && chars[j] != "]" { inside.append(chars[j]); j += 1 }
                // "[$€-407]" carries a currency sign; colours and conditions are dropped.
                if inside.hasPrefix("$") {
                    let afterDollar = String(inside.dropFirst())
                    let sign: String = afterDollar.components(separatedBy: "-").first ?? ""
                    add(sign, literal: true)
                }
                i = j + 1
            } else if ch == "\\" {
                if i + 1 < chars.count { add(String(chars[i + 1]), literal: true) }
                i += 2
            } else if ch == "_" || ch == "*" {
                // "_x" leaves a gap as wide as x; "*x" repeats x: neither shows a character here.
                i += 2
            } else {
                add(String(ch), literal: false)
                i += 1
            }
        }
        return out
    }

    private static func sections(_ code: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quoted = false
        for ch in code {
            if ch == "\"" { quoted.toggle() }
            if ch == ";" && !quoted {
                out.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        out.append(current)
        return out
    }

    static func isDate(_ code: String) -> Bool {
        let letters = pieces(sections(code)[0]).filter { !$0.literal }.map { $0.text }.joined().lowercased()
        if letters.contains("general") { return false }
        if letters.contains("y") || letters.contains("d") || letters.contains("h") || letters.contains("s") { return true }
        return letters.contains("m") && !letters.contains("0") && !letters.contains("#")
    }

    static func format(_ value: Double, formatID: Int, code: String?) -> String {
        let pattern: String = code ?? builtIn[formatID] ?? "General"
        let lower = pattern.lowercased()
        if lower == "general" || pattern == "@" || pattern.isEmpty { return general(value) }
        if isDate(pattern) { return date(value, pattern: pattern) }
        let parts = sections(pattern)
        if value < 0 && parts.count > 1 { return number(abs(value), section: parts[1], negative: false) }
        return number(abs(value), section: parts[0], negative: value < 0)
    }

    private static func number(_ value: Double, section: String, negative: Bool) -> String {
        let list = pieces(section)
        var prefix = ""
        var suffix = ""
        var code = ""
        for piece in list {
            if piece.literal {
                if code.isEmpty { prefix += piece.text } else { suffix += piece.text }
                continue
            }
            for ch in piece.text {
                if "0#?.,%Ee+".contains(ch) {
                    code.append(ch)
                } else if ch == "-" && !code.isEmpty && (code.hasSuffix("E") || code.hasSuffix("e")) {
                    code.append(ch)
                } else if code.isEmpty {
                    prefix.append(ch)
                } else {
                    suffix.append(ch)
                }
            }
        }
        if code.isEmpty { return prefix + general(value) + suffix }
        let percent = code.contains("%")
        let shown: Double = percent ? value * 100 : value
        if code.contains("E") || code.contains("e") {
            return (negative ? "-" : "") + prefix + String(format: "%.2E", shown) + suffix
        }
        var decimals = 0
        if let dot = code.firstIndex(of: ".") {
            decimals = code[code.index(after: dot)...].filter { $0 == "0" || $0 == "#" || $0 == "?" }.count
        }
        let grouping = code.contains(",")
        var digits = String(format: "%.\(decimals)f", shown)
        if grouping { digits = group(digits) }
        return (negative ? "-" : "") + prefix + digits + (percent ? "%" : "") + suffix
    }

    /// "1234567.5" -> "1,234,567.5".
    static func group(_ digits: String) -> String {
        let parts = digits.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let whole = Array(parts[0])
        var out = ""
        for (i, ch) in whole.enumerated() {
            let left = whole.count - i
            if i > 0 && left % 3 == 0 && ch != "-" && out.last != "-" { out.append(",") }
            out.append(ch)
        }
        return parts.count > 1 ? out + "." + parts[1] : out
    }

    private static func date(_ serial: Double, pattern: String) -> String {
        let list = pieces(sections(pattern)[0])
        // Runs of the same letter, in order.
        var tokens: [(kind: Character, text: String, literal: Bool)] = []
        var usesAmPm = false
        for piece in list {
            if piece.literal {
                tokens.append((kind: " ", text: piece.text, literal: true))
                continue
            }
            let chars = Array(piece.text)
            var i = 0
            while i < chars.count {
                let rest = String(chars[i...]).uppercased()
                if rest.hasPrefix("AM/PM") {
                    tokens.append((kind: "a", text: "a", literal: false))
                    usesAmPm = true
                    i += 5
                    continue
                }
                if rest.hasPrefix("A/P") {
                    tokens.append((kind: "a", text: "a", literal: false))
                    usesAmPm = true
                    i += 3
                    continue
                }
                let lower: Character = String(chars[i]).lowercased().first ?? chars[i]
                if "ymdhs".contains(lower) {
                    var j = i
                    while j < chars.count && String(chars[j]).lowercased() == String(lower) { j += 1 }
                    tokens.append((kind: lower, text: String(repeating: String(lower), count: j - i), literal: false))
                    i = j
                } else if chars[i] == "0" {
                    // Fractions of a second ("ss.0") are not shown.
                    i += 1
                } else {
                    tokens.append((kind: " ", text: String(chars[i]), literal: true))
                    i += 1
                }
            }
        }
        var format = ""
        for (index, token) in tokens.enumerated() {
            if token.literal {
                format += "'" + token.text.replacingOccurrences(of: "'", with: "''") + "'"
                continue
            }
            let count = token.text.count
            switch token.kind {
            case "y": format += count <= 2 ? "yy" : "yyyy"
            case "d": format += count == 1 ? "d" : (count == 2 ? "dd" : (count == 3 ? "EEE" : "EEEE"))
            case "h": format += usesAmPm ? (count == 1 ? "h" : "hh") : (count == 1 ? "H" : "HH")
            case "s": format += count == 1 ? "s" : "ss"
            case "a": format += "a"
            case "m":
                var previous: Character = " "
                var k = index - 1
                while k >= 0 { if !tokens[k].literal { previous = tokens[k].kind; break }; k -= 1 }
                var next: Character = " "
                k = index + 1
                while k < tokens.count { if !tokens[k].literal { next = tokens[k].kind; break }; k += 1 }
                if previous == "h" || next == "s" {
                    format += count == 1 ? "m" : "mm"
                } else {
                    format += count == 1 ? "M" : (count == 2 ? "MM" : (count == 3 ? "MMM" : (count == 4 ? "MMMM" : "MMMMM")))
                }
            default: break
            }
        }
        // Excel day 0 is 30 December 1899.
        let seconds: Double = (serial - 25569) * 86400
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter.string(from: Date(timeIntervalSince1970: seconds.rounded()))
    }
}

