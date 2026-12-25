import Foundation

/// Streak maths over the set of days with a meaningful entry. Pure and unit-tested.
enum Streak {

    /// Consecutive days ending today — or yesterday, so a streak isn't "lost" before you've
    /// had a chance to write today.
    static func current(days: Set<Date>, today: Date, calendar: Calendar = .current) -> Int {
        let normalized = Set(days.map { calendar.startOfDay(for: $0) })
        var cursor = calendar.startOfDay(for: today)
        if !normalized.contains(cursor) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor),
                  normalized.contains(yesterday) else { return 0 }
            cursor = yesterday
        }
        var count = 0
        while normalized.contains(cursor) {
            count += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return count
    }

    static func longest(days: Set<Date>, calendar: Calendar = .current) -> Int {
        let sorted = Set(days.map { calendar.startOfDay(for: $0) }).sorted()
        var best = 0, run = 0
        var previous: Date?
        for d in sorted {
            if let p = previous, let next = calendar.date(byAdding: .day, value: 1, to: p), next == d {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = d
        }
        return best
    }
}

/// Average mood per day for the last N days (nil where no mood was logged). Pure and unit-tested.
enum MoodStats {
    struct Point: Identifiable, Equatable {
        var id: Date { day }
        let day: Date
        let mood: Int?
    }

    static func lastDays(_ n: Int, entries: [Entry], today: Date, calendar: Calendar = .current) -> [Point] {
        let byDay = Dictionary(grouping: entries, by: { calendar.startOfDay(for: $0.day) })
        let start = calendar.startOfDay(for: today)
        return (0..<n).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: start) else { return nil }
            return Point(day: day, mood: byDay[day]?.compactMap(\.mood).first?.rawValue)
        }
    }

    static func average(_ points: [Point]) -> Double? {
        let values = points.compactMap(\.mood)
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }
}
