import SwiftUI
import UIKit

enum GridStyle {
    /// Selection and highlighted headers: blue, lighter in dark mode.
    static let accent = dynamic(light: UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1),
                                dark: UIColor(red: 0.376, green: 0.710, blue: 0.980, alpha: 1))
    static let cell = dynamic(light: .white, dark: UIColor(red: 0.063, green: 0.086, blue: 0.137, alpha: 1))
    static let header = dynamic(light: UIColor(red: 0.941, green: 0.961, blue: 1.0, alpha: 1),
                                dark: UIColor(red: 0.098, green: 0.133, blue: 0.208, alpha: 1))
    static let line = dynamic(light: UIColor(red: 0.855, green: 0.886, blue: 0.941, alpha: 1),
                              dark: UIColor(white: 1, alpha: 0.13))

    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }

    static func textAlignment(_ a: CellAlignment, value: FormulaValue) -> NSTextAlignment {
        switch a {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        case .auto:
            switch value {
            case .number: return .right
            case .bool, .error: return .center
            case .text, .empty: return .left
            }
        }
    }

    /// Readable text on top of a custom fill when the cell has no text colour of its own.
    static func contrastingText(on fill: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        fill.getRed(&r, green: &g, blue: &b, alpha: &a)
        let luminance: CGFloat = 0.299 * r + 0.587 * g + 0.114 * b
        return luminance > 0.55 ? .black : .white
    }
}

/// A fast spreadsheet grid: a UIScrollView whose single canvas view stays pinned to the visible
/// area and draws only the cells on screen, with frozen column letters and row numbers.
final class SpreadsheetGridView: UIScrollView {
    weak var model: EditorModel?
    var onTapCell: ((CellRef) -> Void)?
    var onTapColumn: ((Int) -> Void)?
    var onTapRow: ((Int) -> Void)?
    var onTapCorner: (() -> Void)?
    var onSelectRange: ((CellRange, CellRef) -> Void)?
    var onResizeColumn: ((Int, Double) -> Void)?
    var onNeedsMore: ((Bool, Bool) -> Void)?

    private let canvas = GridCanvas()
    private(set) var rowHeight: CGFloat = 30
    private(set) var headerWidth: CGFloat = 44
    private var headerHeight: CGFloat { rowHeight }
    /// Prefix sums of column widths: colOffsets[c] is the left edge of column c in the cell area.
    private var colOffsets: [CGFloat] = [0]
    private var widthOverride: (col: Int, width: CGFloat)?
    private var lastRevision = -1
    private var lastReveal = 0
    private var lastSheetID: UUID?
    private var font = UIFont.systemFont(ofSize: 15)
    private var boldFont = UIFont.boldSystemFont(ofSize: 15)
    private var headerFont = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private var colorCache: [String: UIColor] = [:]
    private let resizePan = UIPanGestureRecognizer()
    private var pendingResizeColumn: Int?
    private var resizeColumn: Int?
    private var resizeStartWidth: CGFloat = 0
    private var longPressAnchor: CellRef?
    private var extendPending = false
    private var accessibilityCache: (key: String, elements: [Any])?

    private static let paragraphs: [NSTextAlignment: NSParagraphStyle] = {
        var out: [NSTextAlignment: NSParagraphStyle] = [:]
        for a in [NSTextAlignment.left, .center, .right] {
            let p = NSMutableParagraphStyle()
            p.alignment = a
            p.lineBreakMode = .byTruncatingTail
            out[a] = p
        }
        return out
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = GridStyle.cell
        contentInsetAdjustmentBehavior = .never
        alwaysBounceVertical = true
        alwaysBounceHorizontal = true
        isDirectionalLockEnabled = true
        keyboardDismissMode = .none

        canvas.grid = self
        canvas.isUserInteractionEnabled = false
        canvas.contentMode = .redraw
        canvas.backgroundColor = GridStyle.cell
        insertSubview(canvas, at: 0)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        press.minimumPressDuration = 0.35
        addGestureRecognizer(press)
        resizePan.addTarget(self, action: #selector(handleResize(_:)))
        addGestureRecognizer(resizePan)

        isAccessibilityElement = false
        accessibilityIdentifier = "grid"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Syncing with the model

    func sync() {
        guard let model else { return }
        updateMetrics()
        if model.revision != lastRevision || model.sheet.id != lastSheetID {
            let sheetChanged = model.sheet.id != lastSheetID
            lastRevision = model.revision
            lastSheetID = model.sheet.id
            reload()
            if sheetChanged { contentOffset = .zero }
        } else {
            canvas.setNeedsDisplay()
        }
        accessibilityCache = nil
        if model.revealToken != lastReveal {
            lastReveal = model.revealToken
            reveal(model.active)
        }
    }

    private func updateMetrics() {
        let preferred = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let size = min(preferred.pointSize, 26)
        guard size != font.pointSize || colOffsets.count == 1 else { return }
        font = UIFont.systemFont(ofSize: size)
        boldFont = UIFont.boldSystemFont(ofSize: size)
        headerFont = UIFont.monospacedDigitSystemFont(ofSize: max(11, size - 3), weight: .medium)
        rowHeight = ceil(font.lineHeight + 12)
        lastRevision = -1
    }

    private func width(_ c: Int) -> CGFloat {
        if let o = widthOverride, o.col == c { return o.width }
        return CGFloat(model?.sheet.width(of: c) ?? Sheet.defaultColWidth)
    }

    private func reload() {
        guard let model else { return }
        let sheet = model.sheet
        var offsets = [CGFloat](repeating: 0, count: sheet.colCount + 1)
        for c in 0..<sheet.colCount { offsets[c + 1] = offsets[c] + width(c) }
        colOffsets = offsets
        let digits = String(repeating: "8", count: String(sheet.rowCount).count) as NSString
        headerWidth = max(40, ceil(digits.size(withAttributes: [.font: headerFont]).width) + 18)
        contentSize = CGSize(width: headerWidth + (offsets.last ?? 0),
                             height: headerHeight + CGFloat(sheet.rowCount) * rowHeight)
        extendPending = false
        setNeedsLayout()
        canvas.setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.frame = CGRect(origin: contentOffset, size: bounds.size)
        canvas.setNeedsDisplay()
        accessibilityCache = nil
        requestMoreIfNeeded()
    }

    private func requestMoreIfNeeded() {
        guard !extendPending, let model, bounds.width > 0 else { return }
        let sheet = model.sheet
        let needRows = contentOffset.y + bounds.height > contentSize.height - rowHeight * 10 && sheet.rowCount < Sheet.maxRowCount
        let needCols = contentOffset.x + bounds.width > contentSize.width - 180 && sheet.colCount < Sheet.maxColCount
        guard needRows || needCols else { return }
        extendPending = true
        DispatchQueue.main.async { [weak self] in self?.onNeedsMore?(needRows, needCols) }
    }

    /// Scrolls so the cell is fully visible below and right of the frozen headers.
    func reveal(_ ref: CellRef) {
        guard ref.col + 1 < colOffsets.count, bounds.width > 0 else { return }
        let x0 = colOffsets[ref.col], x1 = colOffsets[ref.col + 1]
        let y0 = CGFloat(ref.row) * rowHeight, y1 = y0 + rowHeight
        let visibleW = bounds.width - headerWidth, visibleH = bounds.height - headerHeight
        var o = contentOffset
        if x0 < o.x { o.x = x0 } else if x1 > o.x + visibleW { o.x = x1 - visibleW }
        if y0 < o.y { o.y = y0 } else if y1 > o.y + visibleH { o.y = y1 - visibleH }
        o.x = max(0, min(o.x, contentSize.width - bounds.width))
        o.y = max(0, min(o.y, contentSize.height - bounds.height))
        if o != contentOffset { setContentOffset(o, animated: true) }
    }

    // MARK: Hit testing

    private enum Hit {
        case cell(CellRef), column(Int), row(Int), corner, none
    }

    private func column(atCellX x: CGFloat) -> Int? {
        guard x >= 0, let total = colOffsets.last, x < total, colOffsets.count > 1 else { return nil }
        var lo = 0, hi = colOffsets.count - 2
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if colOffsets[mid] <= x { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    private func row(atCellY y: CGFloat) -> Int? {
        guard y >= 0, let model else { return nil }
        let r = Int(y / rowHeight)
        return r < model.sheet.rowCount ? r : nil
    }

    /// `p` is in the scroll view's own (content) coordinates.
    private func hit(_ p: CGPoint) -> Hit {
        let sx = p.x - contentOffset.x, sy = p.y - contentOffset.y
        let inColumnHeader = sy < headerHeight, inRowHeader = sx < headerWidth
        if inColumnHeader && inRowHeader { return .corner }
        let colIndex = column(atCellX: p.x - headerWidth)
        let rowIndex = row(atCellY: p.y - headerHeight)
        if inColumnHeader {
            guard let colIndex else { return .none }
            return .column(colIndex)
        }
        if inRowHeader {
            guard let rowIndex else { return .none }
            return .row(rowIndex)
        }
        guard let colIndex, let rowIndex else { return .none }
        return .cell(CellRef(row: rowIndex, col: colIndex))
    }

    // MARK: Gestures

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        switch hit(g.location(in: self)) {
        case .cell(let r): onTapCell?(r)
        case .column(let c): onTapColumn?(c)
        case .row(let r): onTapRow?(r)
        case .corner: onTapCorner?()
        case .none: break
        }
    }

    /// Long-press then drag to select a range.
    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            guard case .cell(let r) = hit(p) else { return }
            longPressAnchor = r
            panGestureRecognizer.isEnabled = false
            onSelectRange?(CellRange(r), r)
            Haptics.tap()
        case .changed:
            guard let a = longPressAnchor, case .cell(let r) = hit(p) else { return }
            onSelectRange?(CellRange(a, r), a)
        default:
            longPressAnchor = nil
            panGestureRecognizer.isEnabled = true
        }
    }

    private func startPoint(_ pan: UIPanGestureRecognizer) -> CGPoint {
        let p = pan.location(in: self)
        let t = pan.translation(in: self)
        return CGPoint(x: p.x - t.x, y: p.y - t.y)
    }

    /// Column whose right edge is under `p` in the column header, if any.
    private func resizeTarget(at p: CGPoint) -> Int? {
        let sx = p.x - contentOffset.x, sy = p.y - contentOffset.y
        guard sy >= 0, sy < headerHeight, sx > headerWidth else { return nil }
        let x = p.x - headerWidth
        guard let c = column(atCellX: x) else {
            if let total = colOffsets.last, abs(x - total) < 14 { return colOffsets.count - 2 }
            return nil
        }
        if abs(colOffsets[c + 1] - x) < 14 { return c }
        if c > 0, abs(colOffsets[c] - x) < 14 { return c - 1 }
        return nil
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === resizePan {
            pendingResizeColumn = resizeTarget(at: startPoint(resizePan))
            return pendingResizeColumn != nil
        }
        if g === panGestureRecognizer, resizeTarget(at: startPoint(panGestureRecognizer)) != nil {
            return false
        }
        return super.gestureRecognizerShouldBegin(g)
    }

    @objc private func handleResize(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            resizeColumn = pendingResizeColumn
            if let c = resizeColumn { resizeStartWidth = width(c) }
        case .changed:
            guard let c = resizeColumn else { return }
            let w = max(CGFloat(Sheet.minColWidth), min(600, resizeStartWidth + g.translation(in: self).x))
            widthOverride = (c, w)
            reload()
        case .ended:
            if let c = resizeColumn, let o = widthOverride {
                widthOverride = nil
                onResizeColumn?(c, Double(o.width))
            }
            resizeColumn = nil
            widthOverride = nil
            reload()
        default:
            resizeColumn = nil
            widthOverride = nil
            reload()
        }
    }

    // MARK: Drawing

    private func color(_ hex: String) -> UIColor? {
        if let c = colorCache[hex] { return c }
        let c = UIColor(hex: hex)
        colorCache[hex] = c
        return c
    }

    private struct Visible {
        let cols: [Int]
        let rows: ClosedRange<Int>?
    }

    private func visibleCells(size: CGSize) -> Visible {
        guard let model, colOffsets.count > 1 else { return Visible(cols: [], rows: nil) }
        let o = contentOffset
        var cols: [Int] = []
        var c = column(atCellX: max(0, o.x)) ?? 0
        while c < colOffsets.count - 1, colOffsets[c] < o.x + size.width - headerWidth {
            cols.append(c)
            c += 1
        }
        let first = max(0, Int(o.y / rowHeight))
        let last = min(model.sheet.rowCount - 1, Int((o.y + size.height - headerHeight) / rowHeight))
        return Visible(cols: cols, rows: first <= last ? first...last : nil)
    }

    fileprivate func drawGrid(_ ctx: CGContext, size: CGSize) {
        GridStyle.cell.setFill()
        ctx.fill(CGRect(origin: .zero, size: size))
        guard let model else { return }
        let sheet = model.sheet
        let calc = model.calc
        let o = contentOffset
        let hw = headerWidth, hh = headerHeight
        let visible = visibleCells(size: size)
        func sx(_ c: Int) -> CGFloat { hw + colOffsets[c] - o.x }
        func sy(_ r: Int) -> CGFloat { hh + CGFloat(r) * rowHeight - o.y }
        let selection = model.selection

        // Cells
        ctx.saveGState()
        ctx.clip(to: CGRect(x: hw, y: hh, width: max(0, size.width - hw), height: max(0, size.height - hh)))
        if let rows = visible.rows {
            for r in rows {
                for c in visible.cols {
                    let rect = CGRect(x: sx(c), y: sy(r), width: colOffsets[c + 1] - colOffsets[c], height: rowHeight)
                    let ref = CellRef(row: r, col: c)
                    let cell = sheet.cells[ref]
                    let style = cell?.style ?? CellStyle()
                    var fill: UIColor?
                    if let hex = style.fillColor, let f = color(hex) {
                        fill = f
                        f.setFill()
                        ctx.fill(rect)
                    }
                    if selection.contains(ref), !selection.isSingleCell {
                        GridStyle.accent.withAlphaComponent(0.14).setFill()
                        ctx.fill(rect)
                    }
                    guard cell != nil else { continue }
                    let value = calc.value(at: ref)
                    let text = CellFormatter.display(value, style: style)
                    guard !text.isEmpty else { continue }
                    var textColor = UIColor.label
                    if let hex = style.textColor, let t = color(hex) { textColor = t }
                    else if let fill { textColor = GridStyle.contrastingText(on: fill) }
                    if case .error = value { textColor = .systemRed }
                    let f = style.bold ? boldFont : font
                    let align = GridStyle.textAlignment(style.alignment, value: value)
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: f, .foregroundColor: textColor,
                        .paragraphStyle: SpreadsheetGridView.paragraphs[align] ?? NSParagraphStyle.default,
                    ]
                    let textRect = CGRect(x: rect.minX + 6, y: rect.midY - f.lineHeight / 2,
                                          width: max(0, rect.width - 12), height: f.lineHeight)
                    (text as NSString).draw(in: textRect, withAttributes: attrs)
                    if cell?.stale == true {
                        // Orange corner: a saved value that may be out of date.
                        UIColor.systemOrange.setFill()
                        ctx.move(to: CGPoint(x: rect.maxX - 9, y: rect.minY))
                        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + 9))
                        ctx.closePath()
                        ctx.fillPath()
                    }
                }
            }
        }

        // Grid lines
        ctx.setLineWidth(1 / max(1, traitCollection.displayScale))
        GridStyle.line.setStroke()
        if let rows = visible.rows {
            for r in rows.lowerBound...(rows.upperBound + 1) {
                let y = sy(r)
                ctx.move(to: CGPoint(x: hw, y: y)); ctx.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        for c in visible.cols + [(visible.cols.last ?? -1) + 1] where c < colOffsets.count {
            let x = sx(c)
            ctx.move(to: CGPoint(x: x, y: hh)); ctx.addLine(to: CGPoint(x: x, y: size.height))
        }
        ctx.strokePath()

        // Selection border and active cell
        if selection.right + 1 < colOffsets.count {
            let selRect = CGRect(x: sx(selection.left), y: sy(selection.top),
                                 width: colOffsets[selection.right + 1] - colOffsets[selection.left],
                                 height: CGFloat(selection.rowCount) * rowHeight)
            GridStyle.accent.setStroke()
            ctx.setLineWidth(2)
            ctx.stroke(selRect.insetBy(dx: 1, dy: 1))
            if !selection.isSingleCell, model.active.col + 1 < colOffsets.count {
                let a = model.active
                let activeRect = CGRect(x: sx(a.col), y: sy(a.row), width: colOffsets[a.col + 1] - colOffsets[a.col], height: rowHeight)
                ctx.setLineWidth(1)
                ctx.stroke(activeRect.insetBy(dx: 2.5, dy: 2.5))
            }
            // Round marker at the bottom-right corner.
            let corner = CGRect(x: selRect.maxX - 6, y: selRect.maxY - 6, width: 10, height: 10)
            GridStyle.cell.setFill()
            ctx.fillEllipse(in: corner)
            GridStyle.accent.setFill()
            ctx.fillEllipse(in: corner.insetBy(dx: 1.5, dy: 1.5))
        }
        ctx.restoreGState()

        // Column header
        let headerBG = GridStyle.header
        headerBG.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: hh))
        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: headerFont, .foregroundColor: UIColor.secondaryLabel,
            .paragraphStyle: SpreadsheetGridView.paragraphs[.center] ?? NSParagraphStyle.default,
        ]
        let headerSelAttrs: [NSAttributedString.Key: Any] = [
            .font: headerFont, .foregroundColor: GridStyle.accent,
            .paragraphStyle: SpreadsheetGridView.paragraphs[.center] ?? NSParagraphStyle.default,
        ]
        ctx.saveGState()
        ctx.clip(to: CGRect(x: hw, y: 0, width: max(0, size.width - hw), height: hh))
        for c in visible.cols {
            let rect = CGRect(x: sx(c), y: 0, width: colOffsets[c + 1] - colOffsets[c], height: hh)
            let selected = c >= selection.left && c <= selection.right
            if selected {
                GridStyle.accent.withAlphaComponent(0.16).setFill()
                ctx.fill(rect)
            }
            let label = CellRef.columnName(c) as NSString
            label.draw(in: CGRect(x: rect.minX, y: rect.midY - headerFont.lineHeight / 2, width: rect.width, height: headerFont.lineHeight),
                       withAttributes: selected ? headerSelAttrs : headerAttrs)
            GridStyle.line.setFill()
            ctx.fill(CGRect(x: rect.maxX - 0.5, y: 4, width: 1, height: hh - 8))
        }
        ctx.restoreGState()

        // Row header
        headerBG.setFill()
        ctx.fill(CGRect(x: 0, y: hh, width: hw, height: size.height - hh))
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: hh, width: hw, height: max(0, size.height - hh)))
        if let rows = visible.rows {
            for r in rows {
                let rect = CGRect(x: 0, y: sy(r), width: hw, height: rowHeight)
                let selected = r >= selection.top && r <= selection.bottom
                if selected {
                    GridStyle.accent.withAlphaComponent(0.16).setFill()
                    ctx.fill(rect)
                }
                (String(r + 1) as NSString).draw(
                    in: CGRect(x: 0, y: rect.midY - headerFont.lineHeight / 2, width: hw, height: headerFont.lineHeight),
                    withAttributes: selected ? headerSelAttrs : headerAttrs)
            }
        }
        ctx.restoreGState()

        // Corner and header edges
        GridStyle.header.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: hw, height: hh))
        GridStyle.line.setFill()
        ctx.fill(CGRect(x: 0, y: hh - 1, width: size.width, height: 1))
        ctx.fill(CGRect(x: hw - 1, y: 0, width: 1, height: size.height))
    }

    // MARK: Accessibility (VoiceOver and UI tests)

    override var accessibilityElements: [Any]? {
        get { buildAccessibilityElements() }
        set { }
    }

    private func buildAccessibilityElements() -> [Any] {
        guard let model else { return [] }
        let key = "\(Int(contentOffset.x)),\(Int(contentOffset.y)),\(lastRevision),\(model.selection.name),\(model.sheet.id)"
        if let cache = accessibilityCache, cache.key == key { return cache.elements }
        let visible = visibleCells(size: bounds.size)
        var out: [Any] = []
        let o = contentOffset
        for c in visible.cols {
            let e = UIAccessibilityElement(accessibilityContainer: self)
            e.accessibilityLabel = "Column \(CellRef.columnName(c))"
            e.accessibilityIdentifier = "colHeader-\(CellRef.columnName(c))"
            e.accessibilityTraits = .button
            e.accessibilityFrameInContainerSpace = CGRect(x: headerWidth + colOffsets[c], y: o.y,
                                                         width: colOffsets[c + 1] - colOffsets[c], height: headerHeight)
            out.append(e)
        }
        if let rows = visible.rows {
            for r in rows {
                let e = UIAccessibilityElement(accessibilityContainer: self)
                e.accessibilityLabel = "Row \(r + 1)"
                e.accessibilityIdentifier = "rowHeader-\(r + 1)"
                e.accessibilityTraits = .button
                e.accessibilityFrameInContainerSpace = CGRect(x: o.x, y: headerHeight + CGFloat(r) * rowHeight,
                                                             width: headerWidth, height: rowHeight)
                out.append(e)
            }
            let viewport = CGRect(x: o.x + headerWidth, y: o.y + headerHeight,
                                  width: bounds.width - headerWidth, height: bounds.height - headerHeight)
            for r in rows {
                for c in visible.cols {
                    let frame = CGRect(x: headerWidth + colOffsets[c], y: headerHeight + CGFloat(r) * rowHeight,
                                       width: colOffsets[c + 1] - colOffsets[c], height: rowHeight)
                    let shown = frame.intersection(viewport)
                    guard !shown.isNull, shown.width >= min(12, frame.width), shown.height >= min(12, frame.height) else { continue }
                    let ref = CellRef(row: r, col: c)
                    let e = UIAccessibilityElement(accessibilityContainer: self)
                    e.accessibilityLabel = ref.name
                    e.accessibilityValue = model.display(at: ref)
                    e.accessibilityIdentifier = "cell-\(ref.name)"
                    e.accessibilityTraits = model.selection.contains(ref) ? [.staticText, .selected] : .staticText
                    e.accessibilityFrameInContainerSpace = shown
                    out.append(e)
                }
            }
        }
        accessibilityCache = (key, out)
        return out
    }
}

final class GridCanvas: UIView {
    weak var grid: SpreadsheetGridView?

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        grid?.drawGrid(ctx, size: bounds.size)
    }
}

struct GridRepresentable: UIViewRepresentable {
    @ObservedObject var model: EditorModel
    let colorScheme: ColorScheme
    let dynamicTypeSize: DynamicTypeSize
    let onTapCell: (CellRef) -> Void
    let onTapColumn: (Int) -> Void
    let onTapRow: (Int) -> Void
    let onTapCorner: () -> Void
    let onSelectRange: (CellRange, CellRef) -> Void
    let onResizeColumn: (Int, Double) -> Void

    func makeUIView(context: Context) -> SpreadsheetGridView {
        let view = SpreadsheetGridView(frame: .zero)
        view.model = model
        return view
    }

    func updateUIView(_ view: SpreadsheetGridView, context: Context) {
        view.model = model
        view.onTapCell = onTapCell
        view.onTapColumn = onTapColumn
        view.onTapRow = onTapRow
        view.onTapCorner = onTapCorner
        view.onSelectRange = onSelectRange
        view.onResizeColumn = onResizeColumn
        let model = model
        view.onNeedsMore = { rows, cols in model.extend(rows: rows, cols: cols) }
        view.sync()
    }
}
