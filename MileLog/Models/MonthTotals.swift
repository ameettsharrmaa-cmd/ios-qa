import Foundation

/// Miles and value of one calendar month, added up from saved trips.
struct MonthTotal: Identifiable, Equatable {
    /// First moment of the month.
    let start: Date
    var miles = 0.0
    var value = 0.0
    var trips = 0
    var tripsWithoutRate = 0
    var id: Date { start }
}

enum MonthTotals {
    /// All twelve months of `year`, January first.
    static func year(_ year: Int, trips: [Trip], calendar: Calendar = .here) -> [MonthTotal] {
        let starts = (1...12).compactMap { calendar.date(from: DateComponents(year: year, month: $0, day: 1)) }
        return fill(starts, trips: trips, calendar: calendar)
    }

    /// The last `count` months, oldest first, ending with the month of `now`.
    static func recent(_ count: Int, now: Date = Date(), trips: [Trip], calendar: Calendar = .here) -> [MonthTotal] {
        let current = monthStart(now, calendar)
        let starts = (0..<max(count, 0)).reversed().compactMap { calendar.date(byAdding: .month, value: -$0, to: current) }
        return fill(starts, trips: trips, calendar: calendar)
    }

    static func month(of now: Date = Date(), trips: [Trip], calendar: Calendar = .here) -> MonthTotal {
        recent(1, now: now, trips: trips, calendar: calendar).first ?? MonthTotal(start: now)
    }

    static func monthStart(_ date: Date, _ calendar: Calendar) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private static func fill(_ starts: [Date], trips: [Trip], calendar: Calendar) -> [MonthTotal] {
        var totals: [Date: MonthTotal] = [:]
        for s in starts {
            let key = monthStart(s, calendar)
            totals[key] = MonthTotal(start: key)
        }
        for t in trips {
            let key = monthStart(t.day(calendar), calendar)
            guard var total = totals[key] else { continue }
            total.miles += t.totalMiles
            total.trips += 1
            if let v = MileageRates.value(of: t, calendar: calendar) { total.value += v } else { total.tripsWithoutRate += 1 }
            totals[key] = total
        }
        return totals.values.sorted { $0.start < $1.start }
    }
}

/// Trips of one month, newest first, for the trip list.
struct TripMonth: Identifiable {
    let start: Date
    let trips: [Trip]
    var id: Date { start }
    var miles: Double { trips.reduce(0) { $0 + $1.totalMiles } }

    static func group(_ trips: [Trip], calendar: Calendar = .here) -> [TripMonth] {
        let byMonth = Dictionary(grouping: trips) { MonthTotals.monthStart($0.day(calendar), calendar) }
        return byMonth.map { TripMonth(start: $0.key, trips: $0.value.sorted { $0.day(calendar) > $1.day(calendar) }) }
            .sorted { $0.start > $1.start }
    }
}
