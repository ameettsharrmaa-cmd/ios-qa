import XCTest
@testable import ScanlyAndroid

/// The small rules behind the redesigned screens: the texts of a document row, the count lines,
/// and which document Home shows as "Last scan".
final class RedesignModelTests: XCTestCase {

    private func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    private func millis(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Int64 {
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        let date = calendar().date(from: parts) ?? Date(timeIntervalSince1970: 0)
        return Int64(date.timeIntervalSince1970 * 1000)
    }

    func testPagesFilesAndStarredTexts() {
        XCTAssertEqual(ScanFormat.pagesText(0), "0 pages")
        XCTAssertEqual(ScanFormat.pagesText(1), "1 page")
        XCTAssertEqual(ScanFormat.pagesText(2), "2 pages")
        XCTAssertEqual(ScanFormat.filesText(0), "0 files on this iPhone")
        XCTAssertEqual(ScanFormat.filesText(1), "1 file on this iPhone")
        XCTAssertEqual(ScanFormat.filesText(5), "5 files on this iPhone")
        XCTAssertEqual(ScanFormat.starredText(0), "0 starred documents")
        XCTAssertEqual(ScanFormat.starredText(1), "1 starred document")
        XCTAssertEqual(ScanFormat.starredText(2), "2 starred documents")
    }

    func testRowDateSaysTodayYesterdayOrTheDay() {
        let cal = calendar()
        let now = Date(timeIntervalSince1970: Double(millis(2026, 12, 27, 18, 0)) / 1000)
        XCTAssertEqual(ScanFormat.rowDate(millis: millis(2026, 12, 27, 10, 24), now: now, calendar: cal), "Today, 10:24")
        XCTAssertEqual(ScanFormat.rowDate(millis: millis(2026, 12, 27, 0, 0), now: now, calendar: cal), "Today, 00:00")
        XCTAssertEqual(ScanFormat.rowDate(millis: millis(2026, 12, 26, 23, 59), now: now, calendar: cal), "Yesterday")
        let older = ScanFormat.rowDate(millis: millis(2026, 12, 21, 9, 0), now: now, calendar: cal)
        XCTAssertTrue(older.contains("21"), older)
        XCTAssertFalse(older.contains("2026"), "a day of this year has no year: \(older)")
        let lastYear = ScanFormat.rowDate(millis: millis(2025, 12, 25, 9, 0), now: now, calendar: cal)
        XCTAssertTrue(lastYear.contains("2025"), lastYear)
        XCTAssertTrue(lastYear.contains("25"), lastYear)
    }

    func testRowMetaJoinsPagesAndDate() {
        let now = Date()
        let meta = ScanFormat.rowMeta(pageCount: 1, createdAt: Int64(now.timeIntervalSince1970 * 1000), now: now)
        XCTAssertTrue(meta.hasPrefix("1 page · Today, "), meta)
        let two = ScanFormat.rowMeta(pageCount: 2, createdAt: Int64(now.timeIntervalSince1970 * 1000), now: now)
        XCTAssertTrue(two.hasPrefix("2 pages · "), two)
    }

    /// "Last scan" is the document that was changed last, not simply the newest one.
    func testLastUpdatedDocument() {
        let db = DocDatabase()
        XCTAssertNil(db.lastUpdatedWithMeta(), "no documents, no Last scan")

        let old = db.insertDoc(ScanDoc(name: "Old", createdAt: 1_000))
        let new = db.insertDoc(ScanDoc(name: "New", createdAt: 5_000))
        XCTAssertEqual(db.lastUpdatedWithMeta()?.doc.id, new, "without pages the newest document")

        // A page added to the old document later makes it the last one that changed.
        let pageIds = db.insertPages([ScanPage(docId: old, filePath: "docs/1/a.jpg", position: 0, updatedAt: 9_000)])
        let last = db.lastUpdatedWithMeta()
        XCTAssertEqual(last?.doc.id, old)
        XCTAssertEqual(last?.pageCount, 1)
        XCTAssertEqual(last?.previewPath, "docs/1/a.jpg")

        // A page of the new document is edited (filter, rotate, signature) after that.
        let newPages = db.insertPages([ScanPage(docId: new, filePath: "docs/2/a.jpg", position: 0, updatedAt: 6_000)])
        XCTAssertEqual(db.lastUpdatedWithMeta()?.doc.id, old)
        db.touchPage(pageId: newPages[0], updatedAt: 12_000)
        XCTAssertEqual(db.lastUpdatedWithMeta()?.doc.id, new)

        // Equal times: the newer document.
        db.touchPage(pageId: pageIds[0], updatedAt: 12_000)
        XCTAssertEqual(db.lastUpdatedWithMeta()?.doc.id, new)

        db.deleteDoc(docId: new)
        XCTAssertEqual(db.lastUpdatedWithMeta()?.doc.id, old)
        db.deleteDoc(docId: old)
        XCTAssertNil(db.lastUpdatedWithMeta())
    }

    @MainActor
    func testRepositoryCountsEveryDocumentWhateverTheSearch() {
        let repo = DocRepository(db: DocDatabase(), store: TestSupport.store())
        XCTAssertEqual(repo.docCount(), 0)
        XCTAssertNil(repo.lastUpdated())
        repo.createDoc(name: "Invoice", images: [])
        repo.createDoc(name: "Notes", images: [])
        XCTAssertEqual(repo.docCount(), 2)
        XCTAssertEqual(repo.observeDocs(query: "inv").count, 1)
        XCTAssertEqual(repo.docCount(), 2, "the count line does not follow the search")
        XCTAssertNotNil(repo.lastUpdated())
    }
}
