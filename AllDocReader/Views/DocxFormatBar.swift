import SwiftUI

/// The pinned bottom toolbar of the Word editor: two formatting rows, font and size, heading buttons.
@MainActor
struct DocxFormatBar: View {
    let paragraph: DocxEditor.EditableParagraph?
    var defaultSize = 12
    let onChange: (DocxEditor.EditableParagraph) -> Void

    static let highlights: [String] = ["none", "yellow", "green", "cyan", "magenta", "lightGray"]
    /// Fonts both Word and the iPhone know, and Calibri, which most Word files use. "" is the document's own font.
    static let fonts: [String] = ["", "Calibri", "Arial", "Times New Roman", "Georgia", "Verdana", "Trebuchet MS", "Courier New"]
    static let sizes: [Int] = [8, 10, 11, 12, 14, 16, 18, 24, 36, 48, 72]
    static let colors: [String] = ["000000", "1A56DB", "D83933", "1D9E75", "D85A30", "8E44AD"]

    static func highlightColor(_ name: String) -> Color? {
        switch name.lowercased() {
        case "yellow": return Color(hex: 0xFFF176)
        case "green": return Color(hex: 0xAED581)
        case "cyan": return Color(hex: 0x80DEEA)
        case "magenta": return Color(hex: 0xF48FB1)
        case "lightgray": return Color(hex: 0xE0E0E0)
        default: return nil
        }
    }

    /// "none" -> "No highlight", "lightGray" -> "LightGray".
    static func highlightTitle(_ name: String) -> String {
        if name == "none" { return "No highlight" }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// Applies a change to the active paragraph, if there is one.
    private func change(_ edit: (inout DocxEditor.EditableParagraph) -> Void) {
        guard var p = paragraph else { return }
        edit(&p)
        onChange(p)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            rowOne
            rowTwo
            Rectangle().fill(Pal.borderGray).frame(height: 1)
            HStack(spacing: 8) {
                fontMenu
                stepper
            }
            rowThree
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Pal.surfaceWhite.shadow(color: Color.black.opacity(0.15), radius: 5, x: 0, y: -2).ignoresSafeArea(edges: .bottom))
    }

    // Row 1: B I U S, highlight, bullet list, numbered list
    private var rowOne: some View {
        HStack(spacing: 8) {
            letterToggle("B", on: paragraph?.bold == true, id: "fmt-bold", weight: .bold) { change { $0.bold.toggle() } }
            letterToggle("I", on: paragraph?.italic == true, id: "fmt-italic", italic: true) { change { $0.italic.toggle() } }
            letterToggle("U", on: paragraph?.underline == true, id: "fmt-underline", underline: true) { change { $0.underline.toggle() } }
            letterToggle("S", on: paragraph?.strikethrough == true, id: "fmt-strike", strike: true) {
                change { $0.strikethrough.toggle() }
            }
            highlightMenu
            iconToggle("list.bullet", on: paragraph?.listType == .bullet, id: "fmt-bullet", label: "Bullet list") {
                change { $0.listType = $0.listType == .bullet ? .none : .bullet }
            }
            iconToggle("list.number", on: paragraph?.listType == .number, id: "fmt-number", label: "Numbered list") {
                change { $0.listType = $0.listType == .number ? .none : .number }
            }
        }
    }

    // Row 2: text-colour dots, then alignment
    private var rowTwo: some View {
        HStack(spacing: 0) {
            ForEach(DocxFormatBar.colors, id: \.self) { hex in
                colorDot(hex)
            }
            Spacer().frame(width: 10)
            iconToggle("text.alignleft", on: paragraph?.align == .left, id: "fmt-align-left", label: "Align left") {
                change { $0.align = .left }
            }
            iconToggle("text.aligncenter", on: paragraph?.align == .center, id: "fmt-align-center", label: "Align center") {
                change { $0.align = .center }
            }
            iconToggle("text.alignright", on: paragraph?.align == .right, id: "fmt-align-right", label: "Align right") {
                change { $0.align = .right }
            }
            iconToggle("text.justify", on: paragraph?.align == .justify, id: "fmt-align-justify", label: "Justify") {
                change { $0.align = .justify }
            }
        }
    }

    /// The font of the paragraph, and the list to choose another.
    private var fontMenu: some View {
        let current: String = paragraph?.fontFamily ?? ""
        let shown: String = current.isEmpty ? "Document font" : current
        return PopupMenuButton(name: "Font " + shown, id: "fmt-font", items: {
            DocxFormatBar.fonts.map { name in
                PopupItem(name.isEmpty ? "Document font" : name) { change { $0.fontFamily = name } }
            }
        }) {
            HStack(spacing: 6) {
                Text(shown).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11))
            }
            .foregroundStyle(Pal.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(Pal.surfaceGray))
        }
    }

    /// The size between "smaller" and "larger": a tap opens the list of sizes.
    private var sizeMenu: some View {
        let current: Int = paragraph?.fontSize ?? defaultSize
        return PopupMenuButton(name: "Font size \(current)", id: "fmt-size", items: {
            DocxFormatBar.sizes.map { size in
                PopupItem("\(size)") { change { $0.fontSize = size } }
            }
        }) {
            Text("\(current)")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Pal.textPrimary)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 8).fill(Pal.surfaceGray))
        }
    }

    // Row 3: heading buttons
    private var rowThree: some View {
        HStack(spacing: 8) {
            headingButton("H1", on: paragraph?.heading == 1, id: "fmt-h1") {
                change { $0.heading = 1; $0.bold = true; $0.fontSize = 24 }
            }
            headingButton("H2", on: paragraph?.heading == 2, id: "fmt-h2") {
                change { $0.heading = 2; $0.bold = true; $0.fontSize = 18 }
            }
            headingButton("Normal", on: paragraph == nil || paragraph?.heading == 0, id: "fmt-normal") {
                change { $0.heading = 0; $0.bold = false; $0.fontSize = defaultSize }
            }
            Spacer(minLength: 0)
        }
    }

    private var stepper: some View {
        HStack(spacing: 0) {
            Button { change { $0.fontSize = max($0.fontSize - 1, 6) } } label: {
                Image(systemName: "minus").foregroundStyle(Pal.docxBlue).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Smaller")
            .accessibilityIdentifier("fmt-smaller")
            sizeMenu
            Button { change { $0.fontSize = min($0.fontSize + 1, 96) } } label: {
                Image(systemName: "plus").foregroundStyle(Pal.docxBlue).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Larger")
            .accessibilityIdentifier("fmt-larger")
        }
    }

    private func box(on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 8).fill(on ? Pal.fillBlue : Pal.surfaceGray)
    }

    private func letterToggle(_ letter: String, on: Bool, id: String, weight: Font.Weight = .regular, italic: Bool = false,
                              underline: Bool = false, strike: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(letter)
                .font(.system(size: 16, weight: weight))
                .italic(italic)
                .underline(underline)
                .strikethrough(strike)
                .foregroundStyle(on ? Pal.docxBlue : Pal.textPrimary)
                .frame(width: 36, height: 36)
                .background(box(on: on))
                .padding(2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityValue(on ? "on" : "off")
    }

    private func iconToggle(_ symbol: String, on: Bool, id: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16))
                .foregroundStyle(on ? Pal.docxBlue : Pal.textPrimary)
                .frame(width: 36, height: 36)
                .background(box(on: on))
                .padding(2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        .accessibilityValue(on ? "on" : "off")
    }

    private func headingButton(_ title: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: on ? .bold : .medium))
                .foregroundStyle(on ? Pal.docxBlue : Pal.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(box(on: on))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityValue(on ? "on" : "off")
    }

    private func colorDot(_ hex: String) -> some View {
        let current: String = paragraph?.colorHex ?? ""
        let isSelected = current.lowercased() == hex.lowercased()
        return Button { change { $0.colorHex = hex } } label: {
            Circle()
                .fill(Pal.color(hexString: hex) ?? Color.black)
                .frame(width: 24, height: 24)
                .overlay {
                    if isSelected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white) }
                }
                .padding(3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Text colour \(hex)")
        .accessibilityIdentifier("fmt-color-\(hex)")
        .accessibilityValue(isSelected ? "on" : "off")
    }

    private var highlightMenu: some View {
        let current: String = paragraph?.highlight ?? "none"
        let fill: Color = current != "none" ? (DocxFormatBar.highlightColor(current) ?? Pal.fillBlue) : Pal.surfaceGray
        return PopupMenuButton(name: "Highlight", id: "fmt-highlight", items: {
            DocxFormatBar.highlights.map { name in
                PopupItem(DocxFormatBar.highlightTitle(name)) { change { $0.highlight = name } }
            }
        }) {
            Image(systemName: "highlighter")
                .font(.system(size: 16))
                .foregroundStyle(Pal.textPrimary)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 8).fill(fill))
                .padding(2)
        }
    }
}
