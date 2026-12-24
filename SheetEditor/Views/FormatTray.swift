import SwiftUI

/// Two rows under the grid (Pro): style, alignment and number format, then colours.
/// The sheet stays visible, so every tap shows its result at once.
@MainActor
struct FormatTray: View {
    @ObservedObject var model: EditorModel
    let onDone: () -> Void

    enum ColorTarget: String, CaseIterable, Identifiable {
        case text, fill
        var id: String { rawValue }
        var icon: String { self == .text ? "textformat" : "paintbrush.fill" }
        var label: String { self == .text ? "Text color" : "Fill color" }
    }

    @State private var target: ColorTarget = .fill

    static let textColors: [(hex: String?, name: String)] = [
        (nil, "Automatic"), ("DC2626", "Red"), ("EA580C", "Orange"), ("CA8A04", "Gold"), ("16A34A", "Green"),
        ("2563EB", "Blue"), ("7C3AED", "Purple"), ("DB2777", "Pink"), ("6B7280", "Gray"),
    ]
    static let fillColors: [(hex: String?, name: String)] = [
        (nil, "No fill"), ("FEE2E2", "Light red"), ("FFEDD5", "Light orange"), ("FEF9C3", "Light yellow"),
        ("DCFCE7", "Light green"), ("DBEAFE", "Light blue"), ("EDE9FE", "Light purple"), ("E5E7EB", "Light gray"),
        ("16A34A", "Green"), ("1F2937", "Charcoal"),
    ]

    var body: some View {
        VStack(spacing: 6) {
            styleRow
            colorRow
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("formatPanel")
    }

    // MARK: Style, alignment, number format

    private var styleRow: some View {
        let style = model.activeStyle
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                tool(active: style.bold, label: "Bold", id: "boldToggle") {
                    let bold = !style.bold
                    model.applyStyle { $0.bold = bold }
                } content: {
                    Image(systemName: "bold")
                }
                divider
                ForEach(CellAlignment.allCases) { a in
                    tool(active: style.alignment == a, label: "Align \(a.label)", id: "align-\(a.rawValue)") {
                        model.applyStyle { $0.alignment = a }
                    } content: {
                        Image(systemName: a.icon)
                    }
                }
                divider
                ForEach(NumberFormat.allCases) { f in
                    tool(active: style.format == f, label: f.label, id: "format-\(f.rawValue)") {
                        model.applyStyle { $0.format = f }
                    } content: {
                        formatSymbol(f)
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func formatSymbol(_ f: NumberFormat) -> some View {
        switch f {
        case .general: Text("123")
        case .number: Text("0.00")
        case .currency: Image(systemName: "dollarsign")
        case .percent: Image(systemName: "percent")
        case .date: Image(systemName: "calendar")
        case .time: Image(systemName: "clock")
        case .dateTime: Image(systemName: "calendar.badge.clock")
        }
    }

    private var divider: some View {
        Rectangle().fill(Kit.line).frame(width: 1, height: 26).padding(.horizontal, 3)
    }

    private func tool<Content: View>(active: Bool, label: String, id: String, action: @escaping () -> Void,
                                     @ViewBuilder content: () -> Content) -> some View {
        Button {
            action()
            Haptics.tap()
        } label: {
            content()
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.primary)
                .padding(.horizontal, 6)
                .frame(minWidth: 44, minHeight: 44)
                .background(active ? Kit.blue : Kit.page, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: Colours

    private var colorRow: some View {
        HStack(spacing: 6) {
            ForEach(ColorTarget.allCases) { t in
                Button { target = t } label: {
                    Image(systemName: t.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(target == t ? Kit.blue : Color.secondary)
                        .frame(width: 44, height: 44)
                        .background(target == t ? Kit.tint : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(t.label)
                .accessibilityIdentifier("colorTarget-\(t.rawValue)")
                .accessibilityAddTraits(target == t ? .isSelected : [])
            }
            swatches
            Button(action: onDone) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Kit.blue)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Done")
            .accessibilityIdentifier("formatDone")
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var swatches: some View {
        switch target {
        case .text:
            swatchRow(FormatTray.textColors, current: model.activeStyle.textColor) { hex in
                model.applyStyle { $0.textColor = hex }
            }
        case .fill:
            swatchRow(FormatTray.fillColors, current: model.activeStyle.fillColor) { hex in
                model.applyStyle { $0.fillColor = hex }
            }
        }
    }

    private func swatchRow(_ colors: [(hex: String?, name: String)], current: String?,
                           apply: @escaping (String?) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(colors.indices, id: \.self) { i in
                    let entry = colors[i]
                    Button {
                        apply(entry.hex)
                        Haptics.tap()
                    } label: {
                        dot(entry.hex, selected: entry.hex == current)
                    }
                    .accessibilityLabel(entry.name)
                    .accessibilityAddTraits(entry.hex == current ? .isSelected : [])
                    .accessibilityIdentifier("\(target.rawValue)Color-\(entry.hex ?? "none")")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func dot(_ hex: String?, selected: Bool) -> some View {
        let color: Color = hex.flatMap { Color(hex: $0) } ?? Color(.systemBackground)
        return ZStack {
            Circle().fill(color).overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 1))
            if hex == nil {
                Image(systemName: "circle.slash").foregroundStyle(Color.secondary)
            }
        }
        .frame(width: 28, height: 28)
        .padding(4)
        .overlay(Circle().stroke(selected ? Kit.blue : Color.clear, lineWidth: 2.5))
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}
