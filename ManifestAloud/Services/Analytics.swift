import Foundation

struct AnalyticsEvent: Equatable {
    let name: String
    let parameters: [String: String]
}

/// Where events go. Nothing implements this in the app yet: no analytics SDK is included.
protocol AnalyticsSink: AnyObject {
    func send(_ event: AnalyticsEvent)
}

/// The same events as the original app, kept in memory only. Observe-only: logging can never
/// change what the app does. Give it a `sink` to send them somewhere.
@MainActor
final class Analytics {
    static let shared = Analytics()

    /// Guards the once-only "first entry" event.
    static let firstEntryFlagKey = "analytics_first_entry_saved"

    weak var sink: AnalyticsSink?
    private(set) var recent: [AnalyticsEvent] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Sent once, on the very first saved entry of any type.
    func logFirstEntrySaved() {
        if defaults.bool(forKey: Analytics.firstEntryFlagKey) { return }
        defaults.set(true, forKey: Analytics.firstEntryFlagKey)
        log("tutorial_complete")
    }

    func logRecordingSaved(durationMs: Int) {
        log("recording_saved", ["duration_ms": "\(durationMs)"])
    }

    func logWrittenSaved() {
        log("written_saved")
    }

    func logDumpSaved() {
        log("dump_saved")
    }

    func logDictationCompleted() {
        log("dictation_completed")
    }

    /// A suggested affirmation was opened to read.
    func logAffirmationRead(topic: String) {
        log("affirmation_read", ["topic": topic])
    }

    /// Looped playback was turned on for a voice affirmation.
    func logLoopStarted() {
        log("loop_started")
    }

    private func log(_ name: String, _ parameters: [String: String] = [:]) {
        let event = AnalyticsEvent(name: name, parameters: parameters)
        recent.append(event)
        if recent.count > 50 { recent.removeFirst(recent.count - 50) }
        sink?.send(event)
    }
}
