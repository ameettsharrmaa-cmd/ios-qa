import Foundation
import NaturalLanguage

/// A language the translation engine offers. `id` is a short BCP-47 code such as "es", "en-GB" or "zh-TW".
struct Lang: Identifiable, Hashable {
    let id: String

    var name: String { LanguageNames.name(id) }
    var nativeName: String { LanguageNames.nativeName(id) }
}

enum LanguageNames {
    private static let english = Locale(identifier: "en_US")

    static func name(_ id: String) -> String {
        let p = LanguageMatch.parts(id)
        if p.code == "zh" { return p.script == "Hant" ? "Chinese (Traditional)" : "Chinese (Simplified)" }
        return english.localizedString(forIdentifier: id) ?? id
    }

    static func nativeName(_ id: String) -> String {
        Locale(identifier: id).localizedString(forIdentifier: id) ?? name(id)
    }
}

/// Matches codes that differ in detail ("pt" and "pt-BR", "zh-TW" and "zh-Hant").
enum LanguageMatch {
    struct Parts: Equatable {
        var code: String
        var script: String
        var region: String
    }

    static func parts(_ id: String) -> Parts {
        let given = Locale.Language(identifier: id.replacingOccurrences(of: "_", with: "-"))
        let full = Locale.Language(identifier: given.maximalIdentifier)
        var code = full.languageCode?.identifier ?? id
        if code == "nb" { code = "no" }
        return Parts(code: code, script: full.script?.identifier ?? "", region: full.region?.identifier ?? "")
    }

    /// Candidates in the same language, closest first.
    static func ranked(_ id: String, in candidates: [String]) -> [String] {
        let want = parts(id)
        var scored: [(id: String, score: Int, index: Int)] = []
        for (index, candidate) in candidates.enumerated() {
            let have = parts(candidate)
            guard have.code == want.code else { continue }
            var score = 0
            if have.script == want.script { score += 2 }
            if have.region == want.region { score += 1 }
            scored.append((id: candidate, score: score, index: index))
        }
        scored.sort { a, b in a.score != b.score ? a.score > b.score : a.index < b.index }
        return scored.map { $0.id }
    }

    static func best(_ id: String, in candidates: [String]) -> String? {
        if candidates.contains(id) { return id }
        return ranked(id, in: candidates).first
    }
}

/// On-device language detection.
enum LanguageDetector {
    static let minimumConfidence = 0.25

    /// The most likely supported language, or nil when the text is too short or unclear.
    static func detect(_ text: String, supported: [String]) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let guesses = recognizer.languageHypotheses(withMaximum: 3).sorted { $0.value > $1.value }
        for guess in guesses where guess.value >= minimumConfidence {
            if let match = LanguageMatch.best(guess.key.rawValue, in: supported) { return match }
        }
        return nil
    }
}

/// `source == nil` means "detect automatically".
struct LanguagePair: Equatable {
    var source: String?
    var target: String

    /// `fallback` is used when the source is automatic and nothing has been detected yet.
    func swapped(detected: String?, fallback: String) -> LanguagePair {
        var newTarget = source ?? detected ?? fallback
        if newTarget == target { newTarget = fallback }
        return LanguagePair(source: target, target: newTarget)
    }

    /// Choosing the other side's language swaps the two, so the pair never points at itself.
    func settingSource(_ id: String?, fallback: String) -> LanguagePair {
        guard let id else { return LanguagePair(source: nil, target: target) }
        if id != target { return LanguagePair(source: id, target: target) }
        return LanguagePair(source: id, target: source ?? fallback)
    }

    func settingTarget(_ id: String) -> LanguagePair {
        if id != source { return LanguagePair(source: source, target: id) }
        return LanguagePair(source: target, target: id)
    }
}
