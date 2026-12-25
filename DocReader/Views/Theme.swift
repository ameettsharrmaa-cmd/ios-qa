import SwiftUI
import UIKit

/// App colours, all taken from the shared kit (white + blue).
enum Theme {
    static let accent = Kit.blue
    static let accentSoft = Kit.tint
    static let searchHighlight = Color.yellow.opacity(0.45)
    static let speechHighlight = Kit.sky.opacity(0.35)
    static let canvas = Kit.page
    static let card = Kit.card
}

extension DocKind {
    var symbol: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .word: return "doc.text"
        case .spreadsheet: return "tablecells"
        case .presentation: return "rectangle.on.rectangle"
        case .pages: return "doc.plaintext"
        case .numbers: return "chart.bar.doc.horizontal"
        case .keynote: return "play.rectangle"
        case .rtf: return "text.alignleft"
        case .text: return "text.justify.left"
        case .markdown: return "number"
        case .csv: return "list.bullet.rectangle"
        case .html: return "globe"
        case .image: return "photo"
        case .unknown: return "doc"
        }
    }

    var tint: Color {
        switch self {
        case .pdf: return Color(red: 0.90, green: 0.26, blue: 0.26)
        case .word, .pages: return Kit.blue
        case .spreadsheet, .numbers, .csv: return Color(red: 0.09, green: 0.60, blue: 0.32)
        case .presentation, .keynote: return Color(red: 0.92, green: 0.44, blue: 0.11)
        case .rtf, .text, .markdown: return Color(red: 0.39, green: 0.46, blue: 0.56)
        case .html: return Color(red: 0.05, green: 0.56, blue: 0.67)
        case .image: return Color(red: 0.55, green: 0.36, blue: 0.86)
        case .unknown: return .gray
        }
    }
}

extension FileGroup {
    var tint: Color { (kinds.first ?? .unknown).tint }
}

extension TagColor {
    var color: Color {
        switch self {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        case .gray: return .gray
        }
    }
}

/// Reader-mode page colours. Paper follows Light/Dark Mode; the others are Pro.
enum ReaderTheme: String, CaseIterable, Identifiable {
    case paper, sepia, dusk, night

    var id: String { rawValue }
    var isPro: Bool { self != .paper }

    var name: String {
        switch self {
        case .paper: return "Paper"
        case .sepia: return "Sepia"
        case .dusk: return "Dusk"
        case .night: return "Night"
        }
    }

    var background: Color {
        switch self {
        case .paper: return Color(uiColor: .systemBackground)
        case .sepia: return Color(red: 0.957, green: 0.925, blue: 0.847)
        case .dusk: return Color(red: 0.118, green: 0.165, blue: 0.149)
        case .night: return .black
        }
    }

    /// Behind the page card.
    var surround: Color {
        switch self {
        case .paper: return Kit.page
        case .sepia: return Color(red: 0.910, green: 0.867, blue: 0.769)
        case .dusk: return Color(red: 0.078, green: 0.114, blue: 0.102)
        case .night: return Color(white: 0.09)
        }
    }

    /// Keeps the navigation bar readable on the fixed-colour themes.
    var barScheme: ColorScheme? {
        switch self {
        case .paper: return nil
        case .sepia: return .light
        case .dusk, .night: return .dark
        }
    }

    var foreground: Color {
        switch self {
        case .paper: return .primary
        case .sepia: return Color(red: 0.357, green: 0.275, blue: 0.212)
        case .dusk: return Color(red: 0.847, green: 0.890, blue: 0.871)
        case .night: return Color(white: 0.70)
        }
    }
}

/// Soft coloured square with the file extension, or the type's symbol when there is none.
struct KindBadge: View {
    let kind: DocKind
    var ext: String = ""
    var size: CGFloat = 48

    var body: some View {
        Group {
            if ext.isEmpty {
                Image(systemName: kind.symbol).font(.system(size: size * 0.42, weight: .semibold))
            } else {
                Text(ext.uppercased())
                    .font(.system(size: size * 0.30, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .padding(.horizontal, 4)
            }
        }
        .foregroundStyle(kind.tint)
        .frame(width: size, height: size)
        .background(kind.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        .accessibilityHidden(true)
    }
}
