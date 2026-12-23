import SwiftUI

extension View {
    /// Clear list row, so cards and empty states sit directly on the page colour.
    func kitClearRow() -> some View {
        self.listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// Markdown for chat bubbles via `AttributedString(markdown:)`. Headings and bullets are
/// pre-processed because inline-only parsing keeps line breaks but not block syntax.
enum MarkdownRenderer {
    static func preprocess(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let title = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? line : "**" + title + "**"
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                return "• " + String(trimmed.dropFirst(2))
            }
            return line
        }
        return lines.joined(separator: "\n")
    }

    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var prepared = preprocess(text)
        // While a reply streams in, a bold run may not be closed yet; close it so "**" never shows.
        if prepared.components(separatedBy: "**").count % 2 == 0 { prepared += "**" }
        if prepared.filter({ $0 == "`" }).count % 2 == 1 { prepared += "`" }
        if let parsed = try? AttributedString(markdown: prepared, options: options) { return parsed }
        return AttributedString(text)
    }
}

/// A short message at the top of the screen that hides itself.
struct ToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let message {
                    Text(message)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Kit.card, in: Capsule())
                        .overlay(Capsule().stroke(Kit.line))
                        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                        .padding(.top, 8)
                        .padding(.horizontal)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .accessibilityIdentifier("toast")
                        .task(id: message) {
                            try? await Task.sleep(nanoseconds: 2_400_000_000)
                            withAnimation { self.message = nil }
                        }
                }
            }
            .animation(.spring(duration: 0.3), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View {
        modifier(ToastModifier(message: message))
    }
}

/// Toolbar crown that opens the paywall.
struct CrownButton: View {
    let isPro: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(isPro ? "Pro" : "Go Pro", systemImage: "crown.fill")
        }
        .tint(Kit.blue)
        .accessibilityIdentifier("proButton")
    }
}

/// One saved chat: icon, title, time and the start of the last message.
struct ThreadRow: View {
    let thread: ChatThread

    private var icon: String {
        thread.hasDocument ? "doc.text.fill" : AssistantTemplate.find(thread.templateID).icon
    }

    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(thread.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(thread.updated.formatted(.relative(presentation: .named)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(thread.preview).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
        }
    }
}
