import CryptoKit
import Foundation
import UIKit

/// Remembers which file outside the app a library document came from, and updates that file after edits,
/// but only when the user has said yes for that document. The copy in the app is always saved first.
@MainActor
final class OriginalFiles {
    enum Consent: String, Codable { case ask, yes, no }

    enum Outcome: Equatable {
        case updated
        /// Someone changed the original after it was opened here, so it was left alone.
        case changedElsewhere
        /// Moved, deleted, read-only or offline.
        case unavailable
    }

    struct Link: Codable {
        var bookmark: Data
        var name: String
        var consent = Consent.ask
        /// What the original contained when it was last read or written here.
        var hash: String
        /// The document was edited in the app since it was linked.
        var edited = false
    }

    /// nil = remember only while the app runs.
    private let defaults: UserDefaults?
    private let key = "originalFiles"
    private var links: [String: Link]
    private var queue: Task<Void, Never>?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        links = defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Link].self, from: $0) } ?? [:]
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
        store()
    }

    func markEdited(_ document: URL) {
        guard let link = link(for: document), !link.edited else { return }
        links[document.lastPathComponent]?.edited = true
        store()
    }

    func moved(_ document: URL, to target: URL) {
        guard let link = links.removeValue(forKey: document.lastPathComponent) else { return }
        links[target.lastPathComponent] = link
        store()
    }

    /// Forgets the connection. The original itself is never deleted.
    func forget(_ document: URL) {
        guard links.removeValue(forKey: document.lastPathComponent) != nil else { return }
        store()
    }

    func forgetAll() {
        links = [:]
        store()
    }

    /// Writes the saved document over its original. nil = not linked, or not allowed by the user.
    func update(_ document: URL) async -> Outcome? {
        let previous = queue
        let job = Task { @MainActor () -> Outcome? in
            await previous?.value // one at a time, so an older version never lands last
            return await self.write(document)
        }
        queue = Task { _ = await job.value }
        return await job.value
    }

    private func write(_ document: URL) async -> Outcome? {
        guard let link = link(for: document), link.consent == .yes else { return nil }
        // Leaving the app right after an edit must not cut the write short.
        let background = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(background) }
        let result = await Task.detached(priority: .userInitiated) { Self.replace(link, with: document) }.value
        if let hash = result.hash { links[document.lastPathComponent]?.hash = hash }
        if let bookmark = result.bookmark { links[document.lastPathComponent]?.bookmark = bookmark }
        store()
        return result.outcome
    }

    private struct Result {
        var outcome: Outcome
        var hash: String?
        var bookmark: Data?
    }

    nonisolated private static func replace(_ link: Link, with document: URL) -> Result {
        var result = Result(outcome: .unavailable)
        var stale = false
        guard let data = try? Data(contentsOf: document),
              let original = try? URL(resolvingBookmarkData: link.bookmark, bookmarkDataIsStale: &stale) else { return result }
        let scoped = original.startAccessingSecurityScopedResource()
        defer { if scoped { original.stopAccessingSecurityScopedResource() } }
        var problem: NSError?
        NSFileCoordinator().coordinate(writingItemAt: original, options: [], error: &problem) { place in
            guard let current = try? Data(contentsOf: place) else { return }
            let newHash = hash(data), currentHash = hash(current)
            if currentHash == newHash {
                result.outcome = .updated
                result.hash = newHash
            } else if currentHash != link.hash {
                result.outcome = .changedElsewhere
            } else if (try? data.write(to: place, options: .atomic)) != nil || (try? data.write(to: place)) != nil {
                result.outcome = .updated
                result.hash = newHash
            }
        }
        if stale, result.outcome == .updated { result.bookmark = try? original.bookmarkData() }
        return result
    }

    nonisolated static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func store() {
        defaults?.set(try? JSONEncoder().encode(links), forKey: key)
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
