import SwiftUI

/// Drawing of the top-left corner of a real sheet: column letters, row numbers, the cells' own
/// text, colours and alignment. Decorative; the card around it carries the VoiceOver label.
@MainActor
struct MiniGrid: View {
    let grid: GridPreview
    var rows = 5
    var columns = 3
    var rowHeight: CGFloat = 18
    var fontSize: CGFloat = 9

    private var rowCount: Int { min(rows, grid.rows.count) }
    private var columnCount: Int { min(columns, grid.widths.count) }
    private var gutter: CGFloat { rowHeight * 1.05 }

    var body: some View {
        GeometryReader { geo in
            content(columnWidths(total: geo.size.width - gutter))
        }
        .frame(height: rowHeight * CGFloat(rowCount + 1))
        .background(Color(uiColor: GridStyle.cell))
        .clipped()
        .accessibilityHidden(true)
    }

    private func content(_ widths: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                heading("", width: gutter)
                ForEach(0..<widths.count, id: \.self) { c in
                    heading(CellRef.columnName(c), width: widths[c])
                }
            }
            ForEach(0..<rowCount, id: \.self) { r in
                HStack(spacing: 0) {
                    heading("\(r + 1)", width: gutter)
                    ForEach(0..<widths.count, id: \.self) { c in
                        cellView(cell(r, c), width: widths[c])
                    }
                }
            }
        }
    }

    private func columnWidths(total: CGFloat) -> [CGFloat] {
        let shares = grid.widths.prefix(columnCount).map { CGFloat($0) }
        let sum = shares.reduce(0, +)
        guard sum > 0, total > 0 else { return [] }
        return shares.map { $0 / sum * total }
    }

    private func cell(_ r: Int, _ c: Int) -> PreviewCell {
        guard r < grid.rows.count, c < grid.rows[r].count else { return PreviewCell() }
        return grid.rows[r][c]
    }

    private func heading(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: fontSize - 1, weight: .semibold))
            .foregroundStyle(Color(uiColor: GridStyle.accent))
            .frame(width: width, height: rowHeight)
            .background(Color(uiColor: GridStyle.header))
            .overlay { edges }
    }

    private func cellView(_ cell: PreviewCell, width: CGFloat) -> some View {
        Text(cell.text)
            .font(.system(size: fontSize, weight: cell.bold ? .bold : .regular))
            .foregroundStyle(textColor(cell))
            .lineLimit(1)
            .padding(.horizontal, 4)
            .frame(width: width, height: rowHeight, alignment: alignment(cell.side))
            .background(fill(cell))
            .overlay { edges }
    }

    /// Right and bottom grid lines.
    private var edges: some View {
        ZStack {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle().fill(Color(uiColor: GridStyle.line)).frame(width: 0.5)
            }
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle().fill(Color(uiColor: GridStyle.line)).frame(height: 0.5)
            }
        }
    }

    private func alignment(_ side: PreviewCell.Side) -> Alignment {
        switch side {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    private func fill(_ cell: PreviewCell) -> Color {
        guard let hex = cell.fillColor, let color = Color(hex: hex) else { return Color.clear }
        return color
    }

    /// Same rules as the big grid.
    private func textColor(_ cell: PreviewCell) -> Color {
        if cell.isError { return Color.red }
        if let hex = cell.textColor, let color = Color(hex: hex) { return color }
        if let hex = cell.fillColor, let ui = UIColor(hex: hex) { return Color(uiColor: GridStyle.contrastingText(on: ui)) }
        return Color.primary
    }
}

/// Bars drawn from a sheet's own numbers.
@MainActor
struct MiniBars: View {
    let values: [Double]
    var spacing: CGFloat = 4

    var body: some View {
        let top = max(values.max() ?? 1, 0.000001)
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(0..<values.count, id: \.self) { i in
                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                        .fill(Kit.gradient)
                        .frame(height: max(2, geo.size.height * CGFloat(max(values[i], 0) / top)))
                        .frame(maxWidth: 36)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}
