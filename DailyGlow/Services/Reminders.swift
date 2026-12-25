import Foundation
import UserNotifications
import LocalAuthentication

/// Daily local reminder (no server, no push service).
enum Reminders {
    static let id = "daily-glow-reminder"

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func schedule(hour: Int, minute: Int) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let content = UNMutableNotificationContent()
        content.title = "Time to glow ✨"
        content.body = "Take one minute to write what you're grateful for today."
        content.sound = .default
        var when = DateComponents()
        when.hour = hour
        when.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    static func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}

/// Settings stored in UserDefaults (declared in PrivacyInfo.xcprivacy, reason CA92.1).
@MainActor
final class AppSettings: ObservableObject {
    @Published var reminderOn: Bool { didSet { defaults.set(reminderOn, forKey: "reminderOn") } }
    /// Only the hour and minute count, and only those are stored: a date would shift when the user travels.
    @Published var reminderTime: Date {
        didSet { defaults.set(Self.minutes(reminderTime), forKey: "reminderMinutes") }
    }
    @Published var lockOn: Bool { didSet { defaults.set(lockOn, forKey: "lockOn") } }

    /// Notifications are switched off for this app in iPhone Settings.
    @Published var reminderRefused = false

    private let defaults: UserDefaults

    private static func minutes(_ time: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return (c.hour ?? 21) * 60 + (c.minute ?? 0)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if ProcessInfo.processInfo.arguments.contains("-resetData") {
            for key in ["reminderOn", "reminderTime", "reminderMinutes", "lockOn"] { defaults.removeObject(forKey: key) }
        }
        reminderOn = defaults.bool(forKey: "reminderOn")
        // The first version stored a full date.
        let old = (defaults.object(forKey: "reminderTime") as? Date).map { Self.minutes($0) }
        let minutes = defaults.object(forKey: "reminderMinutes") as? Int ?? old ?? 21 * 60
        reminderTime = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        lockOn = defaults.bool(forKey: "lockOn")
        #if DEBUG
        // UI-test switch: a simulator without a passcode can't switch the lock on. Not compiled into Release builds.
        if ProcessInfo.processInfo.arguments.contains("-lockOn") { lockOn = true }
        #endif
    }

    func applyReminder() async {
        guard reminderOn else { Reminders.cancel(); return }
        guard await Reminders.requestPermission() else {
            reminderOn = false
            reminderRefused = true
            return
        }
        let c = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        await Reminders.schedule(hour: c.hour ?? 21, minute: c.minute ?? 0)
    }
}

enum AppLock {
    enum Result { case done, refused, noPasscode }

    static func authenticate(reason: String) async -> Result {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return error?.code == LAError.Code.passcodeNotSet.rawValue ? .noPasscode : .refused
        }
        let passed = (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        return passed ? .done : .refused
    }
}
