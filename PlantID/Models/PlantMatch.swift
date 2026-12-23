import Foundation

/// One candidate species returned by the proxy's slim JSON:
/// `[{scientificName, commonNames, family, genus, score, images:[url]}]`.
struct PlantMatch: Codable, Identifiable, Hashable {
    var scientificName: String
    var commonNames: [String]
    var family: String
    var genus: String
    /// 0...1 confidence from the identification service.
    var score: Double
    var images: [URL]

    var id: String { scientificName }

    init(scientificName: String, commonNames: [String] = [], family: String = "", genus: String = "",
         score: Double, images: [URL] = []) {
        self.scientificName = scientificName
        self.commonNames = commonNames
        self.family = family
        self.genus = genus
        self.score = score
        self.images = images
    }

    private enum CodingKeys: String, CodingKey {
        case scientificName, commonNames, family, genus, score, images
    }

    /// Tolerant decoding: only `scientificName` is required; bad image URLs are skipped.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scientificName = try c.decode(String.self, forKey: .scientificName)
        commonNames = (try? c.decodeIfPresent([String].self, forKey: .commonNames)) ?? []
        family = (try? c.decodeIfPresent(String.self, forKey: .family)) ?? ""
        genus = (try? c.decodeIfPresent(String.self, forKey: .genus)) ?? ""
        let raw = (try? c.decodeIfPresent(Double.self, forKey: .score)) ?? 0
        score = min(max(raw, 0), 1)
        let strings = (try? c.decodeIfPresent([String].self, forKey: .images)) ?? []
        images = strings.compactMap { s in
            guard let url = URL(string: s), let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else { return nil }
            return url
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(scientificName, forKey: .scientificName)
        try c.encode(commonNames, forKey: .commonNames)
        try c.encode(family, forKey: .family)
        try c.encode(genus, forKey: .genus)
        try c.encode(score, forKey: .score)
        try c.encode(images.map(\.absoluteString), forKey: .images)
    }

    /// Best human name: first common name, else the scientific name.
    var displayName: String { commonNames.first ?? scientificName }

    /// Whole-number percentage, e.g. 0.874 -> 87.
    var percent: Int { Int((score * 100).rounded()) }

    /// Decodes the proxy response and sorts it best-first.
    static func decodeList(_ data: Data) throws -> [PlantMatch] {
        let list = try JSONDecoder().decode([PlantMatch].self, from: data)
        return list.sorted { $0.score > $1.score }
    }
}

/// Which part of the plant the photo shows. Matches Pl@ntNet's `organs` values.
enum PlantOrgan: String, CaseIterable, Identifiable, Codable {
    case auto, leaf, flower, fruit, bark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .leaf: return "Leaf"
        case .flower: return "Flower"
        case .fruit: return "Fruit"
        case .bark: return "Bark"
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "sparkles"
        case .leaf: return "leaf"
        case .flower: return "camera.macro"
        case .fruit: return "carrot"
        case .bark: return "tree"
        }
    }
}
