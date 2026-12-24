import UIKit

/// Prints a sheet's used range to US Letter pages with gridlines, cell formatting and page numbers.
/// Wide sheets are scaled down (to 60%) and then split across pages, down then across.
enum PDFExporter {
    static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    static let margin: CGFloat = 36
    static let rowHeight: CGFloat = 20

    static func render(sheet: Sheet, calc: Calculator, title: String) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let used = sheet.usedRange ?? CellRange(CellRef(row: 0, col: 0))
        let cols = Array(0...used.right)
        let rows = Array(0...used.bottom)

        let printable = CGSize(width: page.width - margin * 2, height: page.height - margin * 2 - 40)
        let total = cols.reduce(CGFloat(0)) { $0 + CGFloat(sheet.width(of: $1)) }
        let scale = max(0.6, min(1, printable.width / max(total, 1)))

        // Split columns into chunks that fit the page width.
        var chunks: [[Int]] = []
        var current: [Int] = []
        var width: CGFloat = 0
        for c in cols {
            let w = CGFloat(sheet.width(of: c)) * scale
            if !current.isEmpty && width + w > printable.width {
                chunks.append(current); current = []; width = 0
            }
            current.append(c); width += w
        }
        if !current.isEmpty { chunks.append(current) }

        let rowsPerPage = max(1, Int(printable.height / (rowHeight * scale)))
        let rowPages = stride(from: 0, to: rows.count, by: rowsPerPage).map { Array(rows[$0..<min($0 + rowsPerPage, rows.count)]) }
        let pageCount = chunks.count * rowPages.count

        return renderer.pdfData { ctx in
            var pageNumber = 0
            for chunk in chunks {
                for rowPage in rowPages {
                    // Text drawing autoreleases objects; drain them per page so a 700-page export doesn't pile them up.
                    autoreleasepool {
                        pageNumber += 1
                        ctx.beginPage()
                        drawHeader(title: title, sheet: sheet.name, page: pageNumber, of: pageCount)
                        drawCells(sheet: sheet, calc: calc, cols: chunk, rows: rowPage, scale: scale, cg: ctx.cgContext)
                    }
                }
            }
        }
    }

    private static func drawHeader(title: String, sheet: String, page number: Int, of count: Int) {
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 12), .foregroundColor: UIColor.black]
        let small: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray]
        ("\(title) - \(sheet)" as NSString).draw(at: CGPoint(x: margin, y: margin - 18), withAttributes: titleAttrs)
        let footer = "Page \(number) of \(count)" as NSString
        let size = footer.size(withAttributes: small)
        footer.draw(at: CGPoint(x: page.width - margin - size.width, y: page.height - margin + 8), withAttributes: small)
    }

    private static func drawCells(sheet: Sheet, calc: Calculator, cols: [Int], rows: [Int], scale: CGFloat, cg: CGContext) {
        let h = rowHeight * scale
        let top = margin + 4
        var x = margin
        var xs: [Int: (CGFloat, CGFloat)] = [:]
        for c in cols {
            let w = CGFloat(sheet.width(of: c)) * scale
            xs[c] = (x, w)
            x += w
        }
        let fontSize = 10 * scale
        let formats = LocaleFormats.current
        for (i, r) in rows.enumerated() {
            let y = top + CGFloat(i) * h
            for c in cols {
                guard let column = xs[c] else { continue }
                let rect = CGRect(x: column.0, y: y, width: column.1, height: h)
                let ref = CellRef(row: r, col: c)
                let style = sheet.style(ref)
                if let fill = style.fillColor.flatMap(UIColor.init(hex:)) {
                    fill.setFill()
                    cg.fill(rect)
                }
                UIColor(white: 0.82, alpha: 1).setStroke()
                cg.setLineWidth(0.5)
                cg.stroke(rect)

                let value = calc.value(at: ref)
                let text = CellFormatter.display(value, style: style, formats: formats)
                guard !text.isEmpty else { continue }
                let font = style.bold ? UIFont.boldSystemFont(ofSize: fontSize) : UIFont.systemFont(ofSize: fontSize)
                let para = NSMutableParagraphStyle()
                para.alignment = GridStyle.textAlignment(style.alignment, value: value)
                para.lineBreakMode = .byTruncatingTail
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: style.textColor.flatMap(UIColor.init(hex:)) ?? UIColor.black,
                    .paragraphStyle: para,
                ]
                let inset = rect.insetBy(dx: 3 * scale, dy: 0)
                let textRect = CGRect(x: inset.minX, y: rect.midY - font.lineHeight / 2, width: inset.width, height: font.lineHeight)
                (text as NSString).draw(in: textRect, withAttributes: attrs)
            }
        }
    }
}
