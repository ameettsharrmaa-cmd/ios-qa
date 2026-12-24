import Foundation

/// RFC 4180 CSV: quoted fields, doubled quotes, commas and line breaks inside quotes, CRLF or LF.
enum CSV {
    /// Picks comma, semicolon or tab by counting them on the first line (outside quotes).
    static func detectDelimiter(_ text: String) -> Character {
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var inQuotes = false
        for scalar in text.unicodeScalars {
            if scalar == "\"" { inQuotes.toggle(); continue }
            if inQuotes { continue }
            if scalar == "\n" || scalar == "\r" { break }
            let c = Character(scalar)
            if counts[c] != nil { counts[c, default: 0] += 1 }
        }
        let best = counts.max { a, b in a.value != b.value ? a.value < b.value : a.key != "," }
        return (best?.value ?? 0) > 0 ? best!.key : ","
    }

    /// Blank lines are skipped unless `keepBlankLines` is set; then they are rows with one empty field.
    static func parse(_ text: String, delimiter: Character? = nil, keepBlankLines: Bool = false) -> [[String]] {
        let delim = (delimiter ?? detectDelimiter(text)).unicodeScalars.first ?? ","
        var scalars = Array(text.unicodeScalars)
        if scalars.first == "\u{FEFF}" { scalars.removeFirst() }

        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var inQuotes = false
        var rowHasContent = false
        var i = 0
        let quote: Unicode.Scalar = "\""

        func endField() {
            row.append(String(field))
            field = String.UnicodeScalarView()
        }

        while i < scalars.count {
            let c = scalars[i]
            if inQuotes {
                if c == quote {
                    if i + 1 < scalars.count, scalars[i + 1] == quote {
                        field.append(quote)
                        i += 2
                        continue
                    }
                    inQuotes = false
                } else {
                    field.append(c)
                }
                i += 1
                continue
            }
            switch c {
            case quote where field.isEmpty:
                inQuotes = true
                rowHasContent = true
            case delim:
                endField()
                rowHasContent = true
            case "\r", "\n":
                if rowHasContent || !field.isEmpty || keepBlankLines {
                    endField()
                    rows.append(row)
                }
                row = []
                rowHasContent = false
                if c == "\r", i + 1 < scalars.count, scalars[i + 1] == "\n" { i += 1 }
            default:
                field.append(c)
                rowHasContent = true
            }
            i += 1
        }
        if rowHasContent || !field.isEmpty {
            endField()
            rows.append(row)
        }
        return rows
    }

    static func escape(_ field: String, delimiter: Character = ",") -> String {
        let needsQuotes = field.contains(delimiter) || field.contains("\"") || field.contains("\n")
            || field.contains("\r") || field.hasPrefix(" ") || field.hasSuffix(" ")
        guard needsQuotes else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func write(_ rows: [[String]], delimiter: Character = ",") -> String {
        rows.map { $0.map { escape($0, delimiter: delimiter) }.joined(separator: String(delimiter)) }
            .joined(separator: "\r\n") + (rows.isEmpty ? "" : "\r\n")
    }

    /// Numbers that would lose digits as a number: "007", or more than the 15 digits Excel keeps.
    private static func isCode(_ s: String) -> Bool {
        let digits = s.hasPrefix("-") ? s.dropFirst() : Substring(s)
        guard digits.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return false }
        return digits.utf8.count > 15 || (digits.hasPrefix("0") && digits.utf8.count > 1)
    }

    /// Builds a sheet from parsed rows. Numbers stay numbers; everything else is kept as text
    /// (a field like "=cmd" becomes text, never a formula).
    static func sheet(from rows: [[String]], name: String) -> Sheet {
        var sheet = Sheet(name: name)
        var maxCol = 0
        for (r, fields) in rows.enumerated() where r < Sheet.maxRowCount {
            for (c, value) in fields.enumerated() where c < Sheet.maxColCount && !value.isEmpty {
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                let input = Calculator.parseNumber(value) != nil && !isCode(trimmed) ? trimmed : Cell.textInput(value)
                sheet.cells[CellRef(row: r, col: c)] = Cell(input: input)
                maxCol = max(maxCol, c)
            }
        }
        sheet.rowCount = min(Sheet.maxRowCount, max(100, rows.count + 50))
        sheet.colCount = min(Sheet.maxColCount, max(26, maxCol + 6))
        return sheet
    }

    /// Exports what each cell shows. Numbers and dates are written the US way in every region, so that the
    /// commas between fields stay clear.
    static func export(_ sheet: Sheet, calc: Calculator, delimiter: Character = ",") -> String {
        guard let used = sheet.usedRange else { return "" }
        var rows: [[String]] = []
        for r in 0...used.bottom {
            var fields: [String] = []
            for c in 0...used.right {
                let ref = CellRef(row: r, col: c)
                let value = calc.value(at: ref)
                let style = sheet.style(ref)
                if style.format == .general, case .number(let n) = value {
                    // Every digit Excel keeps, not only the ones that fit on the screen.
                    fields.append(CellFormatter.general(n, digits: 15))
                } else {
                    fields.append(CellFormatter.display(value, style: style, formats: .us))
                }
            }
            rows.append(fields)
        }
        return write(rows, delimiter: delimiter)
    }

    /// Text from Excel/Numbers clipboards is tab-separated. Text without tabs is one column: its commas are
    /// part of the text.
    static func parseClipboard(_ text: String) -> [[String]] {
        parse(text, delimiter: "\t", keepBlankLines: true)
    }
}
