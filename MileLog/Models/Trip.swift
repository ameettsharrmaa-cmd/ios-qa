import Foundation

enum Purpose: String, Codable, CaseIterable, Identifiable {
    case business, medical, charity, personal
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .business: return "briefcase.fill"
        case .medical: return "cross.case.fill"
        case .charity: return "heart.fill"
        case .personal: return "house.fill"
        }
    }
}

extension Calendar {
    /// IRS dates are Gregorian, whatever calendar the iPhone shows. Uses the time zone the iPhone is in now.
    static var here: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }
}

extension FormatStyle where Self == Date.FormatStyle {
    /// Month and year names that match `Calendar.here`.
    static var gregorian: Date.FormatStyle {
        var s = Date.FormatStyle()
        s.calendar = .here
        return s
    }
}

/// A calendar day as text ("2026-06-30"), independent of time zones. Pure and unit-tested.
enum DayKey {
    static func make(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04ld-%02ld-%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Noon of that day in the calendar's time zone.
    static func date(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

struct Trip: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var purpose: Purpose = .business
    var from = ""
    var to = ""
    /// One-way distance. `totalMiles` doubles it for a round trip.
    var miles: Double = 0
    var roundTrip = false
    var notes = ""
    var tracked = false
    /// The day of the trip where it happened. It stays the same when the user travels, and with it the rate and
    /// the tax year. Missing in trips saved by the first version.
    var dayKey: String?

    var totalMiles: Double { roundTrip ? miles * 2 : miles }

    /// A moment on the trip's own calendar day. Use this, not `date`, for days, months, years and rates.
    func day(_ calendar: Calendar = .here) -> Date {
        guard let dayKey, dayKey != DayKey.make(date, calendar: calendar) else { return date }
        return DayKey.date(dayKey, calendar: calendar) ?? date
    }

    func year(_ calendar: Calendar = .here) -> Int { calendar.component(.year, from: day(calendar)) }

    mutating func setDay(_ newDate: Date, calendar: Calendar = .here) {
        date = newDate
        dayKey = DayKey.make(newDate, calendar: calendar)
    }
}

/// IRS standard mileage rates, in dollars per mile. The rate depends on the trip's date:
/// in 2026 the IRS raised rates mid-year (Announcement 2026-11), effective July 1.
enum MileageRates {
    struct Period {
        let year, month: Int
        let business, medical, charity: Double
    }

    static let periods = [
        Period(year: 2025, month: 1, business: 0.70, medical: 0.21, charity: 0.14),
        Period(year: 2026, month: 1, business: 0.725, medical: 0.205, charity: 0.14),
        Period(year: 2026, month: 7, business: 0.76, medical: 0.235, charity: 0.14),
    ]
    /// Last calendar year these rates were published for.
    static let lastKnownYear = 2026

    /// Nil when the app has no published rate for that date, so it never guesses a deduction.
    static func rate(_ purpose: Purpose, on date: Date, calendar: Calendar = .here) -> Double? {
        if purpose == .personal { return 0 }
        let c = calendar.dateComponents([.year, .month], from: date)
        guard let y = c.year, let m = c.month, y <= lastKnownYear,
              let p = periods.last(where: { ($0.year, $0.month) <= (y, m) }) else { return nil }
        switch purpose {
        case .business: return p.business
        case .medical: return p.medical
        case .charity: return p.charity
        case .personal: return 0
        }
    }

    static func value(of trip: Trip, calendar: Calendar = .here) -> Double? {
        rate(trip.purpose, on: trip.day(calendar), calendar: calendar).map { $0 * trip.totalMiles }
    }
}

struct YearSummary {
    var miles: [Purpose: Double] = [:]
    var value = 0.0
    var tripsWithoutRate = 0

    init(trips: [Trip], year: Int, calendar: Calendar = .here) {
        for t in trips where t.year(calendar) == year {
            miles[t.purpose, default: 0] += t.totalMiles
            if let v = MileageRates.value(of: t, calendar: calendar) { value += v } else { tripsWithoutRate += 1 }
        }
    }
}

enum CSVExport {
    static func escape(_ raw: String) -> String {
        // A leading = + - @ would be run as a formula by spreadsheet apps.
        let risky = raw.first.map { "=+-@".contains($0) } ?? false
        let safe = risky ? "'" + raw : raw
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func make(_ trips: [Trip], calendar: Calendar = .here) -> String {
        let posix = Locale(identifier: "en_US_POSIX")
        let f = DateFormatter()
        f.locale = posix
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        var rows = ["Date,Purpose,From,To,Round trip,Miles,Rate,Value,Notes"]
        for t in trips.sorted(by: { $0.day(calendar) < $1.day(calendar) }) {
            let day = t.day(calendar)
            let rate = MileageRates.rate(t.purpose, on: day, calendar: calendar)
            let rateText = rate.map { String(format: "%.3f", locale: posix, $0) } ?? ""
            let valueText = rate.map { String(format: "%.2f", locale: posix, $0 * t.totalMiles) } ?? ""
            let cells: [String] = [
                f.string(from: day), t.purpose.title, escape(t.from), escape(t.to),
                // Two decimals, so miles times rate gives the value next to it.
                t.roundTrip ? "Yes" : "No", String(format: "%.2f", locale: posix, t.totalMiles),
                rateText, valueText, escape(t.notes),
            ]
            rows.append(cells.joined(separator: ","))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }
}

/// Adds up GPS points into miles, ignoring inaccurate points, jitter and impossible jumps.
struct DistanceMeter {
    struct Point {
        let lat, lon, accuracy: Double
        let time: Date
    }

    private(set) var meters = 0.0
    private var last: Point?

    init() {}

    var miles: Double { meters / 1609.344 }

    mutating func add(_ p: Point) {
        guard p.accuracy >= 0, p.accuracy <= 50 else { return }
        guard let l = last else { last = p; return }
        let seconds = p.time.timeIntervalSince(l.time)
        guard seconds > 0 else { return }
        let d = Self.distance(l, p)
        // Standing still: keep the old anchor so slow movement still adds up.
        guard d >= 15 else { return }
        // Faster than ~200 mph is a GPS glitch: ignore the point and keep the last good one.
        guard d / seconds <= 90 else { return }
        meters += d
        last = p
    }

    /// Great-circle distance in metres.
    static func distance(_ a: Point, _ b: Point) -> Double {
        let r = Double.pi / 180
        let dLat = (b.lat - a.lat) * r
        let dLon = (b.lon - a.lon) * r
        let s1 = sin(dLat / 2), s2 = sin(dLon / 2)
        let h = s1 * s1 + cos(a.lat * r) * cos(b.lat * r) * s2 * s2
        return 2 * 6_371_000 * asin(min(1, h.squareRoot()))
    }
}
