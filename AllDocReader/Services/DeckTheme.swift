import Foundation

/// The built-in colour themes for new presentations. Colours are "RRGGBB".
enum DeckTheme: String, CaseIterable, Identifiable {
    case plain, blue, dark, warm

    var id: String { rawValue }

    var name: String {
        switch self {
        case .plain: return "Plain white"
        case .blue: return "Blue"
        case .dark: return "Dark"
        case .warm: return "Warm"
        }
    }

    var background: String {
        switch self {
        case .plain: return "FFFFFF"
        case .blue: return "12409E"
        case .dark: return "1C1C1E"
        case .warm: return "FFF4E3"
        }
    }

    var titleColor: String {
        switch self {
        case .plain: return "1C1C1A"
        case .blue: return "FFFFFF"
        case .dark: return "FFFFFF"
        case .warm: return "A63F14"
        }
    }

    var textColor: String {
        switch self {
        case .plain: return "000000"
        case .blue: return "E6F1FB"
        case .dark: return "D9D9D9"
        case .warm: return "4A3426"
        }
    }
}
