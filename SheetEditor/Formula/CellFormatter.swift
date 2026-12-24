import Foundation

/// How one region writes numbers and dates. The screen uses the iPhone's region; files use `us`.
final class LocaleFormats {
    let locale: Locale
    let decimal: String
    /// Every character accepted between thousands ("," or "." or the kinds of space).
    let groups: String
    let datePattern: String
    let dayFirst: Bool
    /// What may stand between day, month and year.
    let dateSeparators: Set<Character>
    fileprivate let number: NumberFormatter
    fileprivate let currency: NumberFormatter
    fileprivate let date: DateFormatter

    static let us = LocaleFormats(Locale(identifier: "en_US"))
    private static var last: LocaleFormats?

    /// The region set on this iPhone. Made again only when the user changes it.
    static var current: LocaleFormats {
        let now = Locale.current
        if let last, last.locale == now { return last }
        let made = LocaleFormats(now)
        last = made
        return made
    }

    init(_ locale: Locale) {
        self.locale = locale
        // Typed numbers are read with the digits 0-9, so they are shown with them too.
        var shown = locale
        if locale.numberingSystem.identifier != "latn" {
            var parts = Locale.Components(locale: locale)
            parts.numberingSystem = Locale.NumberingSystem("latn")
            shown = Locale(components: parts)
        }
        let number = NumberFormatter()
        number.locale = shown
        number.numberStyle = .decimal
        number.minimumFractionDigits = 2
        number.maximumFractionDigits = 2
        self.number = number
        let currency = NumberFormatter()
        currency.locale = shown
        currency.numberStyle = .currency
        currency.minimumFractionDigits = 2
        currency.maximumFractionDigits = 2
        self.currency = currency

        decimal = number.decimalSeparator ?? "."
        let group = number.groupingSeparator ?? ","
        switch group {
        case " ", "\u{A0}", "\u{202F}": groups = " \u{A0}\u{202F}"
        case "’", "'": groups = "’'"
        default: groups = group
        }

        var pattern = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? "M/d/y"
        // Regions with another calendar get an era name ("G"); spreadsheets count in the Gregorian calendar.
        if pattern.contains("G") { pattern = "d/M/y" }
        datePattern = pattern
        if let d = pattern.firstIndex(of: "d"), let m = pattern.firstIndex(of: "M") { dayFirst = d < m } else { dayFirst = false }
        dateSeparators = Set("/").union(pattern.filter { "/.-".contains($0) })
        let date = DateFormatter()
        date.locale = shown
        date.timeZone = TimeZone(identifier: "UTC")
        date.calendar = Calendar(identifier: .gregorian)
        date.dateFormat = pattern
        self.date = date
    }
}

/// Turns values into display text and recognises typed currency, percents and dates.
enum CellFormatter {
    /// Excel serial day 25569 is 1970-01-01 (the 1900 date system, which counts the fake 1900-02-29).
    static let unixEpochSerial = 25569.0

    static func display(_ value: FormulaValue, format: NumberFormat, formats: LocaleFormats = .current) -> String {
        display(value, style: CellStyle(format: format), formats: formats)
    }

    static func display(_ value: FormulaValue, style: CellStyle, formats: LocaleFormats = .current) -> String {
        switch value {
        case .empty: return ""
        case .text(let s): return s
        case .bool(let b): return b ? "TRUE" : "FALSE"
        case .error(let e): return e.rawValue
        case .number(let n): return display(number: n, style: style, formats: formats)
        }
    }

    private static func display(number n: Double, style: CellStyle, formats: LocaleFormats) -> String {
        switch style.format {
        case .general:
            return local(general(n), formats)
        case .number:
            return formats.number.string(from: NSNumber(value: n)) ?? general(n)
        case .currency:
            let symbol = style.currency ?? "$"
            if formats.currency.currencySymbol != symbol { formats.currency.currencySymbol = symbol }
            let s = formats.currency.string(from: NSNumber(value: abs(n))) ?? "$" + general(abs(n))
            return n < 0 ? "-" + s : s
        case .percent:
            let s = formats.number.string(from: NSNumber(value: n * 100)) ?? general(n * 100)
            return s + "%"
        case .date:
            guard n > 0, n < 2_958_466 else { return local(general(n), formats) }
            return formats.date.string(from: date(fromSerial: n))
        case .time:
            guard n >= 0, n < 2_958_466 else { return local(general(n), formats) }
            // "[h]:mm" counts on past 24 hours; the others show the time of day.
            let elapsed = style.formatID == 46 || style.formatCode?.contains("[") == true
            return time(seconds: elapsed ? Int((n * 86_400).rounded()) : Int((n * 86_400).rounded()) % 86_400)
        case .dateTime:
            guard n > 0, n < 2_958_466 else { return local(general(n), formats) }
            let seconds = Int((n * 86_400).rounded())
            return formats.date.string(from: date(fromSerial: Double(seconds / 86_400))) + " " + time(seconds: seconds % 86_400)
        }
    }

    private static func time(seconds: Int) -> String {
        let s = String(format: "%d:%02d", seconds / 3600, seconds / 60 % 60)
        return seconds % 60 == 0 ? s : s + String(format: ":%02d", seconds % 60)
    }

    private static func local(_ s: String, _ formats: LocaleFormats) -> String {
        formats.decimal == "." ? s : s.replacingOccurrences(of: ".", with: formats.decimal)
    }

    /// A stored constant as the user would type it: numbers get the region's decimal sign.
    static func editText(_ input: String, formats: LocaleFormats = .current) -> String {
        guard formats.decimal != ".", Calculator.parseNumber(input) != nil else { return input }
        return local(input, formats)
    }

    /// Excel's "General": integers without decimals, otherwise up to 10 significant digits.
    static func general(_ n: Double, digits: Int = 10) -> String {
        if n == 0 { return "0" }
        if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
        var s = String(format: "%.\(digits)G", n)
        if s.contains("E") {
            // 1.5E+20 style: tidy the mantissa.
            let parts = s.components(separatedBy: "E")
            var mantissa = parts[0]
            if mantissa.contains(".") {
                while mantissa.hasSuffix("0") { mantissa.removeLast() }
                if mantissa.hasSuffix(".") { mantissa.removeLast() }
            }
            s = mantissa + "E" + (parts.count > 1 ? parts[1] : "")
        }
        return s
    }

    static func date(fromSerial n: Double) -> Date {
        Date(timeIntervalSince1970: (n - unixEpochSerial) * 86_400)
    }

    static func serial(from date: Date) -> Double {
        (date.timeIntervalSince1970 / 86_400).rounded(.down) + unixEpochSerial
    }

    /// Recognises "$1,200.50", "15%", "2026-12-31", "14:30", and dates and "1,234" as the region writes them.
    /// Returns the input to store and the number format it suggests (nil = keep the cell's format).
    static func interpret(_ raw: String, formats: LocaleFormats = .current)
        -> (input: String, format: NumberFormat?, currency: String?) {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, !s.hasPrefix("="), !s.hasPrefix("'") else { return (raw, nil, nil) }
        if let n = typedNumber(s, formats) {
            // Kept as typed when it is a plain number already ("007", "1e3").
            return (Calculator.parseNumber(s) == n ? s : numberText(n), nil, nil)
        }

        // Currency: $12, -$12.50, $-12, €5, 5 €
        var body = s
        var negative = false
        if body.hasPrefix("-") { negative = true; body.removeFirst() }
        if let symbol = [body.first, body.last].compactMap({ $0 }).first(where: isCurrencySymbol) {
            if body.first == symbol { body.removeFirst() } else { body.removeLast() }
            body = body.trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("-") { negative.toggle(); body.removeFirst() }
            guard let n = typedNumber(body, formats) else { return (raw, nil, nil) }
            return (numberText(negative ? -n : n), .currency, symbol == "$" ? nil : String(symbol))
        }

        // Percent: 15%, -2.5%
        if s.hasSuffix("%"), let n = typedNumber(s.dropLast().trimmingCharacters(in: .whitespaces), formats) {
            return (numberText(n / 100), .percent, nil)
        }
        if let n = typedDate(s, formats) { return (numberText(n), .date, nil) }
        if let n = typedTime(s) { return (numberText(n), .time, nil) }
        return (raw, nil, nil)
    }

    static func isCurrencySymbol(_ c: Character) -> Bool {
        c.unicodeScalars.first?.properties.generalCategory == .currencySymbol
    }

    /// A number as the region writes it: "1,234.5" or "1.234,5", also "1,23,456".
    private static func typedNumber(_ s: String, _ formats: LocaleFormats) -> Double? {
        let plain = Calculator.parseNumber(s)
        let hasGroups = s.contains { formats.groups.contains($0) }
        guard hasGroups || (formats.decimal != "." && s.contains(formats.decimal)) else { return plain }
        let decimal = NSRegularExpression.escapedPattern(for: formats.decimal)
        let group = "[" + NSRegularExpression.escapedPattern(for: formats.groups) + "]"
        let grouped = "^[+-]?\\d{1,3}(\(group)\\d{2,3})*\(group)\\d{3}(\(decimal)\\d+)?$"
        let simple = "^[+-]?\\d*\(decimal)\\d+$"
        guard (hasGroups && s.range(of: grouped, options: .regularExpression) != nil)
                || s.range(of: simple, options: .regularExpression) != nil else { return plain }
        let digits = s.filter { !formats.groups.contains($0) }
        return Calculator.parseNumber(digits.replacingOccurrences(of: formats.decimal, with: "."))
    }

    /// "2026-12-31" everywhere; "12/31/2026" or "31/12/2026" in the order the region uses.
    private static func typedDate(_ s: String, _ formats: LocaleFormats) -> Double? {
        guard let separator = s.first(where: { !$0.isNumber }) else { return nil }
        let parts = s.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }) else { return nil }
        let order: [Int]
        if separator == "-", parts[0].count == 4, parts[1].count == 2, parts[2].count == 2 {
            order = [0, 1, 2]
        } else {
            guard formats.dateSeparators.contains(separator), parts[0].count <= 2, parts[1].count <= 2, parts[2].count == 4 else { return nil }
            order = formats.dayFirst ? [2, 1, 0] : [2, 0, 1]
        }
        guard let year = Int(parts[order[0]]), let month = Int(parts[order[1]]), let day = Int(parts[order[2]]),
              year >= 1900 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return nil }
        return serial(from: date)
    }

    /// "9:15" or "14:30:05".
    private static func typedTime(_ s: String) -> Double? {
        guard s.range(of: "^\\d{1,2}:\\d{2}(:\\d{2})?$", options: .regularExpression) != nil else { return nil }
        let parts = s.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2, parts[0] < 24, parts[1] < 60, parts.count == 2 || parts[2] < 60 else { return nil }
        let seconds = parts[0] * 3600 + parts[1] * 60 + (parts.count == 3 ? parts[2] : 0)
        return Double(seconds) / 86_400
    }

    /// Shortest text that round-trips the number.
    static func numberText(_ n: Double) -> String {
        if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
        return String(n)
    }
}
