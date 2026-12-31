import Foundation
import SwiftUI

/// Persistent "recent files" history, a small JSON list in UserDefaults (the Android RecentFilesStore).
/// Keyed by path, so opening a file again moves it to the top.
final class RecentFilesStore {
    static let key = "recent_files.items"
    static let limit = 30

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Records (or moves to the top) a file the user just opened.
    func record(url: URL, name: String, format: DocFormat, now: Int64) {
        let path = AppPaths.relativePath(of: url)
        let current = all().filter { $0.path != path }
        let updated = [RecentFile(path: path, name: name, format: format, lastOpened: now)] + current
        save(Array(updated.prefix(RecentFilesStore.limit)))
    }

    func all() -> [RecentFile] {
        guard let raw = defaults.string(forKey: RecentFilesStore.key), let data = raw.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var out: [RecentFile] = []
        for item in list {
            guard let path = item["uri"] as? String, let name = item["name"] as? String else { continue }
            let format = DocFormat(rawValue: (item["format"] as? String) ?? "") ?? .unknown
            let opened: Int64 = (item["lastOpened"] as? NSNumber)?.int64Value ?? 0
            out.append(RecentFile(path: path, name: name, format: format, lastOpened: opened))
        }
        return out
    }

    func remove(url: URL) {
        let path = AppPaths.relativePath(of: url)
        save(all().filter { $0.path != path })
    }

    func clear() {
        defaults.removeObject(forKey: RecentFilesStore.key)
    }

    private func save(_ list: [RecentFile]) {
        var items: [[String: Any]] = []
        for file in list {
            items.append(["uri": file.path, "name": file.name, "format": file.format.rawValue,
                          "lastOpened": NSNumber(value: file.lastOpened)])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: items), let text = String(data: data, encoding: .utf8) else { return }
        defaults.set(text, forKey: RecentFilesStore.key)
    }
}

/// Persistent page bookmarks per document (the Android BookmarkStore).
final class BookmarkStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static let prefix = "bm_"

    private func key(_ url: URL) -> String {
        BookmarkStore.prefix + AppPaths.relativePath(of: url)
    }

    func get(_ url: URL) -> Set<Int> {
        let list = defaults.stringArray(forKey: key(url)) ?? []
        return Set(list.compactMap { Int($0) })
    }

    @discardableResult
    func toggle(_ url: URL, page: Int) -> Set<Int> {
        var current = get(url)
        if current.contains(page) { current.remove(page) } else { current.insert(page) }
        defaults.set(current.map { String($0) }.sorted(), forKey: key(url))
        return current
    }
}

/// Single source of truth for whether the user has Premium (the Android `Subscription` object).
/// `ProStore` keeps it true to what Apple says.
@MainActor
final class Subscription: ObservableObject {
    static let shared = Subscription()

    static let key = "subscription.subscribed"
    /// The plans were shown after the first start.
    static let introKey = "subscription.introShown"

    /// While false nothing is gated. Only tests switch it off.
    var paywallOn = true

    @Published private(set) var isSubscribed: Bool

    private init() {
        isSubscribed = Subscription.stored()
    }

    private static func stored() -> Bool {
        #if DEBUG
        // Screen tests of everything but the paywall. Not in the App Store build.
        if ProcessInfo.processInfo.arguments.contains("-forcePro"), !ProcessInfo.processInfo.arguments.contains("-noPro") { return true }
        #endif
        return UserDefaults.standard.bool(forKey: key)
    }

    func setSubscribed(_ value: Bool) {
        isSubscribed = value
        UserDefaults.standard.set(value, forKey: Subscription.key)
    }

    func reload() {
        isSubscribed = Subscription.stored()
    }

    /// Whether Premium features may be used: true if the paywall is off, or the user has a plan.
    static func entitled(paywallEnabled: Bool, subscribed: Bool) -> Bool {
        !paywallEnabled || subscribed
    }

    func entitled() -> Bool {
        Subscription.entitled(paywallEnabled: paywallOn, subscribed: isSubscribed)
    }

    /// True once: after the first start, for someone without a plan.
    func takeIntro(defaults: UserDefaults = .standard) -> Bool {
        if entitled() || defaults.bool(forKey: Subscription.introKey) { return false }
        defaults.set(true, forKey: Subscription.introKey)
        return true
    }
}

/// Runs heavy work off the main thread.
enum Background {
    static func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
