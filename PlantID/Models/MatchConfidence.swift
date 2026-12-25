import Foundation

/// Plain words for the identification score, so a weak match never looks like a sure one.
enum MatchConfidence: Equatable {
    case strong, likely, uncertain, low

    init(score: Double) {
        if score >= 0.8 {
            self = .strong
        } else if score >= 0.5 {
            self = .likely
        } else if score >= 0.2 {
            self = .uncertain
        } else {
            self = .low
        }
    }

    var title: String {
        switch self {
        case .strong: return "Strong match"
        case .likely: return "Likely match"
        case .uncertain: return "Uncertain match"
        case .low: return "Low confidence"
        }
    }

    /// Extra advice for matches that should not be trusted as they are.
    var advice: String? {
        switch self {
        case .strong, .likely:
            return nil
        case .uncertain:
            return "Uncertain match. Compare it with the other possibilities, or add a second photo."
        case .low:
            return "Low confidence. Try a closer photo of a leaf or flower, or add a second photo."
        }
    }
}
