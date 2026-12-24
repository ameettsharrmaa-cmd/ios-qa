import SwiftUI

/// Card with a small caption and a text field.
struct FormField: View {
    let label: String
    var prompt = ""
    @Binding var text: String
    var id = ""
    var content: UITextContentType? = nil
    var keyboard: UIKeyboardType = .default
    var caps: TextInputAutocapitalization = .sentences
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(focused ? Kit.blue : Color.secondary)
                .accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(prompt))
                .textContentType(content)
                .keyboardType(keyboard)
                .textInputAutocapitalization(caps)
                .focused($focused)
                .frame(minHeight: 34)
                .accessibilityIdentifier(id)
        }
        .formCard(focused: focused)
        .onTapGesture { focused = true }
    }
}

extension View {
    func formCard(focused: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return self
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Kit.card, in: shape)
            .overlay(shape.stroke(focused ? Kit.blue : Kit.line, lineWidth: focused ? 2 : 1))
            .contentShape(Rectangle())
    }
}

/// Dashed "add another" button label.
struct AddLabel: View {
    let title: String

    var body: some View {
        Label(title, systemImage: "plus")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Kit.blue)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Kit.blue.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            }
            .contentShape(Rectangle())
    }
}

/// "…" menu of a list entry: reorder and delete (asks first).
struct EntryMenu: View {
    let name: String
    let canMoveUp: Bool
    let canMoveDown: Bool
    let move: (Int) -> Void
    let delete: () -> Void
    @State private var confirming = false

    var body: some View {
        Menu {
            if canMoveUp { Button { move(-1) } label: { Label("Move Up", systemImage: "arrow.up") } }
            if canMoveDown { Button { move(1) } label: { Label("Move Down", systemImage: "arrow.down") } }
            Button(role: .destructive) { confirming = true } label: { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(Color.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Options for \(name)")
        .accessibilityIdentifier("entryMenu")
        .alert("Delete \(name)?", isPresented: $confirming) {
            Button("Delete", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// Which writer is used, that it is private, and how many free rewrites are left.
struct AIFooter: View {
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var writer: AIWriter
    @AppStorage(AIUsage.key) private var used = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !pro.isPro {
                Text("\(max(0, AIUsage.freeLimit - used)) free rewrites left").fontWeight(.semibold)
            }
            Text("Uses \(writer.engineLabel) and only the facts you entered.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WritingOverlay: View {
    let working: Bool

    var body: some View {
        if working {
            ProgressView("Writing…")
                .tint(Kit.blue)
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

/// Wraps chips onto as many lines as they need.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(subviews, width: proposal.width ?? 320)
        return CGSize(width: proposal.width ?? 320, height: result.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(subviews, width: bounds.width)
        for (index, view) in subviews.enumerated() {
            let frame = result.frames[index]
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified)
            let size = CGSize(width: min(ideal.width, width), height: ideal.height)
            if x > 0 && x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (frames, y + rowHeight)
    }
}
