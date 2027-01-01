import Foundation

/// A job that can be started from the home screen. The editor opens the PDF and goes straight to it.
enum QuickAction: String, CaseIterable, Identifiable, Hashable {
    case edit, sign, fill, draw, pages, merge, split, compress, protect, watermark

    var id: String { rawValue }

    /// The Edit part of the home screen.
    static let home: [QuickAction] = [.edit, .sign, .fill, .merge, .compress, .split, .draw, .pages]
    /// On the Tools screen, next to the converters.
    static let more: [QuickAction] = [.protect, .watermark]

    /// The full name under the icon.
    var fullName: String {
        switch self {
        case .edit: return "Edit PDF"
        case .sign: return "Sign PDF"
        case .fill: return "Fill PDF Form"
        case .draw: return "Draw on PDF"
        case .pages: return "Organize PDF"
        case .merge: return "Merge PDF"
        case .split: return "Split PDF"
        case .compress: return "Compress PDF"
        case .protect: return "Protect PDF"
        case .watermark: return "Watermark PDF"
        }
    }

    var title: String {
        switch self {
        case .edit: return "Edit Text"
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

    /// The drawn icon in the asset catalog.
    var picture: String { "tool-" + rawValue }

    /// Title of the "which PDF?" sheet.
    var question: String {
        switch self {
        case .edit: return "Edit which PDF?"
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
