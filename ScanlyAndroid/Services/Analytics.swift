import Foundation

/// Analytics stub: writes events to the device log only. No network, no SDK.
/// Events used by the app: scan_complete, pdf_created, ocr_used,
/// paywall_view, subscribe_start, subscribe_success.
enum Analytics {
    static let tag = "ScanlyAnalytics"

    /// The line that is written for an event. Keys are sorted so the line is stable.
    static func line(event: String, params: [String: String] = [:]) -> String {
        let pairs: [String] = params.keys.sorted().map { key in "\(key)=\(params[key] ?? "")" }
        return "event=\(event) params={\(pairs.joined(separator: ", "))}"
    }

    static func log(_ event: String, _ params: [String: String] = [:]) {
        NSLog("%@", "\(tag): \(line(event: event, params: params))")
    }
}
