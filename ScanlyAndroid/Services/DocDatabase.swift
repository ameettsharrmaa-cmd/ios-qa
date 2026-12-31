import Foundation

/// The `docs` and `pages` tables with the same reads and writes as the Android DAO.
/// Kept in memory and written to one JSON file after every change (no file = memory only, for tests).
final class DocDatabase {
    private struct Snapshot: Codable {
        var docs: [ScanDoc] = []
        var pages: [ScanPage] = []
        var nextDocId: Int64 = 1
        var nextPageId: Int64 = 1
    }

    private var data = Snapshot()
    private let fileURL: URL?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        guard let fileURL, let bytes = try? Data(contentsOf: fileURL) else { return }
        if let saved = try? JSONDecoder().decode(Snapshot.self, from: bytes) {
            data = saved
        } else {
            // A file that can't be read is kept aside, never silently overwritten by the next save.
            let aside = fileURL.appendingPathExtension("damaged")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.copyItem(at: fileURL, to: aside)
        }
    }

    private func persist() {
        guard let fileURL else { return }
        guard let bytes = try? JSONEncoder().encode(data) else { return }
        try? bytes.write(to: fileURL, options: [.atomic])
    }

    // MARK: Writes

    @discardableResult
    func insertDoc(_ doc: ScanDoc) -> Int64 {
        var row = doc
        row.id = data.nextDocId
        data.nextDocId += 1
        data.docs.append(row)
        persist()
        return row.id
    }

    @discardableResult
    func insertPages(_ pages: [ScanPage]) -> [Int64] {
        var ids: [Int64] = []
        for page in pages {
            var row = page
            row.id = data.nextPageId
            data.nextPageId += 1
            data.pages.append(row)
            ids.append(row.id)
        }
        persist()
        return ids
    }

    func rename(docId: Int64, name: String) {
        guard let index = data.docs.firstIndex(where: { $0.id == docId }) else { return }
        data.docs[index].name = name
        persist()
    }

    func setFavorite(docId: Int64, favorite: Bool) {
        guard let index = data.docs.firstIndex(where: { $0.id == docId }) else { return }
        data.docs[index].favorite = favorite
        persist()
    }

    /// Deletes the doc and, like the foreign key with ON DELETE CASCADE, its pages.
    func deleteDoc(docId: Int64) {
        data.docs.removeAll { $0.id == docId }
        data.pages.removeAll { $0.docId == docId }
        persist()
    }

    func deletePage(pageId: Int64) {
        data.pages.removeAll { $0.id == pageId }
        persist()
    }

    func touchPage(pageId: Int64, updatedAt: Int64) {
        guard let index = data.pages.firstIndex(where: { $0.id == pageId }) else { return }
        data.pages[index].updatedAt = updatedAt
        persist()
    }

    // MARK: Reads

    /// ORDER BY created_at DESC; rows with the same time keep the newest id first.
    func allDocs() -> [ScanDoc] {
        data.docs.sorted { a, b in
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return a.id > b.id
        }
    }

    private func withMeta(_ doc: ScanDoc) -> DocWithMeta {
        let pages = pagesFor(docId: doc.id)
        return DocWithMeta(doc: doc, pageCount: pages.count, previewPath: pages.first?.filePath)
    }

    func docsWithMeta() -> [DocWithMeta] {
        allDocs().map { withMeta($0) }
    }

    /// WHERE name LIKE '%' || query || '%'
    func searchDocsWithMeta(_ query: String) -> [DocWithMeta] {
        let pattern = "%" + query + "%"
        return allDocs().filter { DocDatabase.like($0.name, pattern: pattern) }.map { withMeta($0) }
    }

    func favoritesWithMeta() -> [DocWithMeta] {
        allDocs().filter { $0.favorite }.map { withMeta($0) }
    }

    /// The document that was changed last: the newest of its creation time and its pages' update times.
    /// Equal times: the newer document.
    func lastUpdatedWithMeta() -> DocWithMeta? {
        var best: ScanDoc?
        var bestTime: Int64 = Int64.min
        // Newest first, so with equal times the first one found stays.
        for doc in allDocs() {
            var time: Int64 = doc.createdAt
            for page in data.pages where page.docId == doc.id {
                if page.updatedAt > time { time = page.updatedAt }
            }
            if best == nil || time > bestTime {
                best = doc
                bestTime = time
            }
        }
        guard let best else { return nil }
        return withMeta(best)
    }

    func doc(_ docId: Int64) -> ScanDoc? {
        data.docs.first { $0.id == docId }
    }

    /// ORDER BY position
    func pagesFor(docId: Int64) -> [ScanPage] {
        let rows = data.pages.filter { $0.docId == docId }
        return rows.sorted { a, b in
            if a.position != b.position { return a.position < b.position }
            return a.id < b.id
        }
    }

    func page(_ pageId: Int64) -> ScanPage? {
        data.pages.first { $0.id == pageId }
    }

    func maxPosition(docId: Int64) -> Int? {
        data.pages.filter { $0.docId == docId }.map { $0.position }.max()
    }

    // MARK: LIKE

    private static func folded(_ text: String) -> [UInt32] {
        text.unicodeScalars.map { scalar -> UInt32 in
            let value: UInt32 = scalar.value
            if value >= 65 && value <= 90 { return value + 32 }
            return value
        }
    }

    /// SQLite's LIKE: `%` is any run of characters, `_` is one character, ASCII letters ignore case.
    static func like(_ text: String, pattern: String) -> Bool {
        let t: [UInt32] = folded(text)
        let p: [UInt32] = folded(pattern)
        let percent: UInt32 = 37
        let underscore: UInt32 = 95
        var ti = 0
        var pi = 0
        var star = -1
        var mark = 0
        while ti < t.count {
            if pi < p.count && p[pi] != percent && (p[pi] == underscore || p[pi] == t[ti]) {
                ti += 1
                pi += 1
            } else if pi < p.count && p[pi] == percent {
                star = pi
                mark = ti
                pi += 1
            } else if star >= 0 {
                pi = star + 1
                mark += 1
                ti = mark
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == percent { pi += 1 }
        return pi == p.count
    }
}
