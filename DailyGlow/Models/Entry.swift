import Foundation

enum Mood: Int, Codable, CaseIterable, Identifiable {
    case awful = 1, low, okay, good, great
    var id: Int { rawValue }
    var emoji: String {
        switch self {
        case .awful: return "😞"
        case .low: return "😕"
        case .okay: return "😐"
        case .good: return "🙂"
        case .great: return "😄"
        }
    }
    var label: String {
        switch self {
        case .awful: return "Awful"
        case .low: return "Low"
        case .okay: return "Okay"
        case .good: return "Good"
        case .great: return "Great"
        }
    }
}

/// A calendar day as text, independent of time zones. Pure and unit-tested.
enum DayKey {
    static func make(_ date: Date, calendar: Calendar) -> String {
        let c = gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04ld-%02ld-%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The first moment of that day in the calendar's time zone.
    static func date(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let g = gregorian(calendar)
        return g.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])).map { g.startOfDay(for: $0) }
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        return g
    }
}

/// One journal entry per calendar day.
struct Entry: Codable, Identifiable, Hashable {
    var id = UUID()
    /// Start of the day this entry belongs to, in the time zone the iPhone is in now.
    var day: Date
    var prompt = ""
    var gratitudes: [String] = ["", "", ""]
    var note = ""
    var mood: Mood?
    var photoFile: String?
    var updatedAt = Date()
    /// The calendar day itself ("2026-11-27"). It stays the same when the user travels; `day` follows it.
    /// Missing in journals saved by the first version.
    var dayKey: String?

    var filledGratitudes: [String] {
        gratitudes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// An entry counts toward the streak once it has at least one gratitude or a note.
    var isMeaningful: Bool {
        !filledGratitudes.isEmpty || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
