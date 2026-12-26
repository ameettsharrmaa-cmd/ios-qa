import Foundation

/// Small formatting helpers shared across screens.
enum Format {
    /// Milliseconds as `m:ss` (or `h:mm:ss` past an hour).
    static func duration(_ millis: Int) -> String {
        let seconds: Double = Double(millis) / 1000
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        let ss = s < 10 ? "0\(s)" : "\(s)"
        if h > 0 {
            let mm = m < 10 ? "0\(m)" : "\(m)"
            return "\(h):\(mm):\(ss)"
        }
        return "\(m):\(ss)"
    }

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// An epoch-millis timestamp as a short date, e.g. `Jun 2, 2026`.
    static func date(_ epochMillis: Int, calendar: Calendar = .current) -> String {
        let moment = Date(timeIntervalSince1970: Double(epochMillis) / 1000)
        let parts = calendar.dateComponents([.year, .month, .day], from: moment)
        let month = months[max(0, min(11, (parts.month ?? 1) - 1))]
        return "\(month) \(parts.day ?? 1), \(parts.year ?? 1970)"
    }

    /// Human-readable byte size, e.g. `1.4 MB`.
    static func bytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let units = ["KB", "MB", "GB"]
        var value = Double(bytes) / 1024
        var unit = 0
        while value >= 1024 && unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        let number = value >= 10 ? String(format: "%.0f", value) : String(format: "%.1f", value)
        return "\(number) \(units[unit])"
    }

    static func nowMillis() -> Int {
        Int(Date().timeIntervalSince1970 * 1000)
    }
}
