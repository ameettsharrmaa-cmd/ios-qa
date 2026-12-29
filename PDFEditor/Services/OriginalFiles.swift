import CryptoKit
import Foundation
import UIKit

/// Remembers which file outside the app a library document came from, and updates that file after edits,
/// but only when the user has said yes for that document. The copy in the app is always saved first.
@MainActor
final class OriginalFiles {
    enum Consent: String, Codable { case ask, yes, no }
    enum PasswordChange: String, Codable { case added, removed }

    enum Outcome: Equatable {
        case updated
        /// Someone changed the original after it was opened here, so it was left alone.
        case changedElsewhere
        /// Moved, deleted, read-only or offline.
        case unavailable
    }

    struct Link: Codable {
        /// Stays the same when the document is renamed.
        var id: UUID? = UUID()
        var bookmark: Data
        var name: String
        var consent = Consent.ask
        /// What the original contained when it was last read or written here.
        var hash: String
        /// The document was edited in the app since it was linked.
        var edited = false
        /// Saved changes the original doesn't have yet.
        var due: Bool? = false
        /// A password was added or removed here and the user hasn't agreed to that for the original yet.
        var passwordChange: PasswordChange?
    }

    /// nil = remember only while the app runs.
    private let defaults: UserDefaults?
    private let key = "originalFiles"
    private var links: [String: Link]
    private var queue: Task<Void, Never>?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        links = defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Link].self, from: $0) } ?? [:]
        for (name, link) in links where link.id == nil { links[name]?.id = UUID() }
    }

    /// Call while access to `original` is open. `contents` is what the file holds now.
    @discardableResult
    func link(_ document: URL, to original: URL, contents: Data) -> Bool {
        guard let bookmark = try? original.bookmarkData() else { return false }
        links[document.lastPathComponent] = Link(bookmark: bookmark, name: original.lastPathComponent,
                                                 hash: Self.hash(contents))
        store()
        return true
    }

    func link(for document: URL) -> Link? { links[document.lastPathComponent] }

    /// The library document that already stands for this original, so opening it again makes no second copy.
    /// Not when the two differ: then the user wants to see the original.
    func documentName(for original: URL, contents: Data) -> String? {
        let hash = Self.hash(contents), path = original.resolvingSymlinksInPath().path
        return links.first { _, link in
            guard link.hash == hash, link.consent == .yes || !link.edited else { return false }
            var stale = false
            let known = try? URL(resolvingBookmarkData: link.bookmark, bookmarkDataIsStale: &stale)
            return known?.resolvingSymlinksInPath().path == path
        }?.key
    }

    /// The user still has to say whether the original may be changed.
    func needsAnswer(_ document: URL) -> Bool {
        guard let link = link(for: document) else { return false }
        return link.consent == .ask && link.edited
    }

    func setConsent(_ consent: Consent, for document: URL) {
        links[document.lastPathComponent]?.consent = consent
        if consent == .yes { links[document.lastPathComponent]?.passwordChange = nil }
        store()
    }

    /// After a password was added or removed: an earlier yes doesn't cover that, so the user is asked again.
    func passwordChanged(_ document: URL, _ change: PasswordChange) {
        guard let link = link(for: document) else { return }
        if link.consent == .yes { links[document.lastPathComponent]?.consent = .ask }
        links[document.lastPathComponent]?.passwordChange = change
        store()
    }

    func markEdited(_ document: URL) {
        guard let link = link(for: document), !link.edited || link.due != true else { return }
        links[document.lastPathComponent]?.edited = true
        links[document.lastPathComponent]?.due = true
        store()
    }

    /// An earlier update was missed or failed and may be sent now.
    func updateDue(_ document: URL) -> Bool {
        guard let link = link(for: document) else { return false }
        return link.consent == .yes && link.due == true
    }

    func moved(_ document: URL, to target: URL) {
        guard let link = links.removeValue(forKey: document.lastPathComponent) else { return }
        links[target.lastPathComponent] = link
        store()
    }

    /// Forgets the connection. The original itself is never deleted.
    func forget(_ document: URL) {
        guard let link = links.removeValue(forKey: document.lastPathComponent) else { return }
        try? FileManager.default.removeItem(at: Self.journal(of: link))
        store()
    }

    func forgetAll() {
        links = [:]
        store()
    }

    /// Writes the saved document over its original. nil = not linked, or not allowed by the user.
    func update(_ document: URL) async -> Outcome? {
        guard let id = link(for: document)?.id else { return nil }
        let previous = queue, folder = document.deletingLastPathComponent()
        let job = Task { @MainActor () -> Outcome? in
            await previous?.value // one at a time, so an older version never lands last
            return await self.write(id, in: folder)
        }
        queue = Task { _ = await job.value }
        return await job.value
    }

    /// The link is looked up by its id each time: the document can be renamed while this waits.
    private func write(_ id: UUID, in folder: URL) async -> Outcome? {
        guard let (name, link) = links.first(where: { $0.value.id == id }), link.consent == .yes else { return nil }
        // Read before anything waits, so a later password or rename can't change what is sent.
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name), options: .mappedIfSafe) else { return .unavailable }
        links[name]?.due = false // an edit during the write sets it again
        let coordinator = NSFileCoordinator()
        // Leaving the app right after an edit must not cut the write short. When iOS gives no more time, stop waiting.
        let background = BackgroundTime { coordinator.cancel() }
        defer { background.end() }
        let result = await Task.detached(priority: .userInitiated) { Self.replace(link, with: data, coordinator) }.value
        guard let current = links.first(where: { $0.value.id == id })?.key else { return result.outcome }
        if let hash = result.hash { links[current]?.hash = hash }
        if let bookmark = result.bookmark { links[current]?.bookmark = bookmark }
        if result.outcome == .unavailable { links[current]?.due = true }
        store()
        return result.outcome
    }

    private struct Result {
        var outcome: Outcome
        var hash: String?
        var bookmark: Data?
    }

    nonisolated private static func replace(_ link: Link, with data: Data, _ coordinator: NSFileCoordinator) -> Result {
        var result = Result(outcome: .unavailable)
        var stale = false
        guard let original = try? URL(resolvingBookmarkData: link.bookmark, bookmarkDataIsStale: &stale) else { return result }
        let scoped = original.startAccessingSecurityScopedResource()
        defer { if scoped { original.stopAccessingSecurityScopedResource() } }
        var problem: NSError?
        coordinator.coordinate(writingItemAt: original, options: [], error: &problem) { place in
            guard let current = try? Data(contentsOf: place) else { return }
            let newHash = hash(data), currentHash = hash(current), journal = Self.journal(of: link)
            if currentHash == newHash {
                result.outcome = .updated
                result.hash = newHash
                try? FileManager.default.removeItem(at: journal)
            } else if currentHash != link.hash, !isCutShort(current, journal: journal) {
                result.outcome = .changedElsewhere
            } else if (try? data.write(to: place, options: .atomic)) != nil {
                result.outcome = .updated
                result.hash = newHash
                try? FileManager.default.removeItem(at: journal)
            } else if writeInPlace(data, to: place, current: current, journal: journal) {
                result.outcome = .updated
                result.hash = newHash
            }
        }
        if stale, result.outcome == .updated { result.bookmark = try? original.bookmarkData() }
        return result
    }

    // MARK: Folders that don't allow a safe (atomic) write

    /// What is being written into an original, kept until that has worked.
    nonisolated static func journal(of link: Link) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OriginalUpdate-\(link.id?.uuidString ?? "").pdf")
    }

    /// The original holds only the start of our own earlier write: the app was stopped in the middle of it.
    nonisolated static func isCutShort(_ current: Data, journal: URL) -> Bool {
        guard let written = try? Data(contentsOf: journal), current.count < written.count else { return false }
        return written.prefix(current.count) == current
    }

    /// Overwrites the file itself. Without room for the journal the original isn't touched, and a write that
    /// fails is taken back.
    nonisolated static func writeInPlace(_ data: Data, to place: URL, current: Data, journal: URL) -> Bool {
        guard (try? data.write(to: journal, options: [.atomic, .completeFileProtectionUnlessOpen])) != nil else { return false }
        if (try? data.write(to: place)) == nil {
            // If even this fails, the journal stays and the next update repairs the file.
            if (try? current.write(to: place)) != nil { try? FileManager.default.removeItem(at: journal) }
            return false
        }
        try? FileManager.default.removeItem(at: journal)
        return true
    }

    nonisolated static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func store() {
        defaults?.set(try? JSONEncoder().encode(links), forKey: key)
    }
}

/// Asks iOS for time to finish after the app is left. Ends itself when that time is up.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(onExpiry: @escaping () -> Void) {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            onExpiry()
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

extension URL {
    /// True for files inside the app's own Documents folder, as seen from the Files app.
    var isInAppDocuments: Bool {
        let home = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return resolvingSymlinksInPath().path.hasPrefix(home.resolvingSymlinksInPath().path + "/")
    }

    /// A copy another app handed over with "Open in". Only the app's own Inbox counts.
    var isInboxCopy: Bool {
        isInAppDocuments && resolvingSymlinksInPath().deletingLastPathComponent().lastPathComponent == "Inbox"
    }
}
