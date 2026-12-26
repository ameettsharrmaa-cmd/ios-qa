import Foundation

/// Keep/delete decisions for swipe cleaning, with undo. Pure and unit-tested.
struct SwipeSession {
    enum Decision: Equatable { case keep, delete }

    let ids: [String]
    private(set) var index = 0
    private(set) var decisions: [String: Decision] = [:]
    private var history: [String] = []

    init(ids: [String]) { self.ids = ids }

    var current: String? { index < ids.count ? ids[index] : nil }
    var isFinished: Bool { index >= ids.count }
    var toDelete: [String] { ids.filter { decisions[$0] == .delete } }
    var keptCount: Int { decisions.values.filter { $0 == .keep }.count }

    mutating func decide(_ decision: Decision) {
        guard let id = current else { return }
        decisions[id] = decision
        history.append(id)
        index += 1
    }

    mutating func undo() {
        guard let last = history.popLast() else { return }
        decisions[last] = nil
        index = max(0, index - 1)
    }

    /// Un-marks a photo from the review screen before deleting.
    mutating func rescue(_ id: String) {
        if decisions[id] == .delete { decisions[id] = .keep }
    }
}

/// Groups dates into calendar months, newest first. Pure and unit-tested.
enum MonthBuckets {
    struct Bucket: Identifiable, Equatable {
        var id: String { "\(year)-\(month)" }
        let year: Int
        let month: Int
        var indices: [Int]
    }

    static func make(dates: [Date?], calendar: Calendar = .current) -> [Bucket] {
        var map: [String: Bucket] = [:]
        for (i, date) in dates.enumerated() {
            guard let date else { continue }
            let c = calendar.dateComponents([.year, .month], from: date)
            let y = c.year ?? 0, m = c.month ?? 0
            map["\(y)-\(m)", default: Bucket(year: y, month: m, indices: [])].indices.append(i)
        }
        return map.values.sorted { ($0.year, $0.month) > ($1.year, $1.month) }
    }
}
