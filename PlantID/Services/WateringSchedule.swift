import Foundation
import UserNotifications

/// Pure watering date math (tested).
enum WateringSchedule {
    static let minDays = 1
    static let maxDays = 60
    /// Reminders fire at this local hour.
    static let reminderHour = 9

    static func clampDays(_ days: Int) -> Int { min(max(days, minDays), maxDays) }

    /// The next watering date: `everyDays` after the last watering (or after `now`
    /// if never watered), at 9:00. If that moment has already passed, the plant is
    /// overdue and the next reminder is the next 9:00 after `now`.
    static func nextWatering(lastWatered: Date?, everyDays: Int, now: Date, calendar: Calendar = .current) -> Date {
        let days = clampDays(everyDays)
        let base = calendar.startOfDay(for: lastWatered ?? now)
        let dueDay = calendar.date(byAdding: .day, value: days, to: base) ?? base
        let due = at9(dueDay, calendar: calendar)
        if due > now { return due }
        return nextNine(after: now, calendar: calendar)
    }

    /// `count` reminder dates, starting with `nextWatering`, spaced `everyDays` apart.
    static func upcoming(lastWatered: Date?, everyDays: Int, now: Date, count: Int, calendar: Calendar = .current) -> [Date] {
        let days = clampDays(everyDays)
        let first = nextWatering(lastWatered: lastWatered, everyDays: days, now: now, calendar: calendar)
        var dates: [Date] = []
        var i = 0
        while i < count {
            let day = calendar.date(byAdding: .day, value: i * days, to: first) ?? first
            dates.append(at9(day, calendar: calendar))
            i += 1
        }
        return dates
    }

    /// Whole days from today until `date` (0 = today, negative = overdue).
    static func daysUntil(_ date: Date, now: Date, calendar: Calendar = .current) -> Int {
        let a = calendar.startOfDay(for: now)
        let b = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    /// True when watering is due today or overdue (or the plant was never watered).
    static func isDue(lastWatered: Date?, everyDays: Int, now: Date, calendar: Calendar = .current) -> Bool {
        guard let lastWatered else { return true }
        let base = calendar.startOfDay(for: lastWatered)
        let dueDay = calendar.date(byAdding: .day, value: clampDays(everyDays), to: base) ?? base
        return calendar.startOfDay(for: now) >= dueDay
    }

    /// Human text such as "Water today", "Water tomorrow", "Water in 4 days".
    static func label(lastWatered: Date?, everyDays: Int, now: Date, calendar: Calendar = .current) -> String {
        if isDue(lastWatered: lastWatered, everyDays: everyDays, now: now, calendar: calendar) {
            return lastWatered == nil ? "Not watered yet" : "Water today"
        }
        let next = nextWatering(lastWatered: lastWatered, everyDays: everyDays, now: now, calendar: calendar)
        let n = daysUntil(next, now: now, calendar: calendar)
        if n <= 0 { return "Water today" }
        if n == 1 { return "Water tomorrow" }
        return "Water in \(n) days"
    }

    private static func at9(_ day: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: day) ?? day
    }

    private static func nextNine(after now: Date, calendar: Calendar) -> Date {
        let today9 = at9(now, calendar: calendar)
        if today9 > now { return today9 }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return at9(tomorrow, calendar: calendar)
    }
}

/// Local watering notifications. Repeating every N days isn't possible with one
/// calendar trigger, so each plant gets its next few dates as one-shot requests;
/// they are rebuilt whenever the app becomes active or the plant is watered.
enum WateringReminders {
    static let perPlant = 4

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func identifiers(for id: UUID) -> [String] {
        (0..<perPlant).map { "water-\(id.uuidString)-\($0)" }
    }

    static func schedule(_ plant: GardenPlant, now: Date = Date()) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers(for: plant.id))
        guard plant.remindersOn else { return }
        let dates = WateringSchedule.upcoming(lastWatered: plant.lastWatered, everyDays: plant.waterEveryDays,
                                              now: now, count: perPlant)
        let ids = identifiers(for: plant.id)
        for (i, date) in dates.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = "Time to water \(plant.title)"
            content.body = "Check the soil first. If the top few centimetres are dry, give it a drink."
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            center.add(UNNotificationRequest(identifier: ids[i], content: content, trigger: trigger)) { _ in }
        }
    }

    static func cancel(_ id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers(for: id))
    }
}
