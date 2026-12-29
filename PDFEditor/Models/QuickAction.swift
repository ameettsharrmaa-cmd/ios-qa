import Foundation

/// A job that can be started from the home screen. The editor opens the PDF and goes straight to it.
enum QuickAction: String, CaseIterable, Identifiable, Hashable {
    case sign, fill, draw, pages, merge, split, compress, protect, watermark

    var id: String { rawValue }

    /// The tool row on the home screen. Sign and Fill sit on the latest PDF instead.
    static let toolRow: [QuickAction] = [.draw, .pages, .merge, .split, .compress, .protect, .watermark]

    var title: String {
        switch self {
        case .sign: return "Sign"
        case .fill: return "Fill"
        case .draw: return "Draw"
        case .pages: return "Pages"
        case .merge: return "Merge"
        case .split: return "Split"
        case .compress: return "Compress"
        case .protect: return "Password"
        case .watermark: return "Watermark"
        }
    }

    var icon: String {
        switch self {
        case .sign: return "signature"
        case .fill: return "list.bullet.rectangle"
        case .draw: return "pencil.tip"
        case .pages: return "square.grid.2x2"
        case .merge: return "doc.on.doc"
        case .split: return "scissors"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .protect: return "lock"
        case .watermark: return "drop"
        }
    }

    /// Title of the "which PDF?" sheet.
    var question: String {
        switch self {
        case .sign: return "Sign which PDF?"
        case .fill: return "Fill which PDF?"
        case .draw: return "Draw on which PDF?"
        case .pages: return "Arrange which PDF?"
        case .merge: return "Add pages to which PDF?"
        case .split: return "Split which PDF?"
        case .compress: return "Compress which PDF?"
        case .protect: return "Protect which PDF?"
        case .watermark: return "Watermark which PDF?"
        }
    }

    /// Same rule as in the editor: only the pen is free.
    var isPro: Bool { self != .draw }
}

/// Opens a PDF in the editor, optionally with a tool already started.
struct EditorRoute: Hashable {
    let url: URL
    var action: QuickAction? = nil
}
