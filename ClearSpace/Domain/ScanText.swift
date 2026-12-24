import Foundation

/// Wording for scan progress and results. Pure and unit-tested, so the screens only ever show measured numbers.
enum ScanText {
    /// The photo pass is what can be counted; the comparison and video check after it have no percentage.
    static func progress(done: Int, total: Int) -> String {
        done >= total ? "Comparing photos, checking videos…" : "Checking \(done) of \(total) photos"
    }

    /// `scanned` photos were read; the rest could not be opened, usually because the copy is only in iCloud.
    static func checked(scanned: Int, total: Int) -> String {
        let main = scanned == 1 ? "1 photo compared" : "\(scanned) photos compared"
        let skipped = max(0, total - scanned)
        return skipped == 0 ? main : "\(main) · \(skipped) couldn't be opened here"
    }

    /// Size of a category. A size can be unknown when the original is only in iCloud.
    static func size(bytes: Int64, count: Int) -> String {
        if count == 0 { return "None found" }
        return bytes > 0 ? ByteFormat.string(bytes) : "Size unknown"
    }

    /// Deleted items still use storage until Photos empties Recently Deleted, so this says "moved", not "freed".
    static func moved(count: Int, bytes: Int64) -> String {
        let what = Plural.items(count)
        return bytes > 0 ? "\(what) (\(ByteFormat.string(bytes))) moved to Recently Deleted" : "\(what) moved to Recently Deleted"
    }
}

/// What happened after asking to delete.
enum DeleteOutcome {
    case deleted
    /// The user chose "Don't Allow" in the iOS dialog, or Photos refused. Nothing was removed.
    case notDeleted
    /// The free allowance is used up; the paywall is shown.
    case needsPro
}
