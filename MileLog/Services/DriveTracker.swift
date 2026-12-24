import Foundation
import CoreLocation

/// Measures one drive at a time, started and stopped by the user. Needs only "While Using"
/// permission: the location background mode keeps it running with the screen locked.
@MainActor
final class DriveTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Draft: Codable {
        var start: Date
        var miles: Double
        /// The calendar day where the drive started. Missing in drafts of the first version.
        var dayKey: String?
    }

    /// Why a drive can't be measured.
    enum Problem {
        case denied, imprecise, lost

        var title: String {
            switch self {
            case .denied: return "Location access needed"
            case .imprecise: return "Turn on Precise Location"
            case .lost: return "Miles are not being counted"
            }
        }

        var message: String {
            switch self {
            case .denied: return "Allow location in Settings to measure drives, or add trips by hand."
            case .imprecise: return "Without it the miles can't be measured. In Settings, tap Location, then turn on Precise Location. You can also add trips by hand."
            case .lost: return "Location or Precise Location was turned off during this drive. Turn it on again in Settings, or end the drive and correct the miles."
            }
        }
    }

    @Published private(set) var isTracking = false
    @Published private(set) var miles = 0.0
    @Published private(set) var startedAt: Date?
    @Published var problem: Problem?
    /// A drive that was cut off because the app was closed while tracking.
    @Published private(set) var interrupted: Draft?

    private let manager = CLLocationManager()
    private var meter = DistanceMeter()
    private var waitingForPermission = false
    private var startDay: String?
    private let defaults = UserDefaults.standard
    private static let key = "activeDrive"

    override init() {
        super.init()
        if ProcessInfo.processInfo.arguments.contains("-resetData") { defaults.removeObject(forKey: Self.key) }
        if let data = defaults.data(forKey: Self.key) { interrupted = try? JSONDecoder().decode(Draft.self, from: data) }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 10
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        guard !isTracking else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            waitingForPermission = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            begin()
        default:
            problem = .denied
        }
    }

    private func begin() {
        waitingForPermission = false
        // Points are kilometres off then, and the drive would end with 0 miles.
        guard manager.accuracyAuthorization == .fullAccuracy else {
            problem = .imprecise
            return
        }
        meter = DistanceMeter()
        miles = 0
        let now = Date()
        startedAt = now
        startDay = DayKey.make(now, calendar: .here)
        isTracking = true
        saveDraft()
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    /// Ends the drive and returns a trip for the user to review before saving.
    func stop() -> Trip {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        let trip = Trip(date: startedAt ?? Date(), miles: Self.rounded(miles), tracked: true, dayKey: startDay)
        isTracking = false
        startedAt = nil
        return trip
    }

    func recoverInterrupted() -> Trip? {
        interrupted.map { Trip(date: $0.start, miles: Self.rounded($0.miles), tracked: true, dayKey: $0.dayKey) }
    }

    /// Call once the drive is saved or thrown away.
    func clearDraft() {
        defaults.removeObject(forKey: Self.key)
        interrupted = nil
    }

    private static func rounded(_ m: Double) -> Double { (m * 10).rounded() / 10 }

    private func saveDraft() {
        guard let startedAt,
              let data = try? JSONEncoder().encode(Draft(start: startedAt, miles: miles, dayKey: startDay)) else { return }
        defaults.set(data, forKey: Self.key)
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let points = locations.map {
            DistanceMeter.Point(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude,
                                accuracy: $0.horizontalAccuracy, time: $0.timestamp)
        }
        Task { @MainActor in
            guard self.isTracking, let start = self.startedAt else { return }
            // iOS can deliver a cached point from before the drive started.
            for p in points where p.time >= start.addingTimeInterval(-5) { self.meter.add(p) }
            self.miles = self.meter.miles
            self.saveDraft()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let status = m.authorizationStatus
        let allowed = status == .authorizedWhenInUse || status == .authorizedAlways
        let precise = m.accuracyAuthorization == .fullAccuracy
        Task { @MainActor in
            if self.isTracking {
                if allowed && precise {
                    if self.problem == .lost { self.problem = nil }
                    self.manager.startUpdatingLocation() // goes on after access was given back
                } else {
                    self.problem = .lost
                }
                return
            }
            guard self.waitingForPermission, status != .notDetermined else { return }
            if allowed {
                self.begin()
            } else {
                self.waitingForPermission = false
                self.problem = .denied
            }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        // Other errors, such as no signal in a tunnel, pass by themselves.
        guard (error as? CLError)?.code == .denied else { return }
        Task { @MainActor in
            if self.isTracking { self.problem = .lost }
        }
    }
}
