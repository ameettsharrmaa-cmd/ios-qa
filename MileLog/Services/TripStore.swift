import Foundation

@MainActor
final class TripStore: ObservableObject {
    @Published private(set) var trips: [Trip] = []
    /// Set when a save fails, so the user is told instead of silently losing a tax record.
    @Published var saveFailed = false

    static let freeTripsPerMonth = 20
    private let fileURL: URL
    /// The trips are there but the iPhone won't open the file at the moment. It must not be written over.
    private var blocked = false

    init(fileURL: URL? = nil) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? dir.appendingPathComponent("trips.json")
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetData") { try? FileManager.default.removeItem(at: self.fileURL) }
        load()
        if args.contains("-sampleData") && trips.isEmpty { seedSamples() }
    }

    private func load() {
        blocked = false
        if let data = try? Data(contentsOf: fileURL) {
            if let list = try? JSONDecoder().decode([Trip].self, from: data) {
                // Trips of the first version have no day of their own yet: keep the day they show now.
                trips = list.map { Self.withDay($0) }.sorted { $0.date > $1.date }
                if list.contains(where: { $0.dayKey == nil }) { _ = write() }
            } else {
                // Keep a copy of a file we couldn't read before anything overwrites it.
                // The size in the name avoids a new copy per launch, and an earlier copy is never replaced.
                let backup = fileURL.appendingPathExtension("unreadable-\(data.count)")
                try? FileManager.default.copyItem(at: fileURL, to: backup)
            }
        } else {
            blocked = FileManager.default.fileExists(atPath: fileURL.path)
        }
    }

    /// Tries the file again and puts the trips added since then with the old ones.
    private func openAgain() -> Bool {
        let new = trips
        load()
        guard !blocked else { return false }
        let ids = Set(new.map(\.id))
        trips = (new + trips.filter { !ids.contains($0.id) }).sorted { $0.date > $1.date }
        return true
    }

    private static func withDay(_ trip: Trip) -> Trip {
        var t = trip
        if t.dayKey == nil { t.setDay(t.date) }
        return t
    }

    /// Trips in the month of `now`.
    func tripsThisMonth(now: Date = Date(), calendar: Calendar = .here) -> Int {
        trips.filter { calendar.isDate($0.day(calendar), equalTo: now, toGranularity: .month) }.count
    }

    /// The free trips count per month of the trip, not per month of typing it in.
    func canAdd(isPro: Bool, on day: Date = Date()) -> Bool { isPro || tripsThisMonth(now: day) < Self.freeTripsPerMonth }

    /// Returns false when the trip could not be written; the list is then unchanged.
    @discardableResult
    func save(_ trip: Trip) -> Bool {
        let old = trips
        let t = Self.withDay(trip)
        if let i = trips.firstIndex(where: { $0.id == t.id }) { trips[i] = t } else { trips.append(t) }
        trips.sort { $0.date > $1.date }
        return keepIfWritten(old)
    }

    @discardableResult
    func delete(_ trip: Trip) -> Bool {
        let old = trips
        trips.removeAll { $0.id == trip.id }
        return keepIfWritten(old)
    }

    private func keepIfWritten(_ old: [Trip]) -> Bool {
        if write() { return true }
        trips = old
        saveFailed = true
        return false
    }

    private func write() -> Bool {
        if blocked && !openAgain() { return false }
        do {
            let data = try JSONEncoder().encode(trips)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    /// Example trips for QA and screenshots only.
    private func seedSamples() {
        let samples: [(Int, Purpose, String, String, Double, Bool)] = [
            (0, .business, "Home office", "Client meeting, Downtown", 12.4, true),
            (1, .business, "Warehouse", "Job site", 23.8, false),
            (2, .medical, "Home", "City Clinic", 6.1, true),
            (4, .charity, "Home", "Food bank", 8.0, true),
            (5, .personal, "Home", "Airport", 18.5, false),
        ]
        for s in samples {
            let date = Calendar.current.date(byAdding: .day, value: -s.0, to: Date()) ?? Date()
            trips.append(Self.withDay(Trip(date: date, purpose: s.1, from: s.2, to: s.3, miles: s.4, roundTrip: s.5)))
        }
        _ = write()
    }
}
