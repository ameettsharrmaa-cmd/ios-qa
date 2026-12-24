import Photos

struct SimilarGroup: Identifiable {
    let id = UUID()
    let assets: [PHAsset]
    let bestIndex: Int
    /// What "Keep best" deletes. Favorites always stay.
    let extras: [PHAsset]

    /// Nil when there is nothing to delete, for example when all are favorites.
    init?(assets: [PHAsset]) {
        let favorites = Set(assets.indices.filter { assets[$0].isFavorite })
        let best = SimilarityClusterer.bestIndex(pixelCounts: assets.map { $0.pixelWidth * $0.pixelHeight }, favorites: favorites)
        let extra = SimilarityClusterer.extraIndices(count: assets.count, best: best, favorites: favorites)
        guard !extra.isEmpty else { return nil }
        self.assets = assets
        bestIndex = best
        extras = extra.map { assets[$0] }
    }

    var reclaimableBytes: Int64 {
        extras.reduce(0) { $0 + $1.fileSizeEstimate }
    }
}

/// Looking up a file size is slow and the original file does not change, so each size is read once.
private enum FileSizeCache {
    static let shared = NSCache<NSString, NSNumber>()
}

extension PHAsset {
    /// Size of the original file. Uses PHAssetResource's fileSize (0 if unavailable, e.g. iCloud-only).
    var fileSizeEstimate: Int64 {
        FileSizeCache.shared.object(forKey: localIdentifier as NSString)?.int64Value ?? readFileSize()
    }

    /// Reads the size and remembers it. The scan calls this in the background for all it found,
    /// so the screens don't have to. It also tries again where the size was unknown before.
    @discardableResult
    func readFileSize() -> Int64 {
        let key = localIdentifier as NSString
        if let known = FileSizeCache.shared.object(forKey: key), known.int64Value > 0 { return known.int64Value }
        let resources = PHAssetResource.assetResources(for: self)
        let original = resources.first { $0.type == .photo || $0.type == .video } ?? resources.first
        let bytes = (original?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
        FileSizeCache.shared.setObject(NSNumber(value: bytes), forKey: key)
        return bytes
    }

    var dayText: String { creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "No date" }

    /// What VoiceOver says for a thumbnail.
    var spokenName: String {
        var kind = "Photo"
        if mediaType == .video { kind = "Video" } else if mediaSubtypes.contains(.photoScreenshot) { kind = "Screenshot" }
        return "\(kind), \(dayText), \(ScanText.size(bytes: fileSizeEstimate, count: 1))"
    }
}
