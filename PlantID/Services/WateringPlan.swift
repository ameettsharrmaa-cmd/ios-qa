import Foundation

/// Sorts the garden into "needs water now" and "coming up", using the same rules as `WateringSchedule`.
struct WateringPlan {
    struct Upcoming: Identifiable {
        let plant: GardenPlant
        let daysLeft: Int
        var id: UUID { plant.id }
    }

    struct Day: Identifiable {
        /// 0 is today.
        let id: Int
        let date: Date
        let count: Int
    }

    /// Due today, overdue or never watered; the most overdue first.
    let due: [GardenPlant]
    /// Everything else, soonest first.
    let upcoming: [Upcoming]
    /// Today and the next six days with the number of plants to water.
    let week: [Day]

    init(plants: [GardenPlant], now: Date, calendar: Calendar = .current) {
        var waiting: [GardenPlant] = []
        var later: [Upcoming] = []
        for plant in plants {
            if WateringSchedule.isDue(lastWatered: plant.lastWatered, everyDays: plant.waterEveryDays, now: now, calendar: calendar) {
                waiting.append(plant)
            } else {
                let next = WateringSchedule.nextWatering(lastWatered: plant.lastWatered, everyDays: plant.waterEveryDays,
                                                         now: now, calendar: calendar)
                later.append(Upcoming(plant: plant, daysLeft: WateringSchedule.daysUntil(next, now: now, calendar: calendar)))
            }
        }
        due = waiting.sorted {
            Self.daysLate($0, now: now, calendar: calendar) > Self.daysLate($1, now: now, calendar: calendar)
        }
        upcoming = later.sorted { $0.daysLeft < $1.daysLeft }

        let today = calendar.startOfDay(for: now)
        var days: [Day] = []
        for offset in 0..<7 {
            let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
            let count = offset == 0 ? waiting.count : later.filter { $0.daysLeft == offset }.count
            days.append(Day(id: offset, date: date, count: count))
        }
        week = days
    }

    /// Days past the due day; 0 when due today or never watered.
    static func daysLate(_ plant: GardenPlant, now: Date, calendar: Calendar = .current) -> Int {
        guard let last = plant.lastWatered else { return 0 }
        let since = -WateringSchedule.daysUntil(last, now: now, calendar: calendar)
        return max(since - WateringSchedule.clampDays(plant.waterEveryDays), 0)
    }

    /// Short status: "Not watered yet", "Water today", "1 day late", "Water in 4 days".
    static func status(_ plant: GardenPlant, now: Date, calendar: Calendar = .current) -> String {
        let late = daysLate(plant, now: now, calendar: calendar)
        if late > 0 { return late == 1 ? "1 day late" : "\(late) days late" }
        return WateringSchedule.label(lastWatered: plant.lastWatered, everyDays: plant.waterEveryDays, now: now, calendar: calendar)
    }

    /// How much of the watering interval is left: 1 = just watered, 0 = due (or never watered).
    static func remainingFraction(_ plant: GardenPlant, now: Date, calendar: Calendar = .current) -> Double {
        guard let last = plant.lastWatered else { return 0 }
        let since = Double(-WateringSchedule.daysUntil(last, now: now, calendar: calendar))
        let every = Double(WateringSchedule.clampDays(plant.waterEveryDays))
        return min(max(1 - since / every, 0), 1)
    }
}
