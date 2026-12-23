import Foundation

/// One bundled houseplant care entry (Resources/care_guides.json).
struct CareInfo: Codable, Identifiable, Hashable {
    var commonName: String
    var scientificName: String
    var synonyms: [String]
    var light: String
    var water: String
    var humidity: String
    var waterEveryDays: Int
    var toxicToCats: Bool
    var toxicToDogs: Bool
    var note: String

    var id: String { scientificName }
    var isToxicToPets: Bool { toxicToCats || toxicToDogs }

    var toxicityText: String {
        switch (toxicToCats, toxicToDogs) {
        case (true, true): return "Toxic to cats and dogs"
        case (true, false): return "Toxic to cats"
        case (false, true): return "Toxic to dogs"
        case (false, false): return "Not known to be toxic to cats or dogs"
        }
    }
}

/// Matches identified species against the bundled care data.
struct CareLibrary {
    let entries: [CareInfo]

    init(entries: [CareInfo]) { self.entries = entries }

    static let shared: CareLibrary = CareLibrary.load(bundle: .main)

    static func load(bundle: Bundle) -> CareLibrary {
        guard let url = bundle.url(forResource: "care_guides", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([CareInfo].self, from: data) else {
            return CareLibrary(entries: [])
        }
        return CareLibrary(entries: list)
    }

    /// Lowercases, drops hybrid markers ("×", " x "), author names and cultivar
    /// quotes, and keeps the first two words: "Monstera deliciosa Liebm." -> "monstera deliciosa".
    static func normalize(_ name: String) -> String {
        var s = name.lowercased()
        s = s.replacingOccurrences(of: "×", with: " ")
        if let quote = s.firstIndex(where: { $0 == "'" || $0 == "\"" || $0 == "‘" || $0 == "’" }) {
            s = String(s[..<quote])
        }
        let words = s.split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)
            .filter { $0 != "x" && !$0.isEmpty }
        return words.prefix(2).joined(separator: " ")
    }

    static func genus(of name: String) -> String {
        normalize(name).split(separator: " ").first.map(String.init) ?? ""
    }

    /// Exact species (or synonym) match first; then a genus-level entry
    /// (an entry whose scientific name is a single word, e.g. "Phalaenopsis").
    func lookup(_ scientificName: String) -> CareInfo? {
        let key = Self.normalize(scientificName)
        guard !key.isEmpty else { return nil }
        if let hit = entries.first(where: { e in
            Self.normalize(e.scientificName) == key || e.synonyms.contains { Self.normalize($0) == key }
        }) {
            return hit
        }
        let genus = Self.genus(of: scientificName)
        return entries.first { e in
            let n = Self.normalize(e.scientificName)
            return !n.contains(" ") && n == genus
        }
    }
}
