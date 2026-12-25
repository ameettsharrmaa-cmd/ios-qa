import PDFKit
import UIKit
import XCTest
@testable import EarPages

final class ReadingTests: XCTestCase {
    private func sentences(_ text: String) -> [String] {
        let ns = text as NSString
        return SentenceSplitter.ranges(in: text).map { ns.substring(with: $0) }
    }

    // MARK: Sentences

    func testSentencesAndParagraphs() {
        XCTAssertEqual(sentences("Hello there. How are you?\nChapter Two\nFine!  "),
                       ["Hello there.", "How are you?", "Chapter Two", "Fine!"])
        XCTAssertEqual(sentences(""), [])
        XCTAssertEqual(sentences("One.\n* * *\nTwo."), ["One.", "Two."])
    }

    func testAbbreviationsDoNotEndSentences() {
        XCTAssertEqual(sentences("Dr. Moor met J. Hale. They spoke."), ["Dr. Moor met J. Hale.", "They spoke."])
        XCTAssertTrue(SentenceSplitter.endsWithAbbreviation("We saw Mrs."))
        XCTAssertFalse(SentenceSplitter.endsWithAbbreviation("It was only I."))
        XCTAssertFalse(SentenceSplitter.endsWithAbbreviation("The end."))
    }

    func testLongRunsAreCutAtSpacesWithoutLosingText() {
        let text = String(repeating: "lorem 😀 ", count: 200)
        let ranges = SentenceSplitter.ranges(in: text)
        XCTAssertGreaterThan(ranges.count, 3)
        XCTAssertTrue(ranges.allSatisfy { $0.length <= SentenceSplitter.maxLength })
        let words = sentences(text).joined(separator: " ").split(separator: " ").count
        XCTAssertEqual(words, 400)
    }

    func testSentenceIndexAtOffset() {
        let ranges = [NSRange(location: 0, length: 5), NSRange(location: 6, length: 5), NSRange(location: 20, length: 5)]
        XCTAssertEqual(SentenceSplitter.index(at: 0, in: ranges), 0)
        XCTAssertEqual(SentenceSplitter.index(at: 6, in: ranges), 1)
        XCTAssertEqual(SentenceSplitter.index(at: 19, in: ranges), 1)
        XCTAssertEqual(SentenceSplitter.index(at: 999, in: ranges), 2)
        XCTAssertEqual(SentenceSplitter.index(at: 3, in: []), 0)
    }

    // MARK: Progress

    private let chapters = [
        EPChapter(title: "A", file: "a", length: 100), EPChapter(title: "B", file: "b", length: 300)
    ]

    func testProgressFractionsAndLabels() {
        XCTAssertEqual(ReadingProgress.fraction(chapters, EPPosition()), 0)
        XCTAssertEqual(ReadingProgress.fraction(chapters, EPPosition(chapter: 1, offset: 100)), 0.5)
        XCTAssertEqual(ReadingProgress.fraction(chapters, EPPosition(chapter: 9, offset: 0)), 1)
        XCTAssertEqual(ReadingProgress.fraction([], EPPosition(chapter: 1, offset: 5)), 0)
        XCTAssertEqual(ReadingProgress.label(chapters, EPPosition()), "New")
        XCTAssertEqual(ReadingProgress.label(chapters, EPPosition(chapter: 0, offset: 1)), "1%")
        XCTAssertEqual(ReadingProgress.label(chapters, EPPosition(chapter: 1, offset: 299)), "99%")
        XCTAssertEqual(ReadingProgress.label(chapters, EPPosition(chapter: 1, offset: 300)), "Finished")
    }

    func testPositionFromFractionIsTheInverse() {
        XCTAssertEqual(ReadingProgress.position(chapters, atFraction: 0), EPPosition())
        XCTAssertEqual(ReadingProgress.position(chapters, atFraction: 0.5), EPPosition(chapter: 1, offset: 100))
        XCTAssertEqual(ReadingProgress.position(chapters, atFraction: 2), ReadingProgress.end(chapters))
        XCTAssertEqual(ReadingProgress.clamp(chapters, EPPosition(chapter: 0, offset: 500)), EPPosition(chapter: 0, offset: 100))
    }

    func testFreeLimitIgnoresTheWelcomeText() {
        var books = [EPBook(title: "Welcome", kind: .welcome), EPBook(title: "1", kind: .pdf), EPBook(title: "2", kind: .epub)]
        XCTAssertTrue(LibraryLogic.canAdd(books, isPro: false))
        books.append(EPBook(title: "3", kind: .text))
        XCTAssertFalse(LibraryLogic.canAdd(books, isPro: false))
        XCTAssertTrue(LibraryLogic.canAdd(books, isPro: true))
    }

    // MARK: Speed

    func testSpeedCurveOffersOnlyWhatTheVoiceReaches() throws {
        let curve = try XCTUnwrap(SpeedCurve(durations: [0.1: 20, 0.3: 14, 0.5: 10, 0.7: 5, 0.9: 4, 1.0: 4]))
        XCTAssertTrue(curve.isMeasured)
        XCTAssertEqual(curve.fastest, 2.5, accuracy: 0.001)
        XCTAssertEqual(curve.available, [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5])
        XCTAssertEqual(curve.rate(for: 1), 0.5, accuracy: 0.001)
        XCTAssertEqual(curve.rate(for: 1.5), 0.6, accuracy: 0.001)
        XCTAssertEqual(curve.rate(for: 3), 0.9, accuracy: 0.001)
        XCTAssertEqual(curve.nearest(3), 2.5)
        XCTAssertNil(SpeedCurve(durations: [0.7: 5]))
        XCTAssertEqual(SpeedCurve.estimate.fastest, 2)
        XCTAssertEqual(SpeedCurve.label(1), "1×")
        XCTAssertEqual(SpeedCurve.label(1.25), "1.25×")
    }

    // MARK: Text files and PDFs

    func testChapterHeadings() {
        for line in ["Chapter 4", "CHAPTER IV. The Storm", "Part Two: Home", "Prologue"] {
            XCTAssertTrue(TextBook.isChapterHeading(line), line)
        }
        for line in ["Part one of the plan was simple.", "Book a table", "Chapters", "Introduction to the sea"] {
            XCTAssertFalse(TextBook.isChapterHeading(line), line)
        }
    }

    func testPlainTextBecomesChapters() throws {
        let directory = try LibraryStore.makeStagingDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let text = """
        A story about the sea, told in two rather short chapters.

        Chapter 1

        The boat went out in the morning and the harbor
        stayed behind it, small and grey and very quiet.

        Chapter 2

        The boat came home in the evening with the lights
        on, and everybody on the harbor wall was waving.
        """
        let draft = try BookImporter.build(text: text, title: "Sea", kind: .text, into: directory)
        XCTAssertEqual(draft.chapters.map(\.title), ["Sea", "Chapter 1", "Chapter 2"])
        let second = LibraryStore.readChapter(directory.appendingPathComponent(draft.chapters[1].file))
        XCTAssertEqual(second, "Chapter 1\nThe boat went out in the morning and the harbor stayed behind it, small and grey and very quiet.")
        XCTAssertEqual(draft.language, "en")
    }

    func testPDFPageTextJoinsLines() {
        let page = "12\nThe lamp had been dark for eleven win-\nters when Ines came to paint the door.\nIt was blue.\nThe gull waited on the third step for her.\n"
        XCTAssertEqual(PDFPageText.clean(page),
                       "The lamp had been dark for eleven winters when Ines came to paint the door. It was blue.\nThe gull waited on the third step for her.")
        XCTAssertTrue(PDFPageText.isPageNumber("- 7 -"))
        XCTAssertFalse(PDFPageText.isPageNumber("Page"))
    }

    func testPDFImportAndScanDetection() throws {
        let box = CGRect(x: 0, y: 0, width: 612, height: 792)
        func file(_ name: String, _ draw: (UIGraphicsPDFRendererContext) -> Void) throws -> URL {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
            try UIGraphicsPDFRenderer(bounds: box).pdfData(actions: draw).write(to: url)
            return url
        }
        let style: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 18)]
        let textPDF = try file("text.pdf") { context in
            for page in 1...12 {
                context.beginPage()
                ("Words on sheet number \(page)." as NSString).draw(at: CGPoint(x: 60, y: 60), withAttributes: style)
            }
        }
        let first = try LibraryStore.makeStagingDirectory()
        let draft = try BookImporter.build(file: textPDF, into: first, progress: { _ in })
        XCTAssertEqual(draft.chapters.map(\.title), ["Pages 1–10", "Pages 11–12"])
        XCTAssertEqual(draft.scanPages, 0)
        XCTAssertTrue(draft.hasCover)

        let scanPDF = try file("scan.pdf") { context in
            context.beginPage()
            UIColor.gray.setFill()
            context.fill(CGRect(x: 100, y: 100, width: 200, height: 200))
        }
        let second = try LibraryStore.makeStagingDirectory()
        let scan = try BookImporter.build(file: scanPDF, into: second, progress: { _ in })
        XCTAssertTrue(scan.chapters.isEmpty)
        XCTAssertEqual(scan.scanPages, 1)
        let kept = second.appendingPathComponent(BookImporter.scanFile).path
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept))
        for url in [textPDF, scanPDF, first, second] { try? FileManager.default.removeItem(at: url) }
    }

    func testFileKinds() {
        let zip = Data([0x50, 0x4B, 0x03, 0x04])
        XCTAssertEqual(BookImporter.kind(head: Data("%PDF-1.7".utf8), fileExtension: "txt"), .pdf)
        XCTAssertEqual(BookImporter.kind(head: Data("{\\rtf1".utf8), fileExtension: "rtf"), .rtf)
        XCTAssertEqual(BookImporter.kind(head: zip, fileExtension: "epub"), .epub)
        XCTAssertNil(BookImporter.kind(head: zip, fileExtension: "docx"))
        XCTAssertEqual(BookImporter.kind(head: Data("Hello".utf8), fileExtension: "TXT"), .text)
        XCTAssertFalse(BookImporter.isUsefulTitle("Microsoft Word - draft3.doc"))
        XCTAssertTrue(BookImporter.isUsefulTitle("Salt and Light"))
    }

    // MARK: Library

    @MainActor
    func testLibrarySavesAndReloads() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = LibraryStore(directory: base, arguments: ["-sampleData"])
        XCTAssertEqual(store.books.count, 3)
        let lamp = try XCTUnwrap(store.books.first { $0.title.contains("Lamp") })
        XCTAssertEqual(lamp.chapters.map(\.title), ["Chapter One", "Chapter Two", "Chapter Three"])
        XCTAssertEqual(lamp.bookmarks.count, 2)
        XCTAssertEqual(LibraryLogic.continueBook(store.books)?.id, lamp.id)
        store.savePosition(lamp.id, EPPosition(chapter: 2, offset: 10))
        store.saveNow()

        let again = LibraryStore(directory: base, arguments: [])
        XCTAssertEqual(again.book(lamp.id)?.position, EPPosition(chapter: 2, offset: 10))
        again.delete(lamp.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: again.folder(lamp.id).path))
        XCTAssertEqual(LibraryStore(directory: base, arguments: []).books.count, 2)
    }

    @MainActor
    func testFirstRunHasOnlyTheWelcomeText() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = LibraryStore(directory: base, arguments: [])
        XCTAssertEqual(store.books.map(\.kind), [.welcome])
        store.delete(store.books[0].id)
        XCTAssertTrue(LibraryStore(directory: base, arguments: []).books.isEmpty, "Doesn't come back once deleted")
    }

    /// Makes every write of library.json fail, as on a full iPhone.
    private func blockLibraryFile(in base: URL) throws {
        let file = base.appendingPathComponent("library.json")
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file.appendingPathComponent("x"), withIntermediateDirectories: true)
    }

    @MainActor
    func testABookThatCannotBeSavedIsNotAdded() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = LibraryStore(directory: base, arguments: [])
        try blockLibraryFile(in: base)
        let staging = try LibraryStore.makeStagingDirectory()
        let draft = try BookImporter.build(text: "One sentence. Another one.", title: "New", kind: .text, into: staging)
        XCTAssertThrowsError(try store.add(draft))
        XCTAssertEqual(store.books.map(\.kind), [.welcome])
        let folders = try FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent("Books").path)
        XCTAssertEqual(folders, store.books.map(\.id.uuidString), "No files are left behind")

        XCTAssertFalse(store.saveNow())
        XCTAssertNotNil(store.problem)
        store.problem = nil
        XCTAssertFalse(store.saveNow())
        XCTAssertNil(store.problem, "Told once, not with every sentence")
    }

    @MainActor
    func testAFailedScanSaveKeepsTheScan() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = LibraryStore(directory: base, arguments: [])
        let staging = try LibraryStore.makeStagingDirectory()
        try Data("pdf".utf8).write(to: staging.appendingPathComponent(BookImporter.scanFile))
        var draft = EPDraft(directory: staging, title: "Scan", kind: .pdf)
        draft.scanPages = 1
        let book = try store.add(draft)

        let pages = try LibraryStore.makeStagingDirectory()
        defer { try? FileManager.default.removeItem(at: pages) }
        let writer = ChapterWriter(directory: pages, prefix: "s")
        try writer.begin("A")
        try writer.append("New page.")
        let result = ScanResult(directory: pages, chapters: try writer.finish(), position: EPPosition(), bookmarks: [], language: nil)
        try blockLibraryFile(in: base)
        XCTAssertThrowsError(try store.finishScan(book.id, with: result))
        XCTAssertEqual(store.book(book.id)?.scanPages, 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: store.folder(book.id).path)
        XCTAssertEqual(files, [BookImporter.scanFile])
    }

    @MainActor
    func testADamagedLibraryIsCopiedAndAnUnreadableOneIsNeverOverwritten() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try Data("damaged".utf8).write(to: base.appendingPathComponent("library.json"))
        let store = LibraryStore(directory: base, arguments: [])
        XCTAssertNotNil(store.problem)
        XCTAssertTrue(store.saveNow())
        let copy = base.appendingPathComponent("library-damaged.json")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "damaged")

        try blockLibraryFile(in: base)
        let unreadable = LibraryStore(directory: base, arguments: [])
        XCTAssertNotNil(unreadable.problem)
        XCTAssertFalse(unreadable.saveNow())
        // Readable again when the app comes back.
        try FileManager.default.removeItem(at: base.appendingPathComponent("library.json"))
        try Data("[]".utf8).write(to: base.appendingPathComponent("library.json"))
        unreadable.retryLoading()
        XCTAssertNil(unreadable.problem)
        XCTAssertTrue(unreadable.saveNow())
    }

    func testOnlyReadPagesCountAsReady() throws {
        let folder = try LibraryStore.makeStagingDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = ScanReader.cacheDirectory(in: folder)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        for name in ["p0.txt", "p1.failed"] { try Data().write(to: cache.appendingPathComponent(name)) }
        XCTAssertEqual(ScanReader.pagesReady(in: folder), 1)
    }

    @MainActor
    func testOpeningAFinishedBookKeepsItFinished() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = LibraryStore(directory: base, arguments: ["-sampleData"])
        let id = try XCTUnwrap(store.books.first { $0.isFinished }?.id)
        let player = ListenPlayer()
        player.attach(library: store, meter: SpeedMeter())
        player.open(id, autoplay: false)
        for _ in 0..<100 where !player.isReady { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(player.isReady)
        XCTAssertEqual(store.book(id)?.isFinished, true)
        player.seek(toSentence: 1)
        XCTAssertEqual(store.book(id)?.isFinished, false, "Moving in the book starts it again")
        player.close()
    }

    func testScanRelocatesBookmarksByTheirWords() throws {
        let directory = try LibraryStore.makeStagingDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = ChapterWriter(directory: directory)
        try writer.begin("A")
        try writer.append("New page.")
        try writer.begin("B")
        try writer.append("Old words. The marked line.")
        let chapters = try writer.finish()
        let places = [ScanReader.Place(snippet: "", fraction: 0), ScanReader.Place(snippet: "The marked line.", fraction: 0.1),
                      ScanReader.Place(snippet: "Gone", fraction: 1)]
        let found = ScanReader.locate(places, in: chapters, directory: directory)
        XCTAssertEqual(found, [EPPosition(), EPPosition(chapter: 1, offset: 11), ReadingProgress.end(chapters)])
    }

    func testVoiceGroupsPutTheOwnLanguageFirst() {
        func voice(_ name: String, _ code: String, novelty: Bool = false) -> EPVoice {
            EPVoice(id: name, name: name, language: code, languageName: code, edition: "", isNovelty: novelty)
        }
        let groups = VoiceCatalog.group([voice("Ana", "es-ES"), voice("Zoe", "en-US"), voice("Bells", "en-US", novelty: true),
                                         voice("Dan", "en-GB"), voice("Anna", "de-DE")], current: "en-US")
        XCTAssertEqual(groups.map(\.id), ["en-US", "en-GB", "de-DE", "es-ES"])
        XCTAssertEqual(groups[0].voices.map(\.name), ["Zoe", "Bells"])
    }
}
