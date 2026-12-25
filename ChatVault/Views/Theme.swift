import SwiftUI
import UIKit

enum CVTheme {
    /// Blue that stays readable as text on light and dark cards (the asset has a lighter dark-mode value).
    static let accent = Color.accentColor
    static let highlight = Color(red: 1.0, green: 0.90, blue: 0.45)
    static let currentHighlight = Color(red: 1.0, green: 0.74, blue: 0.20)

    /// My bubbles: deeper than `Kit.gradient` so white text stays easy to read.
    static let bubble = LinearGradient(colors: [Color(red: 0.145, green: 0.388, blue: 0.922),
                                                Color(red: 0.114, green: 0.306, blue: 0.847)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Monogram colours that tell people apart in a group. All carry white letters.
    static let namePalette: [Color] = [
        Color(red: 0.145, green: 0.388, blue: 0.922),
        Color(red: 0.012, green: 0.412, blue: 0.631),
        Color(red: 0.427, green: 0.345, blue: 0.851),
        Color(red: 0.118, green: 0.227, blue: 0.541),
        Color(red: 0.055, green: 0.455, blue: 0.565),
        Color(red: 0.278, green: 0.333, blue: 0.412),
        Color(red: 0.310, green: 0.275, blue: 0.898),
    ]

    /// Stable per-name colour (String.hashValue changes between launches, so sum the scalars).
    static func color(for name: String) -> Color {
        namePalette[seed(name) % namePalette.count]
    }

    static func seed(_ name: String) -> Int {
        var sum = 0
        for s in name.unicodeScalars { sum = (sum &+ Int(s.value)) % 10_007 }
        return sum
    }
}

enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

struct ToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let message {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Kit.blue, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .padding(.bottom, 30)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("toast")
                    .task(id: message) {
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        withAnimation { self.message = nil }
                    }
            }
        }
        .animation(.spring(duration: 0.3), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ExportFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

enum Bytes {
    static func string(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}

/// Rounded-square monogram for a chat or a person.
struct CVMonogram: View {
    let name: String
    let initials: String
    var size: CGFloat = 48

    init(name: String, initials: String, size: CGFloat = 48) {
        self.name = name
        self.initials = initials
        self.size = size
    }

    /// A person in a chat: the first letter of the name.
    init(person: String, size: CGFloat) {
        let letter = person.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "#"
        self.init(name: person, initials: letter, size: size)
    }

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(CVTheme.color(for: name), in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
            .accessibilityHidden(true)
    }
}
