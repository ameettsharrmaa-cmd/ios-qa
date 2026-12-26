import Foundation

/// Pure grouping logic, kept free of Photos/Vision so it can be unit-tested.
///
/// Items are assumed to be sorted by creation date. Similar shots are almost always taken
/// close together, so each item is only compared with the next `window` items. This keeps
/// a 20k-photo library scan roughly linear instead of quadratic.
enum SimilarityClusterer {

    /// - Parameters:
    ///   - count: number of items.
    ///   - window: how many following items to compare each item with.
    ///   - threshold: items closer than this distance are grouped.
    ///   - distance: returns the distance between items `i` and `j`, or nil if it can't be computed.
    /// - Returns: groups of item indices, each with at least 2 members, in ascending order.
    static func cluster(
        count: Int,
        window: Int,
        threshold: Float,
        distance: (Int, Int) -> Float?
    ) -> [[Int]] {
        guard count > 1, window > 0 else { return [] }
        var used = Array(repeating: false, count: count)
        var groups: [[Int]] = []
        for i in 0..<count where !used[i] {
            var group = [i]
            used[i] = true
            let upper = min(i + 1 + window, count)
            for j in (i + 1)..<upper where !used[j] {
                if let d = distance(i, j), d < threshold {
                    group.append(j)
                    used[j] = true
                }
            }
            if group.count > 1 { groups.append(group) }
        }
        return groups
    }

    /// Index (within the group) of the item to keep: a favorite if there is one, then the one
    /// with the most pixels, ties broken by the newest (last) item.
    static func bestIndex(pixelCounts: [Int], favorites: Set<Int> = []) -> Int {
        guard !pixelCounts.isEmpty else { return 0 }
        let candidates = favorites.isEmpty ? Array(pixelCounts.indices) : favorites.sorted()
        var best = candidates[0]
        for i in candidates where pixelCounts[i] >= pixelCounts[best] { best = i }
        return best
    }

    /// The items that can go: never the best one and never a favorite.
    static func extraIndices(count: Int, best: Int, favorites: Set<Int>) -> [Int] {
        (0..<count).filter { $0 != best && !favorites.contains($0) }
    }
}
