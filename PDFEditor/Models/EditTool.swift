import UIKit

/// The annotation tools in the editor's bottom strip.
enum EditTool: String, CaseIterable, Identifiable {
    case select, highlight, underline, strikeout, pen, rectangle, oval, arrow, text, note

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .highlight: return "Highlight"
        case .underline: return "Underline"
        case .strikeout: return "Strike"
        case .pen: return "Pen"
        case .rectangle: return "Box"
        case .oval: return "Oval"
        case .arrow: return "Arrow"
        case .text: return "Text"
        case .note: return "Note"
        }
    }

    var icon: String {
        switch self {
        case .select: return "hand.point.up.left"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikeout: return "strikethrough"
        case .pen: return "pencil.tip"
        case .rectangle: return "rectangle"
        case .oval: return "circle"
        case .arrow: return "arrow.up.right"
        case .text: return "textformat"
        case .note: return "note.text"
        }
    }

    /// Free plan: viewing, highlighting and the pen.
    var isPro: Bool { !(self == .select || self == .highlight || self == .pen) }

    /// Applied to the current text selection instead of drawn.
    var isMarkup: Bool { self == .highlight || self == .underline || self == .strikeout }

    /// Needs the touch overlay above the page (scrolling pauses while it's active).
    var usesCanvas: Bool {
        switch self {
        case .pen, .rectangle, .oval, .arrow, .text, .note: return true
        case .select, .highlight, .underline, .strikeout: return false
        }
    }

    /// Shows the colour / width palette.
    var usesInk: Bool {
        switch self {
        case .pen, .rectangle, .oval, .arrow, .text: return true
        case .select, .highlight, .underline, .strikeout, .note: return false
        }
    }

    /// Placed with a single tap, then asks for text.
    var placesByTap: Bool { self == .text || self == .note }
}

enum InkColor: String, CaseIterable, Identifiable {
    case black, crimson, blue, green, orange

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    var uiColor: UIColor {
        switch self {
        case .black: return UIColor(white: 0.1, alpha: 1)
        case .crimson: return UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1)
        case .blue: return UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1)
        case .green: return UIColor(red: 0.09, green: 0.6, blue: 0.35, alpha: 1)
        case .orange: return UIColor(red: 0.96, green: 0.55, blue: 0.1, alpha: 1)
        }
    }
}

enum InkWidth: Int, CaseIterable, Identifiable {
    case thin = 2, medium = 4, thick = 8

    var id: Int { rawValue }
    var points: CGFloat { CGFloat(rawValue) }

    var label: String {
        switch self {
        case .thin: return "Thin"
        case .medium: return "Medium"
        case .thick: return "Thick"
        }
    }
}

/// Where a text box or sticky note goes, in page coordinates.
struct PagePoint: Equatable {
    let pageIndex: Int
    let point: CGPoint
    let isNote: Bool
}
