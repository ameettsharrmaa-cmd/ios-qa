import SwiftUI

/// `DocxViewer.kt`: paragraphs with their formatting, then the tables. Stands in when iOS cannot draw the file.
struct DocxViewerView: View {
    let content: DocxContent
    var scale: CGFloat = 1

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(content.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    DocxParagraphRow(paragraph: paragraph, scale: scale)
                }
                if !content.tables.isEmpty {
                    Text("Tables")
                        .font(Typo.font(16, .bold))
                        .foregroundStyle(Palette.ink)
                        .padding(.top, 16)
                        .padding(.bottom, 8)
                    ForEach(Array(content.tables.enumerated()), id: \.offset) { _, table in
                        DocxTableView(table: table, scale: scale)
                    }
                }
            }
            .padding(16)
        }
        .background(Color.white)
    }
}

struct DocxParagraphRow: View {
    let paragraph: DocxParagraph
    var scale: CGFloat = 1

    private var size: CGFloat { baseSize * scale }

    private var baseSize: CGFloat {
        if paragraph.isHeading && paragraph.headingLevel <= 1 { return 22 }
        if paragraph.isHeading && paragraph.headingLevel == 2 { return 18 }
        if paragraph.isHeading { return 16 }
        if paragraph.fontSize > 0 { return CGFloat(min(max(paragraph.fontSize, 8), 64)) }
        return 14
    }

    private var alignment: TextAlignment {
        switch paragraph.alignment.uppercased() {
        case "CENTER": return .center
        case "RIGHT": return .trailing
        default: return .leading
        }
    }

    private var frameAlignment: Alignment {
        switch paragraph.alignment.uppercased() {
        case "CENTER": return .center
        case "RIGHT": return .trailing
        default: return .leading
        }
    }

    var body: some View {
        if paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Color.clear.frame(height: 8)
        } else {
            Text(paragraph.text)
                .font(.system(size: size, weight: paragraph.isBold || paragraph.isHeading ? .bold : .regular))
                .italic(paragraph.isItalic)
                .underline(paragraph.isUnderline)
                .lineSpacing(size * 0.3)
                .multilineTextAlignment(alignment)
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, alignment: frameAlignment)
        }
    }
}

struct DocxTableView: View {
    let table: DocxTable
    var scale: CGFloat = 1
    private let border = Color(hex: 0xC3C7CF)
    private let headerBackground = Color(hex: 0xF0F0F0)

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        Text(cell)
                            .font(Typo.font(12 * scale, rowIndex == 0 ? .bold : .regular))
                            .foregroundStyle(Palette.ink)
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background(rowIndex == 0 ? headerBackground : Color.white)
                            .border(border, width: 0.5)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .border(border, width: 1)
    }
}

/// An Excel file: sheet tabs and a grid with column letters and row numbers. The arrows of the bottom bar go through
/// the sheets too (`sheet` counts from 1).
struct XlsxViewerView: View {
    let sheets: [SheetGrid]
    @Binding var sheet: Int
    @Binding var zoom: Int

    @State private var zoomAtStart: Int?

    private var index: Int { min(max(sheet - 1, 0), sheets.count - 1) }

    var body: some View {
        VStack(spacing: 0) {
            if sheets.count > 1 { tabs }
            SheetGridView(sheet: sheets[index], scale: CGFloat(zoom) / 100)
                .id(index)
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            let start: Int = zoomAtStart ?? zoom
                            zoomAtStart = start
                            zoom = min(max(Int(CGFloat(start) * value.magnification), 50), 300)
                        }
                        .onEnded { _ in zoomAtStart = nil }
                )
        }
        .background(Color.white)
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(Array(sheets.enumerated()), id: \.offset) { position, item in
                    Button {
                        sheet = position + 1
                    } label: {
                        VStack(spacing: 0) {
                            Text(item.name)
                                .font(Typo.font(12, .medium))
                                .foregroundStyle(index == position ? Palette.primary : Palette.onSurfaceVariant)
                                .padding(.horizontal, 16)
                                .frame(height: 46)
                            Rectangle()
                                .fill(index == position ? Palette.primary : Color.clear)
                                .frame(height: 2)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sheetTab-\(item.name)")
                }
            }
            .padding(.horizontal, 8)
        }
        .background(Palette.formatBar)
    }
}

/// The column letters stay at the top while the rows scroll; both move sideways together.
struct SheetGridView: View {
    let sheet: SheetGrid
    let scale: CGFloat
    private let numberWidth: CGFloat = 44
    private let border = Color(hex: 0xE0E0E0)
    private let headerBackground = Color(hex: 0xF5F5F5)

    private var fullWidth: CGFloat { (numberWidth + sheet.widths.reduce(0, +)) * scale }

    var body: some View {
        if sheet.rows.isEmpty {
            Text("This sheet is empty")
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.mutedText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("sheetEmpty")
        } else {
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    letters
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(sheet.rows, id: \.number) { row in line(row) }
                            if sheet.isCut {
                                Text("This sheet is larger. Only its first part is shown.")
                                    .font(Typo.font(12, .medium))
                                    .foregroundStyle(Palette.mutedText)
                                    .padding(12)
                                    .accessibilityIdentifier("sheetCut")
                            }
                        }
                    }
                    .frame(width: fullWidth)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var letters: some View {
        HStack(spacing: 0) {
            header("", width: numberWidth)
            ForEach(0..<sheet.columns, id: \.self) { column in
                header(SheetGridReader.columnName(column), width: sheet.widths[column])
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func line(_ row: SheetGrid.Row) -> some View {
        HStack(spacing: 0) {
            header(String(row.number), width: numberWidth)
            ForEach(0..<sheet.columns, id: \.self) { column in
                cell(row.cells[column], width: sheet.widths[column])
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func header(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 11 * scale, weight: .medium))
            .foregroundStyle(Palette.onSurfaceVariant)
            .lineLimit(1)
            .padding(.vertical, 6 * scale)
            .frame(width: width * scale)
            .frame(minHeight: 30 * scale, maxHeight: .infinity)
            .background(headerBackground)
            .border(border, width: 0.5)
    }

    private func cell(_ cell: GridCell?, width: CGFloat) -> some View {
        Text(cell?.text ?? "")
            .font(.system(size: 13 * scale))
            .foregroundStyle(Palette.ink)
            .lineLimit(6)
            .multilineTextAlignment(cell?.isNumber == true ? .trailing : .leading)
            .padding(.horizontal, 6 * scale)
            .padding(.vertical, 6 * scale)
            .frame(width: width * scale, alignment: cell?.isNumber == true ? .trailing : .leading)
            .frame(minHeight: 30 * scale, maxHeight: .infinity)
            .background(Color.white)
            .border(border, width: 0.5)
            .accessibilityHidden(cell == nil)
    }
}

/// `PptxViewer.kt`: one slide on a white card, with previous / next below. Stands in when iOS cannot draw
/// the file.
struct PptxViewerView: View {
    let content: PptxContent
    var scale: CGFloat = 1
    @State private var currentSlide = 0

    var body: some View {
        if content.slides.isEmpty {
            Text("No slides found")
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurfaceVariant)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white)
        } else {
            VStack(spacing: 0) {
                slideCard(content.slides[min(max(currentSlide, 0), content.slides.count - 1)])
                controls
            }
            .background(Palette.formatBar)
        }
    }

    private func slideCard(_ slide: PptxSlide) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !slide.title.isEmpty {
                    Text(slide.title)
                        .font(.system(size: 22 * scale, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .padding(.bottom, 8)
                        .accessibilityIdentifier("slideTitle")
                }
                ForEach(Array(slide.content.enumerated()), id: \.offset) { _, line in
                    Text("• \(line)")
                        .font(.system(size: 14 * scale))
                        .lineSpacing(4)
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .padding(.bottom, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
        .padding(16)
    }

    private var controls: some View {
        HStack {
            BarIconButton(symbol: "chevron.left", label: "Previous slide", id: "prevSlide") {
                if currentSlide > 0 { currentSlide -= 1 }
            }
            .disabled(currentSlide <= 0)
            Spacer()
            Text("Slide \(currentSlide + 1) of \(content.slides.count)")
                .font(.system(size: 13))
                .foregroundStyle(Palette.onSurfaceVariant)
                .accessibilityIdentifier("slideLabel")
            Spacer()
            BarIconButton(symbol: "chevron.right", label: "Next slide", id: "nextSlide") {
                if currentSlide < content.slides.count - 1 { currentSlide += 1 }
            }
            .disabled(currentSlide >= content.slides.count - 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
