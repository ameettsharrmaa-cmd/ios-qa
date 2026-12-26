import SwiftUI

/// `DocxViewer.kt`: paragraphs with their formatting, then the tables.
struct DocxViewerView: View {
    let content: DocxContent

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(content.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    DocxParagraphRow(paragraph: paragraph)
                }
                if !content.tables.isEmpty {
                    Text("Tables")
                        .font(Typo.font(16, .bold))
                        .foregroundStyle(Palette.ink)
                        .padding(.top, 16)
                        .padding(.bottom, 8)
                    ForEach(Array(content.tables.enumerated()), id: \.offset) { _, table in
                        DocxTableView(table: table)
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

    private var size: CGFloat {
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
    private let border = Color(hex: 0xC3C7CF)
    private let headerBackground = Color(hex: 0xF0F0F0)

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        Text(cell)
                            .font(Typo.font(12, rowIndex == 0 ? .bold : .regular))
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

/// `XlsxViewer.kt`: sheet tabs and a grid with a header row and row numbers.
struct XlsxViewerView: View {
    let content: XlsxContent
    @State private var selectedSheet = 0

    var body: some View {
        if content.sheets.isEmpty {
            Text("No sheets found")
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurfaceVariant)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white)
        } else {
            VStack(spacing: 0) {
                if content.sheets.count > 1 { tabs }
                SheetGridView(sheet: content.sheets[min(max(selectedSheet, 0), content.sheets.count - 1)])
            }
            .background(Color.white)
        }
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(Array(content.sheets.enumerated()), id: \.offset) { index, sheet in
                    Button {
                        selectedSheet = index
                    } label: {
                        VStack(spacing: 0) {
                            Text(sheet.name)
                                .font(Typo.font(12, .medium))
                                .foregroundStyle(selectedSheet == index ? Palette.primary : Palette.onSurfaceVariant)
                                .padding(.horizontal, 16)
                                .frame(height: 46)
                            Rectangle()
                                .fill(selectedSheet == index ? Palette.primary : Color.clear)
                                .frame(height: 2)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sheetTab-\(sheet.name)")
                }
            }
            .padding(.horizontal, 8)
        }
        .background(Palette.formatBar)
    }
}

struct SheetGridView: View {
    let sheet: XlsxSheet
    private let columnWidth: CGFloat = 140
    private let numberWidth: CGFloat = 48
    private let border = Color(hex: 0xE0E0E0)
    private let headerBackground = Color(hex: 0xF5F5F5)

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    cell("", width: numberWidth, bold: true, background: headerBackground)
                    ForEach(Array(sheet.headers.enumerated()), id: \.offset) { _, header in
                        cell(header, width: columnWidth, bold: true, background: headerBackground)
                    }
                }
                ForEach(Array(sheet.rows.enumerated()), id: \.offset) { rowIndex, row in
                    HStack(spacing: 0) {
                        cell(String(rowIndex + 1), width: numberWidth, bold: true, background: headerBackground)
                        ForEach(Array(row.enumerated()), id: \.offset) { _, value in
                            cell(value, width: columnWidth, bold: false,
                                 background: rowIndex % 2 == 0 ? Color.white : Color(hex: 0xFAFAFA))
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    private func cell(_ text: String, width: CGFloat, bold: Bool, background: Color) -> some View {
        Text(text)
            .font(.system(size: 12, weight: bold ? .bold : .regular))
            .foregroundStyle(Palette.ink)
            .lineLimit(2)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(width: width, alignment: .leading)
            .frame(minHeight: 28)
            .background(background)
            .border(border, width: 0.5)
    }
}

/// `PptxViewer.kt`: one slide on a white card, with previous / next below.
struct PptxViewerView: View {
    let content: PptxContent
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
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .padding(.bottom, 8)
                        .accessibilityIdentifier("slideTitle")
                }
                ForEach(Array(slide.content.enumerated()), id: \.offset) { _, line in
                    Text("• \(line)")
                        .font(.system(size: 14))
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
