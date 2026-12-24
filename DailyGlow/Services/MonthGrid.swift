import Foundation

/// Calendar layout for the journal and the home week strip. Pure and unit-tested.
enum MonthGrid {
    /// Weeks of the month holding `date`, padded with nil so every week has seven cells.
    static func weeks(containing date: Date, calendar: Calendar = .current) -> [[Date?]] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let count = calendar.range(of: .day, in: .month, for: date)?.count else { return [] }
        let first = month.start
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: lead)
        for offset in 0..<count {
            let day = calendar.date(byAdding: .day, value: offset, to: first)
            cells.append(day.map { calendar.startOfDay(for: $0) })
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<($0 + 7)]) }
    }

    /// Weekday letters in the order of the user's calendar.
    static func weekdaySymbols(calendar: Calendar = .current) -> [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        guard symbols.count == 7, shift > 0 else { return symbols }
        return Array(symbols[shift...]) + Array(symbols[..<shift])
    }

    /// The seven days that end today, oldest first.
    static func lastSevenDays(today: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: today)
        return (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }
    }

    static func startOfMonth(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
    }
}
