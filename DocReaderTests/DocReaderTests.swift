import XCTest
import AVFoundation
import PDFKit
import UIKit
import UniformTypeIdentifiers
@testable import DocReader

final class DocKindTests: XCTestCase {

    func testDetectByExtension() {
        let expected: [String: DocKind] = [
            "pdf": .pdf, "doc": .word, "docx": .word, "xls": .spreadsheet, "xlsx": .spreadsheet,
            "ppt": .presentation, "pptx": .presentation, "pages": .pages, "numbers": .numbers, "key": .keynote,
            "rtf": .rtf, "txt": .text, "md": .markdown, "markdown": .markdown, "csv": .csv, "tsv": .csv,
            "html": .html, "htm": .html, "png": .image, "jpg": .image, "heic": .image,
        ]
        for (ext, kind) in expected {
            XCTAssertEqual(DocKind.detect(fileExtension: ext), kind, ext)
        }
        XCTAssertEqual(DocKind.detect(fileExtension: "DOCX"), .word, "Extensions are case-insensitive")
        XCTAssertEqual(DocKind.detect(fileExtension: "zip"), .unknown)
        XCTAssertEqual(DocKind.detect(fileExtension: ""), .unknown)
    }

    func testDetectByURL() {
        XCTAssertEqual(DocKind.detect(url: URL(fileURLWithPath: "/tmp/Report.final.PDF")), .pdf)
        XCTAssertEqual(DocKind.detect(url: URL(fileURLWithPath: "/tmp/Notes.md")), .markdown)
        XCTAssertEqual(DocKind.detect(url: URL(fileURLWithPath: "/tmp/archive.zip")), .unknown)
    }

    func testDetectByUTType() throws {
        XCTAssertEqual(DocKind.detect(type: .pdf), .pdf)
        XCTAssertEqual(DocKind.detect(type: .rtf), .rtf)
        XCTAssertEqual(DocKind.detect(type: .plainText), .text)
        XCTAssertEqual(DocKind.detect(type: .utf8PlainText), .text)
        XCTAssertEqual(DocKind.detect(type: .commaSeparatedText), .csv, "CSV must win over plain text")
        XCTAssertEqual(DocKind.detect(type: .html), .html, "HTML must win over plain text")
        XCTAssertEqual(DocKind.detect(type: .png), .image)
        XCTAssertEqual(DocKind.detect(type: .jpeg), .image)
        XCTAssertEqual(DocKind.detect(type: try XCTUnwrap(UTType("org.openxmlformats.wordprocessingml.document"))), .word)
        XCTAssertEqual(DocKind.detect(type: try XCTUnwrap(UTType("com.microsoft.excel.xls"))), .spreadsheet)
        XCTAssertEqual(DocKind.detect(type: try XCTUnwrap(UTType(filenameExtension: "pptx"))), .presentation)
        XCTAssertEqual(DocKind.detect(type: .zip), .unknown)
    }

    func testViewerChoice() {
        XCTAssertEqual(DocKind.pdf.viewer, .pdf)
        XCTAssertEqual(DocKind.text.viewer, .reader)
        XCTAssertEqual(DocKind.rtf.viewer, .reader)
        XCTAssertEqual(DocKind.markdown.viewer, .reader)
        XCTAssertEqual(DocKind.html.viewer, .web)
        for kind in [DocKind.word, .spreadsheet, .presentation, .pages, .numbers, .keynote, .csv, .image] {
            XCTAssertEqual(kind.viewer, .quickLook, kind.rawValue)
            XCTAssertFalse(kind.supportsReadAloud)
        }
        XCTAssertTrue(DocKind.pdf.supportsReadAloud)
        XCTAssertTrue(DocKind.markdown.supportsPosition)
    }

    func testImportTypesCoverOfficeAndIWork() {
        let ids = Set(DocKind.importTypes.map(\.identifier))
        XCTAssertTrue(ids.contains("com.adobe.pdf"))
        XCTAssertTrue(ids.contains("org.openxmlformats.wordprocessingml.document"))
        XCTAssertTrue(ids.contains("com.apple.iwork.pages.sffpages"))
    }
}

final class LibraryLogicTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func item(_ title: String, _ kind: DocKind = .pdf, size: Int64 = 100, addedOffset: TimeInterval = 0,
                      opened: TimeInterval? = nil, favorite: Bool = false, folder: UUID? = nil, tags: [TagColor] = []) -> DocItem {
        DocItem(fileName: "x/\(title).\(kind == .pdf ? "pdf" : "txt")", title: title, kind: kind, size: size,
                    added: t0.addingTimeInterval(addedOffset), lastOpened: opened.map { t0.addingTimeInterval($0) },
                    isFavorite: favorite, folderID: folder, tags: tags)
    }

    func testSortOrders() {
        let a = item("alpha", .text, size: 300, addedOffset: 10)
        let b = item("Bravo", .pdf, size: 100, addedOffset: 30)
        let c = item("charlie 10", .pdf, size: 200, addedOffset: 20, opened: 100)
        let d = item("charlie 9", .text, size: 200, addedOffset: 5)
        let all = [a, b, c, d]

        XCTAssertEqual(LibraryLogic.sorted(all, by: .name).map(\.title), ["alpha", "Bravo", "charlie 9", "charlie 10"],
                       "Names sort naturally and case-insensitively")
        XCTAssertEqual(LibraryLogic.sorted(all, by: .added).map(\.title), ["Bravo", "charlie 10", "alpha", "charlie 9"])
        XCTAssertEqual(LibraryLogic.sorted(all, by: .size).map(\.title), ["alpha", "charlie 9", "charlie 10", "Bravo"],
                       "Equal sizes fall back to name")
        XCTAssertEqual(LibraryLogic.sorted(all, by: .recent).first?.title, "charlie 10", "Last opened beats added")
        let fresh = item("zulu new", .text, size: 1, addedOffset: 1_000) // imported after charlie 10 was read
        XCTAssertEqual(LibraryLogic.sorted(all + [fresh], by: .recent).map(\.title), ["charlie 10", "zulu new", "Bravo", "alpha", "charlie 9"],
                       "Read files first, then unread files by date added")
        XCTAssertEqual(LibraryLogic.sorted(all, by: .kind).map(\.kind), [.pdf, .pdf, .text, .text])
    }

    func testSearchMatchesTitleKindExtensionAndTags() {
        let report = item("Quarterly Report", .pdf, tags: [.blue])
        let notes = item("Reading notes", .text)
        let all = [report, notes]
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(search: "report"), to: all).map(\.title), ["Quarterly Report"])
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(search: "  NOTES "), to: all).map(\.title), ["Reading notes"])
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(search: "pdf"), to: all).map(\.title), ["Quarterly Report"])
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(search: "blue"), to: all).map(\.title), ["Quarterly Report"])
        XCTAssertTrue(LibraryLogic.apply(LibraryQuery(search: "zebra"), to: all).isEmpty)
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(search: ""), to: all).count, 2)
    }

    func testScopesFoldersAndTags() {
        let folder = UUID()
        let a = item("A", favorite: true, folder: folder, tags: [.red])
        let b = item("B", opened: 50)
        let c = item("C", opened: 10, folder: folder)
        let all = [a, b, c]
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(scope: .favorites), to: all).map(\.title), ["A"])
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(scope: .recent), to: all).map(\.title), ["B", "C"])
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(folderID: folder, sort: .name), to: all).map(\.title), ["A", "C"])
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(tag: .red), to: all).map(\.title), ["A"])
        XCTAssertEqual(LibraryLogic.continueReading(all)?.title, "B")
        XCTAssertNil(LibraryLogic.continueReading([a]))
    }

    func testFreeLimit() {
        XCTAssertTrue(LibraryLogic.canAdd(currentCount: 9, isPro: false))
        XCTAssertFalse(LibraryLogic.canAdd(currentCount: 10, isPro: false))
        XCTAssertFalse(LibraryLogic.canAdd(currentCount: 8, adding: 3, isPro: false))
        XCTAssertTrue(LibraryLogic.canAdd(currentCount: 500, isPro: true))
    }

    func testBreakdown() {
        let usage = LibraryLogic.breakdown([item("a", .pdf, size: 10), item("b", .pdf, size: 30), item("c", .text, size: 100)])
        XCTAssertEqual(usage.map(\.kind), [.text, .pdf])
        XCTAssertEqual(usage.last?.count, 2)
        XCTAssertEqual(usage.last?.bytes, 40)
    }

    func testFileGroupsFilterAndCount() {
        let all = [item("A"), item("B", .word), item("C", .csv), item("D", .markdown), item("E", .pages)]
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(sort: .name, group: .doc), to: all).map(\.title), ["B", "E"])
        XCTAssertEqual(LibraryLogic.apply(LibraryQuery(group: .image), to: all).count, 0)
        XCTAssertEqual(LibraryLogic.groupCounts(all).map(\.group), [.pdf, .doc, .sheet, .slides, .text],
                       "Text, web and image tiles only appear when there are such files")
        XCTAssertEqual(LibraryLogic.groupCounts(all).map(\.count), [1, 2, 1, 0, 1])
        for kind in DocKind.allCases where kind != .unknown {
            XCTAssertEqual(FileGroup.allCases.filter { $0.kinds.contains(kind) }.count, 1, "\(kind) belongs to one tile")
        }
    }

    func testAllBookmarksNewestFirst() {
        var a = item("A")
        var b = item("B")
        a.bookmarks = [Bookmark(label: "old", position: ReadingPosition(index: 0, total: 9), created: t0)]
        b.bookmarks = [Bookmark(label: "new", position: ReadingPosition(index: 3, total: 9), created: t0.addingTimeInterval(60)),
                       Bookmark(label: "same time", position: ReadingPosition(index: 1, total: 9), created: t0)]
        let entries = LibraryLogic.allBookmarks([a, b, item("C")])
        XCTAssertEqual(entries.map(\.mark.label), ["new", "old", "same time"])
        XCTAssertEqual(entries.map(\.item.title), ["B", "A", "B"])
    }

    func testSkipTargetStaysInTheQueue() {
        XCTAssertEqual(SpeechSettings.skipTarget(from: 3, by: 1, count: 10), 4)
        XCTAssertEqual(SpeechSettings.skipTarget(from: 0, by: -1, count: 10), 0)
        XCTAssertEqual(SpeechSettings.skipTarget(from: 9, by: 1, count: 10), 9)
        XCTAssertEqual(SpeechSettings.skipTarget(from: 0, by: 1, count: 0), 0)
    }

    func testReadingProgress() {
        XCTAssertEqual(ReadingPosition(index: 0, total: 4).progress, 0.25, accuracy: 0.001)
        XCTAssertEqual(ReadingPosition(index: 3, total: 4).progress, 1, accuracy: 0.001)
        XCTAssertEqual(ReadingPosition(index: 0, total: 0).progress, 0)
    }
}

@MainActor
final class LibraryStoreTests: XCTestCase {

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("docreader-\(UUID().uuidString)", isDirectory: true)
    }

    func testBookmarksAndPositionPersist() throws {
        let dir = tempDir()
        let store = LibraryStore(directory: dir, arguments: [])
        let item = try XCTUnwrap(store.add(data: Data("Hello. World.".utf8), fileName: "Notes.txt"))
        store.addBookmark(item.id, label: "  Chapter two ", at: ReadingPosition(index: 2, total: 9))
        store.addBookmark(item.id, label: "", at: ReadingPosition(index: 5, total: 9))
        store.savePosition(item.id, ReadingPosition(index: 4, total: 9))
        store.markOpened(item.id, at: Date(timeIntervalSince1970: 1000))

        let reopened = LibraryStore(directory: dir, arguments: [])
        let loaded = try XCTUnwrap(reopened.item(item.id))
        XCTAssertEqual(loaded.bookmarks.map(\.label), ["Chapter two", "Bookmark"])
        XCTAssertEqual(loaded.bookmarks.first?.position, ReadingPosition(index: 2, total: 9))
        XCTAssertEqual(loaded.position, ReadingPosition(index: 4, total: 9))
        XCTAssertEqual(loaded.lastOpened, Date(timeIntervalSince1970: 1000))

        let firstID = try XCTUnwrap(loaded.bookmarks.first?.id)
        reopened.removeBookmarks(item.id, ids: [firstID])
        XCTAssertEqual(LibraryStore(directory: dir, arguments: []).item(item.id)?.bookmarks.map(\.label), ["Bookmark"])
    }

    func testImportRenameTagFolderDelete() throws {
        let dir = tempDir()
        let store = LibraryStore(directory: dir, arguments: [])
        let source = dir.appendingPathComponent("Budget 2026.csv")
        try Data("a,b\n1,2".utf8).write(to: source)

        let item = try XCTUnwrap(store.importFile(at: source))
        XCTAssertEqual(item.kind, .csv)
        XCTAssertEqual(item.title, "Budget 2026")
        XCTAssertEqual(item.size, 7)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: item).path))
        XCTAssertEqual(store.url(for: item).lastPathComponent, "Budget 2026.csv")
        XCTAssertNil(store.importFile(at: dir.appendingPathComponent("missing.csv")))
        XCTAssertNil(store.add(data: Data(), fileName: "archive.zip"), "Unsupported types are rejected")

        store.rename(item.id, to: "Household budget")
        // The file itself is renamed, so sharing sends the new name. The old one is gone, the contents stay.
        let renamed = try XCTUnwrap(store.item(item.id))
        XCTAssertEqual(store.url(for: renamed).lastPathComponent, "Household budget.csv")
        XCTAssertEqual(try Data(contentsOf: store.url(for: renamed)), Data("a,b\n1,2".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: item).path))
        XCTAssertEqual(LibraryStore(directory: dir, arguments: []).item(item.id)?.fileName, renamed.fileName)
        store.rename(item.id, to: "Plan: v2/final.csv")
        XCTAssertEqual(store.item(item.id).map { store.url(for: $0).lastPathComponent }, "Plan- v2-final.csv")
        XCTAssertEqual(store.item(item.id)?.title, "Plan: v2/final.csv")
        store.rename(item.id, to: "Household budget")
        XCTAssertEqual(store.item(item.id).map { store.url(for: $0).lastPathComponent }, "Household budget.csv")
        store.toggleTag(.blue, on: item.id)
        store.toggleTag(.red, on: item.id)
        XCTAssertEqual(store.item(item.id)?.tags, [.red, .blue], "Tags keep a stable order")
        store.toggleTag(.red, on: item.id)
        XCTAssertEqual(store.item(item.id)?.tags, [.blue])

        let folder = try XCTUnwrap(store.createFolder(named: " Home "))
        XCTAssertEqual(folder.name, "Home")
        store.move(item.id, to: folder.id)
        XCTAssertEqual(store.count(in: folder.id), 1)
        store.deleteFolder(folder.id)
        XCTAssertNil(store.item(item.id)?.folderID, "Deleting a folder keeps its files")
        XCTAssertEqual(store.item(item.id)?.title, "Household budget")

        let fileURL = store.url(for: item)
        store.delete(item.id)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testUnreadableListIsRebuiltFromTheFiles() throws {
        let dir = tempDir()
        let store = LibraryStore(directory: dir, arguments: [])
        let item = try XCTUnwrap(store.add(data: Data("hello".utf8), fileName: "Notes.txt"))
        try Data("broken".utf8).write(to: dir.appendingPathComponent("library.json"))

        let reopened = LibraryStore(directory: dir, arguments: [])
        XCTAssertEqual(reopened.items.map(\.id), [item.id])
        XCTAssertEqual(reopened.items.first?.title, "Notes")
        XCTAssertEqual(LibraryStore(directory: dir, arguments: []).items.count, 1, "The new list is saved")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("library-old-") }, "The old list is kept")
    }

    @MainActor
    func testListThatCannotBeOpenedIsNotReplaced() throws {
        let dir = tempDir()
        _ = LibraryStore(directory: dir, arguments: []).createFolder(named: "Work")
        let list = dir.appendingPathComponent("library.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: list)
        let store = LibraryStore(directory: dir, arguments: [])
        XCTAssertTrue(store.folders.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: list)
        _ = store.createFolder(named: "Home")
        XCTAssertEqual(Set(LibraryStore(directory: dir, arguments: []).folders.map(\.name)), ["Work", "Home"])
    }

    func testSafeFileName() {
        XCTAssertEqual(LibraryStore.safeFileName("a/b:c.pdf"), "a-b-c.pdf")
        XCTAssertEqual(LibraryStore.safeFileName("  Lease.docx "), "Lease.docx")
        XCTAssertEqual(LibraryStore.safeFileName("   "), "Document")
        XCTAssertEqual(LibraryStore.safeFileName("Notes"), "Notes")
    }

    func testSampleDataSeeds() {
        let store = LibraryStore(directory: tempDir(), arguments: ["-sampleData"])
        XCTAssertEqual(store.items.count, 6)
        XCTAssertEqual(Set(store.items.map(\.kind)), [.text, .markdown, .pdf, .csv, .html, .rtf])
        XCTAssertEqual(store.folders.map(\.name), ["Work"])
        XCTAssertEqual(LibraryLogic.continueReading(store.items)?.title, "Reading Notes")
    }
}

final class ReaderTextTests: XCTestCase {

    func testPlainTextParagraphs() {
        let p = ReaderParser.paragraphs(from: "First line\r\nsecond line\r\n\r\n\n  Next paragraph  \n", markdown: false)
        XCTAssertEqual(p.map(\.text), ["First line\nsecond line", "Next paragraph"])
        XCTAssertEqual(p.map(\.id), [0, 1])
        XCTAssertTrue(p.allSatisfy { $0.style == .body })
    }

    func testLongTextWithoutBlankLinesIsCut() {
        let raw = "Intro\n\n" + (0..<100).map { "Line \($0)" }.joined(separator: "\n") + "\n\nEnd"
        let p = ReaderParser.paragraphs(from: raw, markdown: false)
        XCTAssertEqual(p.count, 5, "Intro, three parts, End")
        XCTAssertEqual(p.map(\.id), [0, 1, 2, 3, 4])
        XCTAssertEqual(p.map(\.continues), [false, false, true, true, false])
        XCTAssertEqual(p.map(\.text).joined(separator: "\n"), raw.replacingOccurrences(of: "\n\n", with: "\n"), "No line is lost")

        // Places saved when the block was still one paragraph (3 in all) stay on the same text.
        XCTAssertEqual(ReaderParser.index(for: ReadingPosition(index: 2, total: 3), in: p), 4)
        XCTAssertEqual(ReaderParser.index(for: ReadingPosition(index: 1, total: 3), in: p), 1)
        XCTAssertEqual(ReaderParser.index(for: ReadingPosition(index: 3, total: 5), in: p), 3)
        XCTAssertEqual(ReaderParser.index(for: ReadingPosition(index: 90, total: 91), in: p), 4)
    }

    func testDocumentLanguage() {
        XCTAssertEqual(SpeechSettings.language(of: "The quick brown fox jumps over the lazy dog near the river."), "en")
        XCTAssertEqual(SpeechSettings.language(of: "Le petit chat dort sur la chaise pendant que nous mangeons."), "fr")
        XCTAssertNil(SpeechSettings.language(of: "12345"))
        XCTAssertEqual(SpeechSettings.languagePart("pt-BR"), "pt")
    }

    func testMarkdownParagraphs() {
        let md = """
        # Title

        Hello **bold** and *soft*
        wrapped [link](https://example.com).

        - first
        2. second
        > quoted
        ```
        let x = 1
        ```
        """
        let p = ReaderParser.paragraphs(from: md, markdown: true)
        XCTAssertEqual(p.map(\.text), ["Title", "Hello bold and soft wrapped link.", "first", "second", "quoted", "let x = 1"])
        XCTAssertEqual(p.map(\.style), [.heading(1), .body, .bullet("•"), .bullet("2."), .quote, .code])
        XCTAssertNil(ReaderParser.heading("#hashtag"))
        XCTAssertEqual(ReaderParser.heading("### Small")?.level, 3)
    }

    func testTextSearch() {
        let ranges = TextSearch.ranges(of: "café", in: "Cafe, CAFÉ and café")
        XCTAssertEqual(ranges.count, 3, "Search ignores case and accents")
        XCTAssertEqual(ranges.first, NSRange(location: 0, length: 4))
        XCTAssertTrue(TextSearch.ranges(of: "  ", in: "abc").isEmpty)

        let hits = TextSearch.hits(for: "read", in: ["Nothing here", "Read this, then read that", "Reader mode"])
        XCTAssertEqual(hits.map(\.paragraph), [1, 1, 2])
        XCTAssertEqual(hits.map(\.id), [0, 1, 2])
        XCTAssertEqual(TextSearch.hits(for: "read", in: ["read read read"], limit: 2).count, 2)
    }

    func testSnippetAddsEllipses() {
        let text = String(repeating: "a", count: 100) + "needle" + String(repeating: "b", count: 100)
        let range = (text as NSString).range(of: "needle")
        let s = TextSearch.snippet(text, around: range, radius: 5)
        XCTAssertEqual(s, "…aaaaaneedlebbbbb…")
    }

    func testSentenceSegmentsForReadAloud() {
        let segments = SpeechSettings.segments(units: [(unit: 0, text: "Hello there. How are you?"), (unit: 3, text: ""), (unit: 4, text: "One more")])
        XCTAssertEqual(segments.map(\.text), ["Hello there.", "How are you?", "One more"])
        XCTAssertEqual(segments.map(\.unit), [0, 0, 4])
        XCTAssertEqual(segments.map(\.index), [0, 1, 2])
        let ns = "Hello there. How are you?" as NSString
        XCTAssertTrue(ns.substring(with: segments[1].range).contains("How are you?"))
    }

    func testSpeechRateAndLabels() {
        XCTAssertEqual(SpeechSettings.rate(forSpeed: 1), AVSpeechUtteranceDefaultSpeechRate, accuracy: 0.0001)
        XCTAssertGreaterThan(SpeechSettings.rate(forSpeed: 2), SpeechSettings.rate(forSpeed: 1))
        XCTAssertLessThanOrEqual(SpeechSettings.rate(forSpeed: 50), AVSpeechUtteranceMaximumSpeechRate)
        XCTAssertEqual(SpeechSettings.speedLabel(1), "1×")
        XCTAssertEqual(SpeechSettings.speedLabel(1.25), "1.25×")
    }

    func testTextLoaderEncodings() throws {
        XCTAssertEqual(try TextLoader.decode(Data([0xEF, 0xBB, 0xBF]) + Data("hi".utf8)), "hi")
        XCTAssertEqual(try TextLoader.decode(Data([0x63, 0x61, 0x66, 0xE9])), "café", "Falls back to Windows-1252")
        let utf16 = try XCTUnwrap("héllo".data(using: .utf16))
        XCTAssertEqual(try TextLoader.decode(utf16), "héllo")
    }
}

@MainActor
final class ConverterTests: XCTestCase {

    func testTextBecomesPaginatedPDF() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("convert-\(UUID().uuidString).txt")
        let long = (0..<300).map { "Line \($0): calm documents are easier to read." }.joined(separator: "\n")
        try Data(long.utf8).write(to: url)
        let data = try await PDFConverter.convert(url: url, kind: .text)
        let doc = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(doc.pageCount, 1)
        XCTAssertEqual(doc.page(at: 0)?.bounds(for: .mediaBox).size, PDFConverter.pageRect.size)
        XCTAssertTrue(doc.string?.contains("Line 0") == true)
    }

    func testLongTextInPartsGivesTheSamePages() throws {
        // Lines of different lengths, some of them wrapped, as in a long CSV or a story.
        let raw = (1...900).map { "Line \($0) " + String(repeating: "word ", count: $0 % 37) }.joined(separator: "\n")
        let text = NSAttributedString(string: raw, attributes: PDFConverter.bodyAttributes)
        func pages(partLength: Int) throws -> [String] {
            let data = TextPDFWriter.pdf(text, pageRect: PDFConverter.pageRect, margin: PDFConverter.margin, partLength: partLength)
            let doc = try XCTUnwrap(PDFDocument(data: data))
            return (0..<doc.pageCount).map { doc.page(at: $0)?.string ?? "" }
        }
        let whole = try pages(partLength: .max / 2)
        XCTAssertGreaterThan(whole.count, 20)
        XCTAssertEqual(try pages(partLength: 9_000), whole, "Parts must not lose, repeat or move text")
        let words = whole.joined(separator: " ").split(whereSeparator: \.isWhitespace)
        XCTAssertEqual(words.count, raw.split(whereSeparator: \.isWhitespace).count)
    }

    func testTallPageIsCutIntoPages() throws {
        // One 612 x 2000 page, like WKWebView.createPDF output for a Word file.
        let tall = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 2000)).pdfData { ctx in
            ctx.beginPage()
            ("Top line" as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
        }
        let doc = try XCTUnwrap(PDFDocument(data: PDFConverter.cutIntoPages(tall, aspect: 792.0 / 612.0)))
        XCTAssertEqual(doc.pageCount, 3)
        XCTAssertEqual(doc.page(at: 0)!.bounds(for: .mediaBox).height, 792, accuracy: 0.5)
        XCTAssertTrue((doc.page(at: 0)?.string ?? "").contains("Top line"))
    }

    func testImageBecomesOnePagePDF() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("convert-\(UUID().uuidString).png")
        try XCTUnwrap(image.pngData()).write(to: url)
        let data = try await PDFConverter.convert(url: url, kind: .image)
        XCTAssertEqual(PDFDocument(data: data)?.pageCount, 1)
    }

    func testEmptyTextFails() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString).txt")
        try Data().write(to: url)
        do {
            _ = try await PDFConverter.convert(url: url, kind: .text)
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error is ConvertError)
        }
    }
}
