import SwiftUI

struct Swatch: Identifiable {
    let name: String
    let hex: String?
    var id: String { name }

    static let text: [Swatch] = [
        Swatch(name: "Black", hex: "000000"), Swatch(name: "Gray", hex: "6B7280"),
        Swatch(name: "Red", hex: "DC2626"), Swatch(name: "Orange", hex: "EA580C"),
        Swatch(name: "Green", hex: "16A34A"), Swatch(name: "Blue", hex: "2563EB"),
        Swatch(name: "Indigo", hex: "4338CA"), Swatch(name: "Purple", hex: "9333EA"),
    ]

    static let highlight: [Swatch] = [
        Swatch(name: "Yellow", hex: "FFFF00"), Swatch(name: "Green", hex: "00FF00"),
        Swatch(name: "Cyan", hex: "00FFFF"), Swatch(name: "Pink", hex: "FF00FF"),
        Swatch(name: "No Highlight", hex: nil),
    ]
}

/// The two-row tray pinned above the keyboard: formatting, then text colours.
struct FormatToolbar: View {
    @ObservedObject var editor: EditorController
    let isPro: Bool
    let onImage: () -> Void
    let onTable: () -> Void
    let onLocked: () -> Void

    @State private var showHighlights = false

    private let sizes: [Double] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48]

    var body: some View {
        VStack(spacing: 2) {
            formatRow
            HStack(spacing: 4) {
                colorRow
                Button { editor.dismissKeyboard() } label: {
                    ToolIcon(symbol: "keyboard.chevron.compact.down", active: false)
                }
                .accessibilityLabel("Hide keyboard")
                .padding(.trailing, 12)
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .fill(Kit.card)
                .shadow(color: .black.opacity(0.08), radius: 10, y: -2)
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }

    // MARK: Formatting row

    private var formatRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                textStyleTools
                paragraphTools
                insertTools
                moreTools
            }
            .padding(.horizontal, 12)
        }
        // Keep the row exactly one row tall: without this the scroll view stretches down under the keyboard,
        // so a swipe at its centre lands on the keyboard instead of the controls.
        .fixedSize(horizontal: false, vertical: true)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    @ViewBuilder private var textStyleTools: some View {
        toggle("bold", active: editor.bold, label: "Bold", id: "boldButton") { editor.toggleBold() }
        toggle("italic", active: editor.italic, label: "Italic", id: "italicButton") { editor.toggleItalic() }
        toggle("underline", active: editor.underline, label: "Underline", id: "underlineButton") { editor.toggleUnderline() }
        Menu {
            Button("Body Text") { editor.setHeading(0) }
            Button("Heading 1") { editor.setHeading(1) }
            Button("Heading 2") { editor.setHeading(2) }
            Button("Heading 3") { editor.setHeading(3) }
        } label: {
            ToolText(text: editor.heading == 0 ? "Body" : "H\(editor.heading)", active: editor.heading > 0)
        }
        .accessibilityLabel("Paragraph style")
        .accessibilityIdentifier("headingMenu")
    }

    @ViewBuilder private var paragraphTools: some View {
        toggle("list.bullet", active: editor.list == .bullet, label: "Bulleted list", id: "bulletButton") {
            editor.toggleList(.bullet)
        }
        toggle("list.number", active: editor.list == .numbered, label: "Numbered list", id: "numberButton") {
            editor.toggleList(.numbered)
        }
    }

    @ViewBuilder private var insertTools: some View {
        Button { if isPro { onImage() } else { onLocked() } } label: {
            ToolIcon(symbol: "photo", active: false, locked: !isPro)
        }
        .accessibilityLabel(isPro ? "Insert image" : "Insert image, Pro")
        .accessibilityIdentifier("imageButton")
        Button { if isPro { onTable() } else { onLocked() } } label: {
            ToolIcon(symbol: "tablecells", active: false, locked: !isPro)
        }
        .accessibilityLabel(isPro ? "Insert table" : "Insert table, Pro")
        .accessibilityIdentifier("tableButton")
    }

    @ViewBuilder private var moreTools: some View {
        Menu {
            ForEach(sizes, id: \.self) { size in
                Button("\(Self.format(size)) pt") { editor.setFontSize(size) }
            }
        } label: {
            ToolText(text: Self.format(editor.fontSize), active: false)
        }
        .accessibilityLabel("Font size")
        .accessibilityIdentifier("sizeMenu")

        Menu {
            Button { editor.setAlignment(.left) } label: { Label("Left", systemImage: "text.alignleft") }
            Button { editor.setAlignment(.center) } label: { Label("Center", systemImage: "text.aligncenter") }
            Button { editor.setAlignment(.right) } label: { Label("Right", systemImage: "text.alignright") }
            Button { editor.setAlignment(.justify) } label: { Label("Justify", systemImage: "text.justify") }
        } label: {
            ToolIcon(symbol: Self.alignmentSymbol(editor.alignment), active: false)
        }
        .accessibilityLabel("Alignment")
        .accessibilityIdentifier("alignMenu")

        toggle("strikethrough", active: editor.strike, label: "Strikethrough", id: "strikeButton") { editor.toggleStrikethrough() }

        Button { showHighlights = true } label: { ToolIcon(symbol: "highlighter", active: false) }
            .accessibilityLabel("Highlight")
            .accessibilityIdentifier("highlightButton")
            .popover(isPresented: $showHighlights) {
                SwatchPicker(title: "Highlight", swatches: Swatch.highlight) { hex in
                    editor.setHighlight(hex: hex)
                    showHighlights = false
                }
                .presentationCompactAdaptation(.popover)
            }
    }

    // MARK: Colour row

    private var colorRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(Swatch.text) { swatch in
                    ColorDot(swatch: swatch, selected: editor.colorHex == swatch.hex) {
                        editor.setTextColor(hex: swatch.hex ?? "000000")
                    }
                }
            }
            .padding(.leading, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func toggle(_ symbol: String, active: Bool, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { ToolIcon(symbol: symbol, active: active) }
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    static func format(_ size: Double) -> String {
        size == size.rounded() ? String(Int(size)) : String(format: "%.1f", size)
    }

    static func alignmentSymbol(_ a: DocxAlignment) -> String {
        switch a {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        case .justify: return "text.justify"
        }
    }
}

private struct ColorDot: View {
    let swatch: Swatch
    let selected: Bool
    let action: () -> Void

    private var fill: Color {
        Color(uiColor: swatch.hex.flatMap { DocxStyle.color(hex: $0) } ?? .black)
    }

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(fill)
                .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 1))
                .frame(width: 27, height: 27)
                .padding(4)
                .overlay(Circle().stroke(selected ? Kit.blue : Color.clear, lineWidth: 2.5))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(swatch.name) text")
        .accessibilityIdentifier("color-\(swatch.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ToolIcon: View {
    let symbol: String
    let active: Bool
    var locked = false
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(active ? Color.white : Color.primary)
            .frame(width: 44, height: 44)
            .background(active ? Kit.blue : Kit.page, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Kit.blue, in: Circle())
                }
            }
            .contentShape(Rectangle())
    }
}

private struct ToolText: View {
    let text: String
    let active: Bool
    var body: some View {
        HStack(spacing: 2) {
            Text(text).font(.subheadline.weight(.bold)).monospacedDigit()
            Image(systemName: "chevron.down").font(.caption2.weight(.bold))
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 44, minHeight: 44)
        .foregroundStyle(active ? Color.white : Color.primary)
        .background(active ? Kit.blue : Kit.page, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct SwatchPicker: View {
    let title: String
    let swatches: [Swatch]
    let onPick: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 12), count: 4), spacing: 12) {
                ForEach(swatches) { swatch in
                    Button { onPick(swatch.hex) } label: {
                        ZStack {
                            if let hex = swatch.hex, let color = DocxStyle.color(hex: hex) {
                                Circle().fill(Color(uiColor: color))
                            } else {
                                Circle().fill(Color(.systemBackground))
                                Image(systemName: "slash.circle").font(.title2).foregroundStyle(.secondary)
                            }
                            Circle().stroke(Color.secondary.opacity(0.4), lineWidth: 1)
                        }
                        .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.name)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 220)
    }
}
