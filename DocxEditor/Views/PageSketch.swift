import SwiftUI

/// One drawn row of a page thumbnail.
struct SketchRow: Equatable {
    enum Kind: Equatable {
        case heading(Int), line, strong, bullet, number, gap, picture
        case tableRow(columns: Int, header: Bool)
    }
    var kind: Kind
    /// Share of the text width, 0...1.
    var width: Double = 1
    var alignment: DocxAlignment = .left

    static let charactersPerLine = 46

    /// Turns the start of a document into rows: real headings, line counts, lists and tables.
    static func rows(for blocks: [DocxBlock], limit: Int = 26) -> [SketchRow] {
        var rows: [SketchRow] = []
        for block in blocks {
            if rows.count >= limit { break }
            switch block {
            case .table(let table):
                let columns = max(table.rows.map(\.count).max() ?? 1, 1)
                for index in table.rows.indices.prefix(limit) {
                    rows.append(SketchRow(kind: .tableRow(columns: min(columns, 8), header: index == 0)))
                }
                rows.append(SketchRow(kind: .gap))
            case .paragraph(let p):
                rows.append(contentsOf: paragraph(p, limit: limit))
            }
        }
        return Array(rows.prefix(limit))
    }

    private static func paragraph(_ p: DocxParagraph, limit: Int) -> [SketchRow] {
        let hasImage = p.inlines.contains { if case .image = $0 { return true } else { return false } }
        let text = p.text
        if text.isEmpty { return [SketchRow(kind: hasImage ? .picture : .gap)] }
        if p.heading > 0 {
            let width = min(1, Double(text.count) / (p.heading == 1 ? 32 : 40))
            return [SketchRow(kind: .heading(p.heading), width: max(width, 0.15), alignment: p.alignment)]
        }
        let allBold = p.runs.allSatisfy { $0.bold }
        let count = (text.count + charactersPerLine - 1) / charactersPerLine
        var rows: [SketchRow] = []
        for i in 0..<min(count, limit) {
            let left = text.count - i * charactersPerLine
            let width = max(min(1, Double(left) / Double(charactersPerLine)), 0.12)
            var kind: Kind = allBold ? .strong : .line
            if i == 0 && p.list == .bullet { kind = .bullet }
            if i == 0 && p.list == .numbered { kind = .number }
            rows.append(SketchRow(kind: kind, width: width, alignment: p.alignment))
        }
        if hasImage { rows.append(SketchRow(kind: .picture)) }
        return rows
    }
}

/// A miniature white page that shows the layout of a document. Purely decorative.
struct PageSketch: View {
    let rows: [SketchRow]

    private static let grey = Color(red: 0.86, green: 0.88, blue: 0.92)
    private static let dark = Color(red: 0.55, green: 0.60, blue: 0.68)
    private static let pale = Color(red: 0.90, green: 0.94, blue: 1.0)

    var body: some View {
        Canvas { context, size in
            Self.draw(rows, in: context, size: size)
        }
        .background(Color.white)
        .accessibilityHidden(true)
    }

    private static func draw(_ rows: [SketchRow], in context: GraphicsContext, size: CGSize) {
        let margin = size.width * 0.12
        let full = size.width - 2 * margin
        let pitch = size.width * 0.052
        var y = margin
        for row in rows {
            if y > size.height - margin * 0.7 { break }
            y += draw(row, in: context, x: margin, y: y, full: full, pitch: pitch)
        }
    }

    /// Draws one row and returns the height it took.
    private static func draw(_ row: SketchRow, in context: GraphicsContext, x: CGFloat, y: CGFloat,
                             full: CGFloat, pitch: CGFloat) -> CGFloat {
        let bar = pitch * 0.5
        let width = full * CGFloat(row.width)
        switch row.kind {
        case .gap:
            return pitch * 0.8
        case .line:
            capsule(context, x: left(row, x, full, width), y: y, width: width, height: bar, color: grey)
            return pitch
        case .strong:
            capsule(context, x: left(row, x, full, width), y: y, width: width, height: bar, color: dark)
            return pitch
        case .heading(let level):
            let height = level == 1 ? pitch * 1.05 : pitch * 0.7
            let top = level == 1 ? 0 : pitch * 0.5
            capsule(context, x: left(row, x, full, width), y: y + top, width: width, height: height, color: Kit.blue)
            return top + height + pitch * 0.6
        case .bullet, .number:
            let indent = pitch * 1.3
            let dot = CGRect(x: x + pitch * 0.2, y: y - bar * 0.1, width: bar * 1.2, height: bar * 1.2)
            let shape = row.kind == .bullet ? Path(ellipseIn: dot) : Path(roundedRect: dot, cornerRadius: 1)
            context.fill(shape, with: .color(Kit.sky))
            capsule(context, x: x + indent, y: y, width: min(width, full - indent), height: bar, color: grey)
            return pitch
        case .picture:
            let rect = CGRect(x: x, y: y, width: full * 0.6, height: pitch * 4)
            context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(pale))
            return pitch * 4.6
        case .tableRow(let columns, let header):
            let height = pitch * 1.15
            let cell = full / CGFloat(max(columns, 1))
            for column in 0..<max(columns, 1) {
                let rect = CGRect(x: x + CGFloat(column) * cell, y: y, width: cell, height: height)
                if header { context.fill(Path(rect), with: .color(pale)) }
                context.stroke(Path(rect), with: .color(grey), lineWidth: 0.8)
                capsule(context, x: rect.minX + cell * 0.14, y: y + height * 0.34, width: cell * 0.55,
                        height: height * 0.32, color: header ? Kit.blue : grey)
            }
            return height
        }
    }

    private static func left(_ row: SketchRow, _ x: CGFloat, _ full: CGFloat, _ width: CGFloat) -> CGFloat {
        switch row.alignment {
        case .left, .justify: return x
        case .center: return x + (full - width) / 2
        case .right: return x + full - width
        }
    }

    private static func capsule(_ context: GraphicsContext, x: CGFloat, y: CGFloat, width: CGFloat,
                                height: CGFloat, color: Color) {
        let rect = CGRect(x: x, y: y, width: max(width, 1), height: height)
        context.fill(Path(roundedRect: rect, cornerRadius: height / 2), with: .color(color))
    }
}
