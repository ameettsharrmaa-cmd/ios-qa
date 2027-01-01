import PDFKit
import UIKit

/// PDF to Word: the words of the PDF as lines and tables, with their sizes, weight and colours.
extension Converters {

    /// A piece of a line that stands apart from the next one, as the cells of a table row do.
    struct WordCell: Equatable {
        var text: String
        var box: CGRect
        var size: CGFloat = 11
        var bold = false
        /// RRGGBB, nil for ordinary black text.
        var color: String?
    }

    enum WordBlock: Equatable {
        case line(WordLine)
        case table([[WordCell]])
    }

    // MARK: Reading the page

    /// Cuts the characters of a line where the gap is far wider than a space. Pure, tested.
    static func pieces(_ letters: [(character: Character, box: CGRect)], size: CGFloat) -> [(text: String, box: CGRect)] {
        var out: [(text: String, box: CGRect)] = []
        var text = ""
        var box = CGRect.null
        for letter in letters {
            if letter.character.isWhitespace {
                if !text.isEmpty { text.append(" ") }
                continue
            }
            if !box.isNull, letter.box.minX - box.maxX > max(12, 1.5 * size) {
                out.append((text: text.trimmingCharacters(in: .whitespaces), box: box))
                text = ""
                box = .null
            }
            text.append(letter.character)
            box = box.union(letter.box)
        }
        let rest = text.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { out.append((text: rest, box: box)) }
        return out
    }

    /// The pieces of one line of the page. The picture of the page shows where the wide gaps are; the words
    /// between them are asked for by their place. The pieces must have the letters of the line, or it stays whole.
    private static func pieces(of line: PDFSelection, on page: PDFPage, size: CGFloat, pixels: Pixels?) -> [(text: String, box: CGRect)] {
        let whole = line.bounds(for: page)
        let plain = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        func letters(_ text: String) -> String { text.filter { !$0.isWhitespace } }
        func complete(_ found: [(text: String, box: CGRect)]) -> Bool {
            found.count > 1 && letters(found.map { $0.text }.joined()) == letters(plain)
        }
        let areas = pixels?.inkAreas(in: whole, gap: max(12, 1.5 * size)) ?? []
        if areas.count > 1 {
            let middle = whole.insetBy(dx: 0, dy: whole.height * 0.25)
            let ways: [(CGRect) -> PDFSelection?] = [
                { page.selection(for: CGRect(x: $0.minX - 2, y: middle.minY, width: $0.width + 4, height: middle.height)) },
                { page.selection(from: CGPoint(x: $0.minX - 1, y: whole.midY), to: CGPoint(x: $0.maxX + 1, y: whole.midY)) },
            ]
            for way in ways {
                let found = areas.compactMap { area -> (text: String, box: CGRect)? in
                    guard let selection = way(area) else { return nil }
                    let text = (selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return nil }
                    let box = selection.bounds(for: page)
                    return (text: text, box: CGRect(x: box.minX, y: whole.minY, width: box.width, height: whole.height))
                }
                if complete(found) { return found }
            }
        }
        // By the places of the single letters.
        if let words = page.string as NSString? {
            var places: [(character: Character, box: CGRect)] = []
            for part in 0..<line.numberOfTextRanges(on: page) {
                let range = line.range(at: part, on: page)
                guard range.location != NSNotFound, range.length > 0, range.location + range.length <= words.length else { continue }
                for index in range.location..<(range.location + range.length) {
                    guard let character = words.substring(with: NSRange(location: index, length: 1)).first else { continue }
                    places.append((character: character, box: page.characterBounds(at: index)))
                }
            }
            let near = whole.insetBy(dx: -4, dy: -4)
            if places.allSatisfy({ $0.character.isWhitespace || near.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }) {
                let found = pieces(places, size: size)
                if complete(found) { return found }
            }
        }
        return [(text: plain, box: whole)]
    }

    /// The page as pixels, to read the colour of the words from.
    private struct Pixels {
        let bytes: [UInt8]
        let width: Int
        let height: Int
        let page: CGRect

        init?(_ page: PDFPage) {
            let box = page.bounds(for: .mediaBox)
            guard page.rotation % 360 == 0, box.width > 1, box.height > 1, box.width < 3000, box.height < 3000 else { return nil }
            let wide = Int(box.width * 2), high = Int(box.height * 2)
            guard let image = page.thumbnail(of: CGSize(width: wide, height: high), for: .mediaBox).cgImage else { return nil }
            var buffer = [UInt8](repeating: 255, count: wide * high * 4)
            let drawn: Bool = buffer.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(data: raw.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: high))
                return true
            }
            guard drawn else { return nil }
            bytes = buffer
            width = wide
            height = high
            self.page = box
        }

        /// The parts of a line that have ink, apart by at least `gap` points. Lines above and below the words do not count.
        func inkAreas(in box: CGRect, gap: CGFloat) -> [CGRect] {
            let left = max(0, Int((box.minX - page.minX) * 2)), right = min(width - 1, Int((box.maxX - page.minX) * 2))
            let inner = box.insetBy(dx: 0, dy: box.height * 0.22)
            let top = max(0, Int((page.maxY - inner.maxY) * 2)), bottom = min(height - 1, Int((page.maxY - inner.minY) * 2))
            guard left < right, top < bottom else { return [] }
            let paper = ((top + bottom) / 2 * width + max(0, left - 4)) * 4
            var areas: [CGRect] = []
            var start: Int?
            var last = 0
            func close() {
                guard let from = start else { return }
                areas.append(CGRect(x: page.minX + CGFloat(from) / 2, y: box.minY, width: CGFloat(last - from + 1) / 2, height: box.height))
            }
            for x in left...right {
                var ink = false
                for y in top...bottom {
                    let at = (y * width + x) * 4
                    let off = (0..<3).reduce(0) { $0 + abs(Int(bytes[at + $1]) - Int(bytes[paper + $1])) }
                    if off > 90 { ink = true; break }
                }
                guard ink else { continue }
                if start != nil, CGFloat(x - last) / 2 > gap {
                    close()
                    start = nil
                }
                if start == nil { start = x }
                last = x
            }
            close()
            return areas
        }

        /// The colour that differs most from the paper inside `box`, or nil when it is nearly black.
        func ink(in box: CGRect) -> String? {
            let left = max(0, Int((box.minX - page.minX) * 2)), right = min(width - 1, Int((box.maxX - page.minX) * 2))
            let top = max(0, Int((page.maxY - box.maxY) * 2)), bottom = min(height - 1, Int((page.maxY - box.minY) * 2))
            guard left < right, top < bottom else { return nil }
            func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
                let at = (y * width + x) * 4
                return (Int(bytes[at]), Int(bytes[at + 1]), Int(bytes[at + 2]))
            }
            let paper = pixel(max(0, left - 4), (top + bottom) / 2)
            var best = paper
            var most = 0
            for y in top...bottom {
                for x in left...right {
                    let p = pixel(x, y)
                    let off = abs(p.0 - paper.0) + abs(p.1 - paper.1) + abs(p.2 - paper.2)
                    if off > most { most = off; best = p }
                }
            }
            return Converters.colorCode(best.0, best.1, best.2)
        }
    }

    /// RRGGBB, or nil for black, nearly black and white, which Word shows best in its own text colour. Pure, tested.
    static func colorCode(_ red: Int, _ green: Int, _ blue: Int) -> String? {
        let low = min(red, green, blue), high = max(red, green, blue)
        if high < 90 && high - low < 40 { return nil }
        if low > 215 { return nil } // white words need the dark ground they stood on
        return String(format: "%02X%02X%02X", red, green, blue)
    }

    /// The rows of a page from top to bottom, each with its pieces from left to right.
    private static func wordRows(of page: PDFPage) -> [[WordCell]] {
        var rows: [[WordCell]] = []
        let pixels = Pixels(page)
        for selection in page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine() ?? [] {
            guard !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let box = selection.bounds(for: page)
            var reported: UIFont?
            if let rich = selection.attributedString, rich.length > 0 {
                reported = rich.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
            }
            let size = TextEditing.fontSize(reported: reported?.pointSize, lineHeight: box.height)
            let saysBold = reported.map(TextEditing.isBold) ?? false
            var row = pieces(of: selection, on: page, size: size, pixels: pixels).map { piece in
                // PDFKit often reports a stand-in font, so the width of the words decides too.
                let measured = piece.text.count >= 4 && TextEditing.isBold(TextEditing.face(fitting: piece.text, width: piece.box.width, size: size))
                return WordCell(text: piece.text, box: piece.box, size: size, bold: saysBold || measured, color: pixels?.ink(in: piece.box))
            }
            // Too few letters to measure, as "Qty" in a heading: like the rest of the row.
            let measurable = row.filter { $0.text.count >= 4 }
            if !measurable.isEmpty, measurable.allSatisfy(\.bold) {
                for index in row.indices where row[index].text.count < 4 { row[index].bold = true }
            }
            rows.append(row)
        }
        return rows
    }

    // MARK: Tables

    /// Lines that stand side by side become one row, when they are short as in a table or a letterhead.
    /// The long lines of a page in two columns stay as they are. Pure, tested.
    static func joinedRows(_ rows: [[WordCell]], pageWidth: CGFloat) -> [[WordCell]] {
        var out: [[WordCell]] = []
        for row in rows {
            guard let first = row.first else { continue }
            let short = row.allSatisfy { $0.box.width < 0.36 * pageWidth && $0.text.count <= 40 }
            let place = short ? out.lastIndex { other in
                guard let one = other.first, other.allSatisfy({ $0.box.width < 0.36 * pageWidth && $0.text.count <= 40 }) else { return false }
                let level = abs(one.box.midY - first.box.midY) < 0.35 * min(one.box.height, first.box.height)
                return level && !other.contains { cell in row.contains { $0.box.maxX + 4 > cell.box.minX && cell.box.maxX + 4 > $0.box.minX } }
            } : nil
            if let place {
                out[place] = (out[place] + row).sorted { $0.box.minX < $1.box.minX }
            } else {
                out.append(row)
            }
        }
        return out
    }

    /// Rows that belong together become tables, the rest stays lines. Pure, tested.
    static func blocks(_ rows: [[WordCell]]) -> [WordBlock] {
        var out: [WordBlock] = []
        var lastBottom: CGFloat?
        func addLine(_ row: [WordCell]) {
            guard let first = row.first else { return }
            let box = row.reduce(first.box) { $0.union($1.box) }
            let gap: Bool = lastBottom.map { $0 - box.maxY > 0.9 * box.height } ?? false
            out.append(.line(WordLine(text: row.map(\.text).joined(separator: "\t"), size: first.size,
                                      bold: row.allSatisfy(\.bold), gapBefore: gap, color: first.color)))
            lastBottom = box.minY
        }
        var index = 0
        while index < rows.count {
            var end = index
            while end < rows.count, rows[end].count > 1, !isListItem(rows[end]) {
                if end > index {
                    let above = rows[end - 1][0].box, here = rows[end][0].box
                    let gap = above.minY - here.maxY
                    if gap > 4 * max(above.height, here.height) || gap < -above.height { break }
                }
                end += 1
            }
            let block = Array(rows[index..<end])
            let cells = block.flatMap { $0 }
            let letters = cells.reduce(0) { $0 + $1.text.count }
            if block.count >= 2, letters <= 28 * cells.count {
                out.append(.table(block))
                lastBottom = block.last?.map(\.box.minY).min()
                index = end
            } else {
                for row in rows[index..<max(end, index + 1)] { addLine(row) }
                index = max(end, index + 1)
            }
        }
        return out
    }

    /// "1.   Services" or a bullet and its words: a list, not a table.
    private static func isListItem(_ row: [WordCell]) -> Bool {
        guard row.count == 2, let mark = row.first?.text, mark.count <= 4 else { return false }
        return ["\u{2022}", "-", "\u{2013}", "o", "\u{25AA}"].contains(mark) || mark.hasSuffix(".") || mark.hasSuffix(")")
    }

    /// Where the columns of a table are, from its fullest row, and which column each cell belongs to. Pure, tested.
    static func columns(of rows: [[WordCell]]) -> (spans: [ClosedRange<CGFloat>], places: [[Int]]) {
        guard let fullest = rows.max(by: { $0.count < $1.count }), !fullest.isEmpty else { return ([], []) }
        var spans = fullest.map { $0.box.minX...max($0.box.minX, $0.box.maxX) }
        var places: [[Int]] = []
        for row in rows {
            var used: [Int] = []
            for cell in row {
                func shared(_ span: ClosedRange<CGFloat>) -> CGFloat { min(span.upperBound, cell.box.maxX) - max(span.lowerBound, cell.box.minX) }
                // Most in common, or the nearest one; never left of the cell before it.
                let from = min((used.last ?? -1) + 1, spans.count - 1)
                let best = (from..<spans.count).max { shared(spans[$0]) < shared(spans[$1]) } ?? from
                used.append(best)
                let touching = spans.indices.filter { shared(spans[$0]) > 0 }
                if touching == [best] {
                    spans[best] = min(spans[best].lowerBound, cell.box.minX)...max(spans[best].upperBound, cell.box.maxX)
                }
            }
            places.append(used)
        }
        return (spans, places)
    }

    // MARK: Writing

    private static func runXML(_ text: String, size: CGFloat, bold: Bool, color: String?) -> String {
        let half = Int((size * 2).rounded())
        let words = text.components(separatedBy: "\t").map { "<w:t xml:space=\"preserve\">\(xmlEscaped($0))</w:t>" }
        return "<w:r><w:rPr>" + (bold ? "<w:b/>" : "") + (color.map { "<w:color w:val=\"\($0)\"/>" } ?? "")
            + "<w:sz w:val=\"\(half)\"/></w:rPr>" + words.joined(separator: "<w:tab/>") + "</w:r>"
    }

    static func lineXML(_ line: WordLine) -> String {
        (line.gapBefore ? "<w:p/>" : "") + "<w:p><w:pPr><w:spacing w:after=\"0\"/></w:pPr>"
            + runXML(line.text, size: line.size, bold: line.bold, color: line.color) + "</w:p>"
    }

    /// A Word table with the columns as wide as on the page. Three columns or more get thin lines. Pure, tested.
    static func tableXML(_ rows: [[WordCell]]) -> String {
        let (spans, places) = columns(of: rows)
        guard !spans.isEmpty else { return "" }
        // Twentieths of a point; the text area of the page is 9360 wide.
        var widths: [CGFloat] = []
        for index in spans.indices {
            let next = index + 1 < spans.count ? spans[index + 1].lowerBound : spans[index].upperBound + 12
            widths.append(max(24, next - spans[index].lowerBound) * 20)
        }
        let total = widths.reduce(0, +)
        if total > 9360 { widths = widths.map { $0 * 9360 / total } }
        let lined = spans.count >= 3
        var xml = "<w:p><w:pPr><w:spacing w:after=\"0\"/></w:pPr></w:p><w:tbl><w:tblPr><w:tblW w:w=\"\(Int(widths.reduce(0, +)))\" w:type=\"dxa\"/>"
        if lined {
            xml += "<w:tblBorders>" + ["top", "left", "bottom", "right", "insideH", "insideV"].map {
                "<w:\($0) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"BFBFBF\"/>"
            }.joined() + "</w:tblBorders>"
        }
        xml += "<w:tblLayout w:type=\"fixed\"/></w:tblPr><w:tblGrid>" + widths.map { "<w:gridCol w:w=\"\(Int($0))\"/>" }.joined() + "</w:tblGrid>"
        // Numbers usually line up on the right.
        let right: [Bool] = spans.indices.map { column in
            var starts: [CGFloat] = [], ends: [CGFloat] = []
            for (row, used) in Swift.zip(rows, places) {
                for (cell, place) in Swift.zip(row, used) where place == column { starts.append(cell.box.minX); ends.append(cell.box.maxX) }
            }
            guard starts.count > 1, let a = starts.min(), let b = starts.max(), let c = ends.min(), let d = ends.max() else { return false }
            return b - a > 3 && d - c < 0.3 * (b - a)
        }
        for (row, used) in Swift.zip(rows, places) {
            xml += "<w:tr>"
            for column in spans.indices {
                let cells = Swift.zip(row, used).filter { $0.1 == column }.map { $0.0 }
                xml += "<w:tc><w:tcPr><w:tcW w:w=\"\(Int(widths[column]))\" w:type=\"dxa\"/></w:tcPr><w:p><w:pPr>"
                    + (lined ? "<w:spacing w:before=\"40\" w:after=\"40\"/>" : "<w:spacing w:after=\"0\"/>")
                    + (right[column] ? "<w:jc w:val=\"right\"/>" : "") + "</w:pPr>"
                for (index, cell) in cells.enumerated() {
                    xml += runXML((index > 0 ? " " : "") + cell.text, size: cell.size, bold: cell.bold, color: cell.color)
                }
                xml += "</w:p></w:tc>"
            }
            xml += "</w:tr>"
        }
        return xml + "</w:tbl>"
    }

    /// The blocks of every page, top to bottom.
    static func wordBlocks(of doc: PDFDocument) -> [[WordBlock]] {
        (0..<doc.pageCount).compactMap { index -> [WordBlock]? in
            autoreleasepool {
                guard let page = doc.page(at: index) else { return nil }
                return blocks(joinedRows(wordRows(of: page), pageWidth: page.bounds(for: .mediaBox).width))
            }
        }
    }
}
