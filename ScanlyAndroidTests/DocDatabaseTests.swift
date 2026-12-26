import XCTest
@testable import ScanlyAndroid

/// The cases of the Android `DocDaoTest`, on the JSON-backed database.
final class DocDatabaseTests: XCTestCase {
    private var dao: DocDatabase!

    override func setUp() {
        super.setUp()
        dao = DocDatabase()
    }

    private func page(_ docId: Int64, _ path: String, _ position: Int) -> ScanPage {
        ScanPage(docId: docId, filePath: path, position: position, updatedAt: 1)
    }

    func testCreateDocWithPagesPersistsAndCounts() {
        let docId = dao.insertDoc(ScanDoc(name: "Invoice", createdAt: 1_000))
        dao.insertPages([page(docId, "/p1.jpg", 0), page(docId, "/p2.jpg", 1)])

        let docs = dao.docsWithMeta()
        XCTAssertEqual(docs.count, 1)
        XCTAssertEqual(docs.first?.pageCount, 2)
        XCTAssertEqual(docs.first?.previewPath, "/p1.jpg")
        XCTAssertEqual(dao.pagesFor(docId: docId).count, 2)
    }

    func testRenameUpdatesName() {
        let docId = dao.insertDoc(ScanDoc(name: "Old", createdAt: 1))
        dao.rename(docId: docId, name: "New")
        XCTAssertEqual(dao.doc(docId)?.name, "New")
    }

    func testFavoriteTogglesAndFiltersFavorites() {
        let docId = dao.insertDoc(ScanDoc(name: "Fav", createdAt: 1))
        XCTAssertTrue(dao.favoritesWithMeta().isEmpty)

        dao.setFavorite(docId: docId, favorite: true)
        XCTAssertEqual(dao.doc(docId)?.favorite, true)
        XCTAssertEqual(dao.favoritesWithMeta().count, 1)

        dao.setFavorite(docId: docId, favorite: false)
        XCTAssertEqual(dao.doc(docId)?.favorite, false)
        XCTAssertTrue(dao.favoritesWithMeta().isEmpty)
    }

    func testDeleteDocCascadesToPages() {
        let docId = dao.insertDoc(ScanDoc(name: "Doc", createdAt: 1))
        dao.insertPages([page(docId, "/p.jpg", 0)])
        XCTAssertEqual(dao.pagesFor(docId: docId).count, 1)

        dao.deleteDoc(docId: docId)

        XCTAssertNil(dao.doc(docId))
        XCTAssertTrue(dao.pagesFor(docId: docId).isEmpty)
        XCTAssertTrue(dao.docsWithMeta().isEmpty)
    }

    func testSearchMatchesByName() {
        dao.insertDoc(ScanDoc(name: "Tax Return 2026", createdAt: 2))
        dao.insertDoc(ScanDoc(name: "Grocery Receipt", createdAt: 1))

        XCTAssertEqual(dao.searchDocsWithMeta("Tax").count, 1)
        XCTAssertEqual(dao.searchDocsWithMeta("").count, 2)
        XCTAssertTrue(dao.searchDocsWithMeta("nonexistent").isEmpty)
    }

    func testMaxPositionReflectsInsertedPages() {
        let docId = dao.insertDoc(ScanDoc(name: "Doc", createdAt: 1))
        XCTAssertNil(dao.maxPosition(docId: docId))
        dao.insertPages([page(docId, "/a.jpg", 0), page(docId, "/b.jpg", 1)])
        XCTAssertEqual(dao.maxPosition(docId: docId), 1)
    }

    func testTouchPageUpdatesTimestamp() throws {
        let docId = dao.insertDoc(ScanDoc(name: "Doc", createdAt: 1))
        let ids = dao.insertPages([page(docId, "/a.jpg", 0)])
        let first = try XCTUnwrap(ids.first)
        dao.touchPage(pageId: first, updatedAt: 5_000)
        XCTAssertEqual(dao.page(first)?.updatedAt, 5_000)
    }

    // MARK: More than the Android tests

    func testNewestDocComesFirstAndPagesFollowPosition() {
        let old = dao.insertDoc(ScanDoc(name: "Old", createdAt: 10))
        let new = dao.insertDoc(ScanDoc(name: "New", createdAt: 20))
        dao.insertPages([page(old, "/2.jpg", 1), page(old, "/1.jpg", 0)])
        XCTAssertEqual(dao.allDocs().map { $0.id }, [new, old])
        XCTAssertEqual(dao.pagesFor(docId: old).map { $0.filePath }, ["/1.jpg", "/2.jpg"])
        XCTAssertEqual(dao.docsWithMeta().last?.previewPath, "/1.jpg")
        XCTAssertNil(dao.docsWithMeta().first?.previewPath)
    }

    func testDeletePageKeepsTheOthers() {
        let docId = dao.insertDoc(ScanDoc(name: "Doc", createdAt: 1))
        let ids = dao.insertPages([page(docId, "/a.jpg", 0), page(docId, "/b.jpg", 1)])
        dao.deletePage(pageId: ids[0])
        XCTAssertEqual(dao.pagesFor(docId: docId).map { $0.filePath }, ["/b.jpg"])
        XCTAssertNil(dao.page(ids[0]))
    }

    func testSearchWorksLikeSqliteLike() {
        dao.insertDoc(ScanDoc(name: "Tax Return 2026", createdAt: 1))
        XCTAssertEqual(dao.searchDocsWithMeta("tax return").count, 1, "ASCII letters ignore case")
        XCTAssertEqual(dao.searchDocsWithMeta("T_x").count, 1, "_ is one character")
        XCTAssertEqual(dao.searchDocsWithMeta("Tax%2026").count, 1, "% is any run")
        XCTAssertTrue(dao.searchDocsWithMeta("Tax_2026").isEmpty)
        XCTAssertTrue(DocDatabase.like("abc", pattern: "%"))
        XCTAssertTrue(DocDatabase.like("", pattern: "%%"))
        XCTAssertFalse(DocDatabase.like("abc", pattern: "abcd"))
        XCTAssertTrue(DocDatabase.like("aXbXc", pattern: "a%b%c"))
    }

    func testDatabaseFileIsReadAgain() {
        let file = TestSupport.tempDir().appendingPathComponent("scanly.json")
        let first = DocDatabase(fileURL: file)
        let docId = first.insertDoc(ScanDoc(name: "Kept", createdAt: 7, favorite: true))
        first.insertPages([page(docId, "docs/1/page.jpg", 0)])

        let second = DocDatabase(fileURL: file)
        XCTAssertEqual(second.doc(docId)?.name, "Kept")
        XCTAssertEqual(second.doc(docId)?.favorite, true)
        XCTAssertEqual(second.pagesFor(docId: docId).first?.filePath, "docs/1/page.jpg")
        let next = second.insertDoc(ScanDoc(name: "Next", createdAt: 8))
        XCTAssertNotEqual(next, docId, "ids go on counting after a restart")
    }

    func testStoredFieldNamesMatchTheAndroidColumns() throws {
        let doc = try JSONEncoder().encode(ScanDoc(id: 1, name: "A", createdAt: 2, favorite: true))
        let docText = String(decoding: doc, as: UTF8.self)
        XCTAssertTrue(docText.contains("\"created_at\""))
        XCTAssertTrue(docText.contains("\"favorite\""))
        let pageData = try JSONEncoder().encode(ScanPage(id: 1, docId: 1, filePath: "p", position: 0, updatedAt: 3))
        let pageText = String(decoding: pageData, as: UTF8.self)
        for column in ["doc_id", "file_path", "position", "updated_at"] {
            XCTAssertTrue(pageText.contains("\"\(column)\""), column)
        }
    }
}

/// The repository on real files (the Android `HomeViewModelSmokeTest` and the repository rules).
@MainActor
final class DocRepositoryTests: XCTestCase {
    private func makeRepo() -> DocRepository {
        DocRepository(db: DocDatabase(), store: TestSupport.store())
    }

    func testStartsEmpty() {
        let repo = makeRepo()
        XCTAssertTrue(repo.observeDocs(query: "").isEmpty)
        XCTAssertTrue(repo.favorites().isEmpty)
    }

    func testCreateDocCopiesPicturesAndCountsPages() {
        let repo = makeRepo()
        let docId = repo.createDoc(name: "Scan", images: SampleContent.scanPages())
        let pages = repo.pagesFor(docId)
        XCTAssertEqual(pages.count, 3)
        XCTAssertEqual(pages.map { $0.position }, [0, 1, 2])
        for page in pages {
            XCTAssertTrue(FileManager.default.fileExists(atPath: repo.fileURL(page).path))
            XCTAssertTrue(page.filePath.hasPrefix("docs/\(docId)/page_"))
            XCTAssertTrue(page.filePath.hasSuffix(".jpg"))
        }
        XCTAssertEqual(repo.observeDocs(query: "").first?.pageCount, 3)
        XCTAssertEqual(repo.observeDocs(query: "").first?.previewPath, pages.first?.filePath)
    }

    func testAddPagesGoesOnAfterTheLastPosition() {
        let repo = makeRepo()
        let docId = repo.createDoc(name: "Scan", images: SampleContent.importPages())
        repo.addPages(docId: docId, images: [SampleContent.invoicePage()])
        XCTAssertEqual(repo.pagesFor(docId).map { $0.position }, [0, 1, 2])
    }

    func testBytesThatAreNoPictureAreLeftOut() {
        let repo = makeRepo()
        let docId = repo.createDoc(name: "Scan", images: [Data("not a picture".utf8), SampleContent.invoicePage()])
        XCTAssertEqual(repo.pagesFor(docId).count, 1)
    }

    func testDeletePageRemovesItsFile() throws {
        let repo = makeRepo()
        let docId = repo.createDoc(name: "Scan", images: SampleContent.importPages())
        let first = try XCTUnwrap(repo.pagesFor(docId).first)
        let file = repo.fileURL(first)
        repo.deletePage(first.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(repo.pagesFor(docId).count, 1)
    }

    func testDeleteDocRemovesItsFolder() {
        let repo = makeRepo()
        let docId = repo.createDoc(name: "Scan", images: SampleContent.importPages())
        let dir = repo.store.docDir(docId)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        repo.deleteDoc(docId)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertNil(repo.doc(docId))
    }

    func testSearchTrimsTheQueryAndBlankShowsAll() {
        let repo = makeRepo()
        repo.createDoc(name: "Tax Return 2026", images: [])
        repo.createDoc(name: "Grocery Receipt", images: [])
        XCTAssertEqual(repo.observeDocs(query: "   ").count, 2)
        XCTAssertEqual(repo.observeDocs(query: "  Tax ").count, 1)
    }

    func testEveryChangeBumpsTheRevision() {
        let repo = makeRepo()
        let before = repo.revision
        let docId = repo.createDoc(name: "A", images: [])
        repo.rename(docId: docId, name: "B")
        repo.setFavorite(docId: docId, favorite: true)
        XCTAssertEqual(repo.revision, before + 3)
        XCTAssertEqual(repo.doc(docId)?.name, "B")
        XCTAssertEqual(repo.favorites().count, 1)
    }

    func testSampleDataIsThreeDocumentsNewestFirst() {
        let repo = makeRepo()
        SampleContent.fill(repo)
        let docs = repo.observeDocs(query: "")
        XCTAssertEqual(docs.map { $0.doc.name }, ["Invoice 1042", "Meeting notes", "Cafe receipt"])
        XCTAssertEqual(docs.map { $0.pageCount }, [1, 2, 1])
        XCTAssertEqual(repo.favorites().map { $0.doc.name }, ["Invoice 1042"])
    }

    func testWipeRemovesEverything() {
        let repo = makeRepo()
        let docId = repo.createDoc(name: "Scan", images: SampleContent.importPages())
        try? Data([1, 2, 3]).write(to: repo.store.signatureFile())
        _ = repo.store.exportDir()
        repo.store.wipe()
        XCTAssertGreaterThan(docId, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.store.root.appendingPathComponent("docs").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.store.cache.appendingPathComponent("exports").path))
        XCTAssertFalse(repo.store.hasSignature)
    }
}
