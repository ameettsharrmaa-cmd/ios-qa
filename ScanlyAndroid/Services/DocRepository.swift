import Foundation

/// Documents and pages for the screens. Every change bumps `revision`, so views that read from here refresh.
@MainActor
final class DocRepository: ObservableObject {
    @Published private(set) var revision = 0

    let db: DocDatabase
    let store: ImageStore

    init(db: DocDatabase, store: ImageStore) {
        self.db = db
        self.store = store
    }

    static func live() -> DocRepository {
        let store = ImageStore()
        if LaunchSetup.resetData { store.wipe() }
        let repo = DocRepository(db: DocDatabase(fileURL: store.databaseFile), store: store)
        if LaunchSetup.sampleData && repo.db.allDocs().isEmpty { SampleContent.fill(repo) }
        if LaunchSetup.realDocs && repo.db.allDocs().isEmpty { RealDocsImport.run(into: repo) }
        return repo
    }

    private func changed() {
        revision += 1
    }

    // MARK: Reads

    func observeDocs(query: String) -> [DocWithMeta] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? db.docsWithMeta() : db.searchDocsWithMeta(trimmed)
    }

    func favorites() -> [DocWithMeta] { db.favoritesWithMeta() }

    /// How many documents there are, whatever the search field holds.
    func docCount() -> Int { db.allDocs().count }

    /// Home's "Last scan": the document that was changed last, or nil when there is none.
    func lastUpdated() -> DocWithMeta? { db.lastUpdatedWithMeta() }

    func doc(_ docId: Int64) -> ScanDoc? { db.doc(docId) }

    func pagesFor(_ docId: Int64) -> [ScanPage] { db.pagesFor(docId: docId) }

    func page(_ pageId: Int64) -> ScanPage? { db.page(pageId) }

    func fileURL(_ page: ScanPage) -> URL { store.url(for: page.filePath) }

    // MARK: Writes

    /// Copies the pictures into app storage and creates a doc with one page per picture.
    @discardableResult
    func createDoc(name: String, images: [Data], createdAt: Int64? = nil) -> Int64 {
        let docId = db.insertDoc(ScanDoc(name: name, createdAt: createdAt ?? ScanFormat.nowMillis()))
        insertPages(docId: docId, images: images, startPosition: 0)
        changed()
        return docId
    }

    /// What "Import images" and the scanner do with their pictures: a new document named "Scan <date>"
    /// (or `name`), one page per picture, and the `scan_complete` event.
    @discardableResult
    func createDocFromPictures(_ images: [Data], source: String, name: String? = nil, createdAt: Int64? = nil) -> Int64 {
        let docId = createDoc(name: name ?? ScanFormat.newDocName(), images: images, createdAt: createdAt)
        Analytics.log("scan_complete", ["pages": "\(images.count)", "source": source])
        return docId
    }

    func addPages(docId: Int64, images: [Data]) {
        let start: Int = (db.maxPosition(docId: docId) ?? -1) + 1
        insertPages(docId: docId, images: images, startPosition: start)
        changed()
    }

    private func insertPages(docId: Int64, images: [Data], startPosition: Int) {
        let now = ScanFormat.nowMillis()
        var rows: [ScanPage] = []
        for data in images {
            let path = store.newPagePath(docId)
            guard store.writePage(data, to: path) else { continue }
            rows.append(ScanPage(docId: docId, filePath: path, position: startPosition + rows.count, updatedAt: now))
        }
        db.insertPages(rows)
    }

    func rename(docId: Int64, name: String) {
        db.rename(docId: docId, name: name)
        changed()
    }

    func setFavorite(docId: Int64, favorite: Bool) {
        db.setFavorite(docId: docId, favorite: favorite)
        changed()
    }

    func deleteDoc(_ docId: Int64) {
        db.deleteDoc(docId: docId)
        store.deleteDocDir(docId)
        changed()
    }

    func deletePage(_ pageId: Int64) {
        if let page = db.page(pageId) {
            try? FileManager.default.removeItem(at: store.url(for: page.filePath))
            ImageFilters.removeBase(store.url(for: page.filePath))
        }
        db.deletePage(pageId: pageId)
        changed()
    }

    /// Bumps a page's updated_at so pictures are loaded again after the file was changed in place.
    func touchPage(_ pageId: Int64) {
        db.touchPage(pageId: pageId, updatedAt: ScanFormat.nowMillis())
        changed()
    }
}
