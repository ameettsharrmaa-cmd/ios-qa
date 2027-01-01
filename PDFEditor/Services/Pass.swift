import Foundation

/// The 7-Day Pass: paid once, does not renew. Pure, tested.
enum Pass {
    static let days = 7

    /// When the passes bought on these dates end. One bought while another runs is added to it.
    static func end(boughtOn dates: [Date]) -> Date? {
        dates.sorted().reduce(nil) { end, date in
            max(end ?? date, date).addingTimeInterval(86_400 * Double(days))
        }
    }
}
