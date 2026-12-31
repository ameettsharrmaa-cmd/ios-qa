import XCTest
import UIKit
@testable import AllDocReader

/// Helpers shared by the unit tests.
enum TestSupport {
    /// A fresh folder; the app's files go there for the length of a test.
    static func makeRoot() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ADR-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Settings that are not shared with the app or other tests.
    static func defaults() -> UserDefaults {
        let name = "adr-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    static func write(_ data: Data, _ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Letters and digits only, lowercased, so spacing and punctuation don't matter.
    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }
}

/// Base class: every test gets its own Documents folder.
class RootedTestCase: XCTestCase {
    var root: URL = FileManager.default.temporaryDirectory
    private var savedRoot: URL = AppPaths.root

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedRoot = AppPaths.root
        root = TestSupport.makeRoot()
        AppPaths.root = root
    }

    override func tearDownWithError() throws {
        AppPaths.root = savedRoot
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }
}

final class CoreTests: RootedTestCase {

    // MARK: Formats, strings, sample data

    func testDocFormatFromNameAndMime() {
        XCTAssertEqual(DocFormat.fromName("a.PDF"), .pdf)
        XCTAssertEqual(DocFormat.fromName("letter.docx"), .docx)
        XCTAssertEqual(DocFormat.fromName("old.doc"), .docx)
        XCTAssertEqual(DocFormat.fromName("b.xlsx"), .xlsx)
        XCTAssertEqual(DocFormat.fromName("b.xls"), .xlsx)
        XCTAssertEqual(DocFormat.fromName("c.pptx"), .pptx)
        XCTAssertEqual(DocFormat.fromName("c.ppt"), .pptx)
        for name in ["n.txt", "n.log", "n.csv", "n.md"] { XCTAssertEqual(DocFormat.fromName(name), .txt, name) }
        for name in ["x.rtf", "x.html", "x.json", "noextension", "photo.jpg"] { XCTAssertEqual(DocFormat.fromName(name), .unknown, name) }
        XCTAssertEqual(DocFormat.fromMime("application/pdf"), .pdf)
        XCTAssertEqual(DocFormat.fromMime("application/msword"), .docx)
        XCTAssertEqual(DocFormat.fromMime("text/csv"), .txt)
        XCTAssertEqual(DocFormat.fromMime(nil), .unknown)
        XCTAssertEqual(DocFormat.fromMime("text/html"), .unknown)
        XCTAssertTrue(DocFormat.docx.isEditable)
        XCTAssertFalse(DocFormat.pdf.isEditable)
        XCTAssertEqual(DocFormat(rawValue: "PPTX"), .pptx)
    }

    func testStringTablesMatchAndroidCounts() {
        XCTAssertEqual(StringTables.en.count, 71)
        for tag in ["hi", "es", "pt", "id", "ar", "fr"] {
            XCTAssertEqual(StringTables.all[tag]?.count, 62, tag)
        }
        XCTAssertEqual(StringTables.all.count, 7)
        XCTAssertEqual(L10n.text("app_name", tag: "en"), "OFC")
        XCTAssertEqual(L10n.text("nav_home", tag: "hi"), "होम")
        XCTAssertEqual(L10n.text("nav_settings", tag: "ar"), StringTables.ar["nav_settings"])
        // A text that only English has falls back to English, as on Android.
        XCTAssertNil(StringTables.fr["action_save_as"])
        XCTAssertEqual(L10n.text("action_save_as", tag: "fr"), "Save As…")
        XCTAssertEqual(L10n.text("pdf_word_note", tag: "en").contains("It's best"), true)
        XCTAssertEqual(L10n.text("no_such_key", tag: "es"), "no_such_key")
    }

    func testLanguageListAndSystemLanguage() {
        XCTAssertEqual(L10n.languages.map { $0.tag }, ["", "en", "hi", "es", "pt", "id", "ar", "fr"])
        XCTAssertEqual(L10n.languages[2].nativeName, "हिन्दी")
        XCTAssertEqual(L10n.systemTag(preferred: ["de-DE", "fr-FR"]), "fr")
        XCTAssertEqual(L10n.systemTag(preferred: ["in-ID"]), "id")
        XCTAssertEqual(L10n.systemTag(preferred: ["id"]), "id")
        XCTAssertEqual(L10n.systemTag(preferred: ["ja"]), "en")
        XCTAssertEqual(L10n.systemTag(preferred: []), "en")
    }

    func testSampleDataIsTheAndroidContent() {
        XCTAssertEqual(SampleData.sampleFiles.count, 8)
        XCTAssertEqual(SampleData.sampleFiles[0].name, "Welcome — Read me first.docx")
        XCTAssertTrue(SampleData.sampleFiles[0].starred)
        XCTAssertEqual(SampleData.sampleFiles[7].modified, "12 May")
        XCTAssertEqual(SampleData.welcomeDocParagraphs.count, 4)
        XCTAssertEqual(SampleData.sampleSheetRows.last, ["Total", "", "", "1600"])
        XCTAssertEqual(SampleData.sampleTools.map { $0.label },
                       ["Scan", "Word → PDF", "Image → PDF", "PDF → Word", "Excel → PDF", "PPT → PDF", "Sign", "Merge files",
                        "Compress PDF", "Split PDF"])
        XCTAssertEqual(SampleData.sampleTools.filter { $0.isNew }.count, 3)
        for tool in SampleData.sampleTools {
            XCTAssertNotEqual(SampleData.toolTitleKey(tool.label), "tools_title", tool.label)
            XCTAssertNotNil(StringTables.en[SampleData.toolTitleKey(tool.label)], tool.label)
        }
        XCTAssertEqual(DocType.xlsx.label, "Excel")
        XCTAssertEqual(DocType.pptx.ext, "pptx")
    }

    // MARK: Stores

    func testRecentFilesRecordDedupeOrderRemove() {
        let store = RecentFilesStore(defaults: TestSupport.defaults())
        let a = AppPaths.openedDir.appendingPathComponent("a.pdf")
        let b = AppPaths.openedDir.appendingPathComponent("b.docx")
        store.record(url: a, name: "a.pdf", format: .pdf, now: 1000)
        store.record(url: b, name: "b.docx", format: .docx, now: 2000)
        store.record(url: a, name: "a.pdf", format: .pdf, now: 3000) // re-open A: moves to the top
        let all = store.all()
        XCTAssertEqual(all.count, 2, "should dedupe by path")
        XCTAssertEqual(all[0].path, "Opened/a.pdf")
        XCTAssertEqual(all[0].lastOpened, 3000)
        XCTAssertEqual(all[1].format, .docx)
        XCTAssertEqual(all[0].url.path, a.path)
        store.remove(url: a)
        XCTAssertEqual(store.all().count, 1)
        store.clear()
        XCTAssertTrue(store.all().isEmpty)
    }

    func testRecentFilesKeepThirty() {
        let store = RecentFilesStore(defaults: TestSupport.defaults())
        for i in 0..<40 {
            store.record(url: AppPaths.openedDir.appendingPathComponent("f\(i).txt"), name: "f\(i).txt", format: .txt, now: Int64(i))
        }
        let all = store.all()
        XCTAssertEqual(all.count, 30)
        XCTAssertEqual(all.first?.name, "f39.txt")
        XCTAssertEqual(all.last?.name, "f10.txt")
    }

    func testBookmarksToggleAndPersistPerDocument() {
        let defaults = TestSupport.defaults()
        let store = BookmarkStore(defaults: defaults)
        let a = AppPaths.openedDir.appendingPathComponent("a.pdf")
        let b = AppPaths.openedDir.appendingPathComponent("b.pdf")
        XCTAssertEqual(store.get(a), [])
        XCTAssertEqual(store.toggle(a, page: 2), [2])
        XCTAssertEqual(store.toggle(a, page: 5), [2, 5])
        XCTAssertEqual(store.toggle(a, page: 2), [5])
        XCTAssertEqual(store.get(b), [])
        XCTAssertEqual(BookmarkStore(defaults: defaults).get(a), [5], "bookmarks survive a restart")
    }

    /// Apple's rating dialog: after three saved or converted files, once per version, never without a new success.
    @MainActor
    func testRatingIsAskedOncePerVersionAfterThreeSuccesses() {
        let store = TestSupport.defaults()
        XCTAssertTrue(RatingPrompt.isTestRun)
        for _ in 0..<2 { RatingPrompt.recordSuccess(defaults: store) }
        XCTAssertFalse(RatingPrompt.takeTurn(defaults: store, version: "1.0"), "two are not enough")
        RatingPrompt.recordSuccess(defaults: store)
        XCTAssertTrue(RatingPrompt.takeTurn(defaults: store, version: "1.0"))
        for _ in 0..<5 { RatingPrompt.recordSuccess(defaults: store) }
        XCTAssertFalse(RatingPrompt.takeTurn(defaults: store, version: "1.0"), "once per version")
        XCTAssertTrue(RatingPrompt.takeTurn(defaults: store, version: "1.1"))
        XCTAssertFalse(RatingPrompt.takeTurn(defaults: store, version: "1.2"), "nothing new was finished")
    }

    @MainActor
    func testPaywallIsOffSoEverythingIsEntitled() {
        XCTAssertFalse(Subscription.PAYWALL_ENABLED)
        XCTAssertTrue(Subscription.entitled(paywallEnabled: false, subscribed: false))
        XCTAssertFalse(Subscription.entitled(paywallEnabled: true, subscribed: false))
        XCTAssertTrue(Subscription.entitled(paywallEnabled: true, subscribed: true))
        XCTAssertTrue(Subscription.shared.entitled())
        XCTAssertEqual(ProStore.productID, "doc_premium")
    }

    // MARK: Files

    func testDownloadsGetUniqueNamesAndAreListed() throws {
        let first = try FileStore.saveToDownloads(fileName: "note.txt", data: Data("one".utf8))
        let second = try FileStore.saveToDownloads(fileName: "note.txt", data: Data("two".utf8))
        XCTAssertEqual(first.displayName, "note.txt")
        XCTAssertEqual(second.displayName, "note (1).txt")
        _ = try TestSupport.write(Data("x".utf8), "picture.jpg", in: AppPaths.exportsDir) // not a document: not listed
        _ = try TestSupport.write(Data("%PDF".utf8), "made.pdf", in: AppPaths.exportsDir)
        let found = FileStore.scan()
        XCTAssertEqual(Set(found.map { $0.name }), ["note.txt", "note (1).txt", "made.pdf"])
        XCTAssertEqual(found.first { $0.name == "made.pdf" }?.format, .pdf)
        XCTAssertEqual(found.first { $0.name == "note.txt" }?.size, 3)
        XCTAssertEqual(AppPaths.relativePath(of: first.url), "Downloads/note.txt")
        XCTAssertEqual(AppPaths.url(forRelative: "Downloads/note.txt").standardizedFileURL.path, first.url.standardizedFileURL.path)
    }

    func testRenameAndDelete() throws {
        let url = try TestSupport.write(Data("a".utf8), "old.txt", in: AppPaths.openedDir)
        let other = try TestSupport.write(Data("b".utf8), "taken.txt", in: AppPaths.openedDir)
        let moved = try FileStore.rename(url, to: "new.txt")
        XCTAssertEqual(moved.lastPathComponent, "new.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertThrowsError(try FileStore.rename(moved, to: "taken.txt"), "an existing name is refused")
        XCTAssertThrowsError(try FileStore.rename(moved, to: "  "))
        XCTAssertThrowsError(try FileStore.rename(moved, to: "a/b.txt"))
        try FileStore.delete(other)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
        XCTAssertThrowsError(try FileStore.delete(other))
    }

    func testImportCopiesOutsideFilesAndKeepsOwnFiles() throws {
        let outside = try TestSupport.write(Data("hello".utf8), "from files.txt", in: TestSupport.makeRoot())
        let copy = try FileStore.importFile(from: outside)
        XCTAssertEqual(AppPaths.relativePath(of: copy), "Opened/from files.txt")
        let again = try FileStore.importFile(from: outside)
        XCTAssertEqual(again.lastPathComponent, "from files (1).txt")
        XCTAssertEqual(try FileStore.importFile(from: copy).path, copy.path, "a file of the app is not copied again")
        XCTAssertThrowsError(try FileStore.importFile(from: outside.deletingLastPathComponent().appendingPathComponent("missing.txt")))
    }

    func testSizesAndTimes() {
        XCTAssertEqual(FileStore.humanSize(0), "—")
        XCTAssertEqual(FileStore.humanSize(900), "900 B")
        XCTAssertEqual(FileStore.humanSize(2048), "2 KB")
        XCTAssertEqual(FileStore.humanSize(3 * 1024 * 1024 / 2), "1.5 MB")
        let now: Int64 = 1_800_000_000_000
        XCTAssertEqual(FileStore.relativeTime(0, now: now), "")
        XCTAssertEqual(FileStore.relativeTime(now - 20_000, now: now), "0 minutes ago")
        XCTAssertEqual(FileStore.relativeTime(now - 60_000, now: now), "1 minute ago")
        XCTAssertEqual(FileStore.relativeTime(now - 5 * 60_000, now: now), "5 minutes ago")
        XCTAssertEqual(FileStore.relativeTime(now - 3 * 3_600_000, now: now), "3 hours ago")
        XCTAssertEqual(FileStore.relativeTime(now - 26 * 3_600_000, now: now), "Yesterday")
        XCTAssertEqual(FileStore.relativeTime(now - 4 * 86_400_000, now: now), "4 days ago")
        XCTAssertTrue(FileStore.relativeTime(now - 40 * 86_400_000, now: now).contains("20"))
    }

    @MainActor
    func testVisibleFilesFilterAndSort() {
        let files = [
            DeviceFile(url: URL(fileURLWithPath: "/a/b.pdf"), name: "b.pdf", format: .pdf, size: 30, modified: 100),
            DeviceFile(url: URL(fileURLWithPath: "/a/Alpha.docx"), name: "Alpha.docx", format: .docx, size: 10, modified: 300),
            DeviceFile(url: URL(fileURLWithPath: "/a/c budget.xlsx"), name: "c budget.xlsx", format: .xlsx, size: 20, modified: 200),
        ]
        XCTAssertEqual(FilesViewModel.visible(files, query: "", sort: .name).map { $0.name }, ["Alpha.docx", "b.pdf", "c budget.xlsx"])
        XCTAssertEqual(FilesViewModel.visible(files, query: "", sort: .date).map { $0.name }, ["Alpha.docx", "c budget.xlsx", "b.pdf"])
        XCTAssertEqual(FilesViewModel.visible(files, query: "", sort: .size).map { $0.name }, ["b.pdf", "c budget.xlsx", "Alpha.docx"])
        XCTAssertEqual(FilesViewModel.visible(files, query: " BUDGET ", sort: .name).map { $0.name }, ["c budget.xlsx"])
        XCTAssertTrue(FilesViewModel.visible(files, query: "zzz", sort: .name).isEmpty)
    }

    @MainActor
    func testFilesViewModelDownloadDeleteRename() throws {
        let defaults = TestSupport.defaults()
        let store = RecentFilesStore(defaults: defaults)
        let vm = FilesViewModel(recents: store)
        let url = try TestSupport.write(Data("text".utf8), "Meeting Notes.txt", in: AppPaths.openedDir)
        store.record(url: url, name: "Meeting Notes.txt", format: .txt, now: 5)
        vm.refreshRecents()
        vm.scan()
        XCTAssertTrue(vm.scanned)
        XCTAssertEqual(vm.recents.count, 1)
        XCTAssertEqual(vm.deviceFiles.map { $0.name }, ["Meeting Notes.txt"])

        vm.downloadCopy(url, name: "Meeting Notes.txt")
        XCTAssertEqual(vm.lastMessage, "Saved to Downloads: Meeting Notes.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: AppPaths.downloadsDir.appendingPathComponent("Meeting Notes.txt").path))

        vm.rename(url, to: "Notes.txt")
        XCTAssertEqual(vm.recents.first?.name, "Notes.txt", "the recent entry follows the renamed file")
        XCTAssertTrue(vm.deviceFiles.contains { $0.name == "Notes.txt" })

        let renamed = AppPaths.openedDir.appendingPathComponent("Notes.txt")
        vm.deleteRecent(try XCTUnwrap(vm.recents.first))
        XCTAssertEqual(vm.lastMessage, "Removed Notes.txt")
        XCTAssertTrue(vm.recents.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))

        vm.downloadCopy(renamed, name: "gone.txt")
        XCTAssertEqual(vm.lastMessage, "Download failed: Could not read file")
    }

    // MARK: XML and ZIP

    func testXMLRoundTripKeepsNamesAttributesAndText() throws {
        let source = "<?xml version=\"1.0\"?><w:a xmlns:w=\"urn:x\" w:val=\"1 &amp; 2\"><w:b>x &lt; y</w:b><w:c/><w:t xml:space=\"preserve\"> </w:t></w:a>"
        let root = try XCTUnwrap(XMLTree.parse(Data(source.utf8)))
        XCTAssertEqual(root.name, "a")
        XCTAssertEqual(root.prefix, "w:")
        XCTAssertEqual(root.attr("val"), "1 & 2")
        XCTAssertEqual(root.child("b")?.text, "x < y")
        XCTAssertEqual(root.child("t")?.text, " ")
        let again = try XCTUnwrap(XMLTree.parse(root.document))
        XCTAssertEqual(again.xml, root.xml)
        XCTAssertTrue(root.xml.contains("<w:c/>"))
        XCTAssertTrue(root.xml.contains("w:val=\"1 &amp; 2\""))
        root.setAttr("w:val", "3")
        XCTAssertEqual(root.attr("val"), "3")
        root.removeAll("c")
        XCTAssertNil(root.child("c"))
        XCTAssertEqual(XMLText.escape("a\u{1}b<"), "ab&lt;")
        XCTAssertEqual(XMLText.escapeAttribute("\"q\"\n"), "&quot;q&quot;&#10;")
    }

    func testZipAndPackageRoundTrip() throws {
        var zip = ZipWriter()
        zip.add("[Content_Types].xml", Data("<Types/>".utf8))
        zip.add("folder/big.txt", Data(String(repeating: "abc ", count: 5000).utf8), method: .deflated)
        let package = try OfficePackage(data: zip.finish())
        XCTAssertEqual(package.order, ["[Content_Types].xml", "folder/big.txt"])
        XCTAssertEqual(package.files["folder/big.txt"]?.count, 20000)
        let again = try OfficePackage(data: package.data())
        XCTAssertEqual(again.files["folder/big.txt"], package.files["folder/big.txt"])
        XCTAssertThrowsError(try OfficePackage(data: Data("not a zip at all, just some text".utf8)))
        XCTAssertEqual(OfficePackage.relsPath(for: "word/document.xml"), "word/_rels/document.xml.rels")
        XCTAssertEqual(OfficePackage.resolve("../media/a.png", from: "ppt/slides/slide1.xml"), "ppt/media/a.png")
        XCTAssertEqual(OfficePackage.resolve("/xl/worksheets/sheet1.xml", from: "xl/workbook.xml"), "xl/worksheets/sheet1.xml")
        XCTAssertEqual(OfficePackage.resolve("worksheets/sheet1.xml", from: "xl/workbook.xml"), "xl/worksheets/sheet1.xml")
    }

    // MARK: Text files

    func testTextFileBecomesParagraphs() {
        let read = TextReader.read(Data("Hello world line one\nstill the first\n\nSecond paragraph here\n".utf8))
        XCTAssertEqual(read.content.blocks.count, 2, "two paragraphs separated by an empty line")
        XCTAssertEqual(read.content.blocks[0], .paragraph(text: "Hello world line one\nstill the first", level: 0, bold: false, italic: false))
        XCTAssertTrue(read.raw.contains("Second paragraph here"))
        XCTAssertEqual(TextReader.read(Data()).content.blocks, [.paragraph(text: "(empty file)", level: 0, bold: false, italic: false)])
        XCTAssertEqual(TextReader.read(Data("a\r\n \t\r\nb".utf8)).content.blocks.count, 2)
    }

    func testTextFileEncodings() throws {
        XCTAssertEqual(TextReader.decode(Data([0xEF, 0xBB, 0xBF] + Array("abc".utf8))), "abc", "the UTF-8 mark is dropped")
        let utf16 = try XCTUnwrap("Café – 5 €".data(using: .utf16))
        XCTAssertEqual(TextReader.decode(utf16), "Café – 5 €")
    }

    // MARK: Small pure helpers

    func testParseRanges() {
        XCTAssertEqual(PDFTools.parseRanges("1-3, 5, 8-9", total: 10), [0, 1, 2, 4, 7, 8])
        XCTAssertEqual(PDFTools.parseRanges("3-1", total: 5), [0, 1, 2])
        XCTAssertEqual(PDFTools.parseRanges("2, 2, 2-3", total: 5), [1, 2], "no page twice")
        XCTAssertEqual(PDFTools.parseRanges("0, 6, 99", total: 5), [])
        XCTAssertEqual(PDFTools.parseRanges("4-9", total: 5), [3, 4])
        XCTAssertEqual(PDFTools.parseRanges("a, , 2", total: 5), [1])
        XCTAssertEqual(PDFTools.parseRanges("1", total: 0), [])
        XCTAssertEqual(PDFTools.parseRanges("1-999999999", total: 3), [0, 1, 2])
    }

    func testFileNamesForOutputs() {
        XCTAssertEqual(PDFTools.sanitize("merged.pdf", fallback: "merged"), "merged.pdf")
        XCTAssertEqual(PDFTools.sanitize("My report (final).docx", fallback: "x"), "My_report__final_.pdf")
        XCTAssertEqual(PDFTools.sanitize(".pdf", fallback: "extracted"), "extracted.pdf")
        XCTAssertEqual(ImageToPDF.sanitize("Scan 12345"), "Scan_12345.pdf")
        XCTAssertEqual(ImageToPDF.sanitize(" "), "images.pdf")
        XCTAssertEqual(ImageToPDF.sanitize("images_17.pdf"), "images_17.pdf")
        XCTAssertEqual(ScanEngine.ensureExt("Scan 1", "docx"), "Scan 1.docx")
        XCTAssertEqual(ScanEngine.ensureExt("Scan.pdf", "docx"), "Scan.docx")
        XCTAssertEqual(ScanEngine.ensureExt("", "pdf"), "scan.pdf")
        XCTAssertEqual(PDFTools.baseName("a.b.c"), "a.b")
        XCTAssertEqual(PDFTools.baseName("plain"), "plain")
    }

    func testCompressNoteAndSizes() {
        XCTAssertEqual(PDFTools.fmtKb(500), "1 KB")
        XCTAssertEqual(PDFTools.fmtKb(204_800), "200 KB")
        XCTAssertEqual(PDFTools.fmtKb(3_145_728), "3.0 MB")
        XCTAssertEqual(PDFTools.compressNote(before: 1_048_576, after: 262_144), "1.0 MB → 256 KB (−75%)")
        XCTAssertEqual(PDFTools.compressNote(before: 4096, after: 4096), "4 KB → 4 KB (no smaller — kept original)")
    }

    func testSearchCountsAndSnippets() {
        XCTAssertEqual(PDFTextSearcher.countOccurrences("abcabcab", "abc"), 2)
        XCTAssertEqual(PDFTextSearcher.countOccurrences("aaaa", "aa"), 2, "matches do not overlap")
        XCTAssertEqual(PDFTextSearcher.countOccurrences("abc", ""), 0)
        let text = String(repeating: "x", count: 100) + " the Invoice number\nis here " + String(repeating: "y", count: 100)
        let snippet = PDFTextSearcher.snippet(text, "invoice")
        XCTAssertTrue(snippet.hasPrefix("…"))
        XCTAssertTrue(snippet.hasSuffix("…"))
        XCTAssertTrue(snippet.contains("the Invoice number is here"))
        XCTAssertEqual(PDFTextSearcher.snippet("short text", "zzz"), "short text")
    }

    @MainActor
    func testSearchStatusText() {
        XCTAssertEqual(PdfViewerView.statusText([]), "No matches yet — type a word and tap →")
        let hits = [SearchHit(page: 0, snippet: "a", count: 2), SearchHit(page: 3, snippet: "b", count: 1)]
        XCTAssertEqual(PdfViewerView.statusText(hits), "3 match(es) on 2 page(s)")
    }

    @MainActor
    func testFindHighlightPieces() {
        let pieces = SampleFindView.pieces("Tap Save to keep your edits, or Edit later.", query: "edit")
        XCTAssertEqual(pieces.filter { $0.match }.map { $0.text }, ["edit", "Edit"])
        XCTAssertEqual(pieces.map { $0.text }.joined(), "Tap Save to keep your edits, or Edit later.")
        XCTAssertEqual(SampleFindView.pieces("abc", query: " ").count, 1)
    }

    @MainActor
    func testFormatBarHelpers() {
        XCTAssertNotNil(DocxFormatBar.highlightColor("Yellow"))
        XCTAssertNotNil(DocxFormatBar.highlightColor("lightGray"))
        XCTAssertNil(DocxFormatBar.highlightColor("none"))
        XCTAssertEqual(DocxFormatBar.highlights.map { DocxFormatBar.highlightTitle($0) },
                       ["No highlight", "Yellow", "Green", "Cyan", "Magenta", "LightGray"])
        XCTAssertEqual(DocxFormatBar.colors.count, 6)
        XCTAssertNotNil(Pal.color(hexString: "1A56DB"))
        XCTAssertNil(Pal.color(hexString: "auto"))
    }

    @MainActor
    func testToolLabelsAndRoutes() {
        XCTAssertEqual(AppModel.convertLabel(for: .docx), "Word → PDF")
        XCTAssertEqual(AppModel.convertLabel(for: .xlsx), "Excel → PDF")
        XCTAssertEqual(AppModel.convertLabel(for: .pptx), "PPT → PDF")
        XCTAssertEqual(AppModel.convertLabel(for: .txt), "Convert → PDF")
        XCTAssertTrue(AppModel.isLegacyName("Old letter.DOC"))
        XCTAssertFalse(AppModel.isLegacyName("letter.docx"))
        let app = AppModel()
        app.onTool("Merge files")
        XCTAssertEqual(app.screen, .pdfMerge)
        app.onTool("Split PDF")
        XCTAssertEqual(app.screen, .pdfSplit)
        app.onTool("Compress PDF")
        XCTAssertEqual(app.screen, .pdfCompress)
        app.onTool("Image → PDF")
        XCTAssertEqual(app.screen, .imageToPdf)
        app.onTool("Scan")
        XCTAssertEqual(app.screen, .cameraScan)
        app.onTool("Sign")
        XCTAssertEqual(app.screen, .signaturePad)
        app.signaturePadBack()
        XCTAssertEqual(app.screen, .home, "the Sign tool without a document goes back to Home")
        app.onTool("PDF → Word")
        XCTAssertTrue(app.showPdfToWordNote, "the note comes before any file is picked")
        app.onTool("Word → PDF")
        XCTAssertEqual(app.pickRequest?.extensions, ["docx", "doc"], "nothing is gated: the picker opens")
        app.cancelPick()
        XCTAssertNil(app.pickRequest)
        app.showToast("Saved")
        XCTAssertEqual(app.toast, "Saved")
    }

    @MainActor
    func testSignatureRouting() {
        let app = AppModel()
        let stroke = [CGPoint(x: 1, y: 1), CGPoint(x: 50, y: 20)]
        // PDF: after drawing, the signature has to be placed.
        app.signPdf(url: URL(fileURLWithPath: "/tmp/a.pdf"), page: 2)
        XCTAssertEqual(app.screen, .signaturePad)
        app.signaturePadDone(strokes: [stroke], width: 300, height: 200)
        XCTAssertEqual(app.screen, .placeSignature)
        XCTAssertEqual(app.pendingSignature?.canvasW, 300)
        app.placeSignatureCancel()
        XCTAssertEqual(app.screen, .signaturePad)
        XCTAssertNil(app.pendingSignature)
        app.signaturePadBack()
        XCTAssertEqual(app.screen, .liveDoc)
        XCTAssertNil(app.signRequest)
        // Nothing drawn and no document: Home.
        app.signaturePadDone(strokes: [], width: 0, height: 0)
        XCTAssertEqual(app.screen, .home)
        // A signature from a photo is placed in the same way, with the photo's own shape.
        app.signPdf(url: URL(fileURLWithPath: "/tmp/a.pdf"), page: 0)
        app.signaturePadDone(photo: Data([1, 2, 3]), width: 480, height: 160)
        XCTAssertEqual(app.screen, .placeSignature)
        XCTAssertEqual(app.pendingSignature?.photo, Data([1, 2, 3]))
        XCTAssertEqual(app.pendingSignature?.canvasH, 160)
    }

    @MainActor
    func testGalleryPicturesOpenImageToPdfAndBackGoesHome() {
        let app = AppModel()
        app.addSheetOpen = true
        app.openGalleryPictures([URL(fileURLWithPath: "/tmp/a.jpg")])
        XCTAssertEqual(app.screen, .imageToPdf)
        XCTAssertEqual(app.galleryPictures.count, 1)
        XCTAssertFalse(app.addSheetOpen, "the sheet belongs to Home")
        app.imageToPdfBack()
        XCTAssertEqual(app.screen, .home)
        app.onTool("Image → PDF")
        XCTAssertTrue(app.galleryPictures.isEmpty)
        app.imageToPdfBack()
        XCTAssertEqual(app.screen, .tools, "opened from Tools, Back goes to Tools")
    }
}
