import SwiftUI
import PDFKit

/// Body of a tool sheet: scrolling content with its main button pinned at the bottom (above the keyboard).
struct ToolPage<Content: View, Bar: View>: View {
    let content: Content
    let bar: Bar

    init(@ViewBuilder content: () -> Content, @ViewBuilder bar: () -> Bar) {
        self.content = content()
        self.bar = bar()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Kit.page.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bar
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Kit.page)
        }
    }
}

/// Small grey explanation under a control.
struct ToolNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

extension View {
    /// White rounded box around a text field.
    func fieldBox() -> some View {
        self.padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Kit.line))
    }
}

/// One page rendered as a white sheet of paper.
struct PageThumb: View {
    let page: PDFPage?
    var height: CGFloat = 136

    var body: some View {
        Group {
            if let page {
                Image(uiImage: page.thumbnail(of: CGSize(width: 220, height: 290), for: .cropBox))
                    .resizable()
                    .scaledToFit()
            } else {
                Color.secondary.opacity(0.1)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
    }
}

extension PDFDocument {
    /// The page, or nil when there is none at that place.
    func pageIfPresent(_ i: Int) -> PDFPage? { i >= 0 && i < pageCount ? page(at: i) : nil }
}

/// Sideways strip of pages to tap. Chosen pages get a blue frame and number.
struct PageStrip: View {
    let doc: PDFDocument
    var password: String?
    let chosen: Set<Int>
    let tap: (Int) -> Void
    /// The pictures are made from a copy: the editor behind this sheet draws the document itself at the same time.
    @State private var pictures: PDFDocument?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(0..<doc.pageCount, id: \.self) { i in
                    Button { tap(i) } label: { cell(i, on: chosen.contains(i)) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Page \(i + 1)")
                        .accessibilityAddTraits(chosen.contains(i) ? .isSelected : [])
                        .accessibilityIdentifier("stripPage-\(i)")
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 162)
        .padding(.horizontal, -16)
        .onAppear { if pictures == nil { pictures = PDFOps.detached(doc, password: password) } }
    }

    private func cell(_ i: Int, on: Bool) -> some View {
        VStack(spacing: 6) {
            PageThumb(page: pictures?.pageIfPresent(i), height: 112)
                .frame(width: 86)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(on ? Kit.blue : Kit.line, lineWidth: on ? 3 : 1))
            PageNumber(number: i + 1, on: on)
        }
        .padding(4)
        .contentShape(Rectangle())
    }
}

struct PageNumber: View {
    let number: Int
    var on = false

    var body: some View {
        Text("\(number)")
            .font(.caption.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(on ? Color.white : Kit.blue)
            .padding(.horizontal, 9)
            .frame(minWidth: 26, minHeight: 22)
            .background(on ? Kit.blue : Kit.tint, in: Capsule())
    }
}

/// File size as a bar, compared with the original.
struct SizeBar: View {
    let title: String
    let bytes: Int64
    let original: Int64
    var strong = false

    private var fraction: Double {
        guard original > 0 else { return 1 }
        return min(max(Double(bytes) / Double(original), 0.02), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(Bytes.string(bytes)).font(.headline).monospacedDigit()
            }
            ProgressView(value: fraction)
                .tint(strong ? Kit.blue : Color.secondary)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}
