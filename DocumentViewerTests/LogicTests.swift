import XCTest
import PDFKit
import UIKit
@testable import DocumentViewer

/// A fresh folder for a test.
enum TestFolder {
    static func make() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DocViewer-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    static func store() throws -> DocumentStore {
        let folder = try make()
        return DocumentStore(filesRoot: folder, databaseURL: folder.appendingPathComponent("document_viewer.json"))
    }

    static func defaults() -> UserDefaults {
        let name = "DocViewerTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}

enum TestText {
    /// Letters and digits only, in small letters: spacing and punctuation of extracted PDF text don't matter.
    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }
}

/// A transport that always fails, like a server that cannot be reached.
struct OfflineTransport: BackendTransport {
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        throw URLError(.cannotConnectToHost)
    }
}

/// A transport that answers every call with one status code and no body.
struct StatusTransport: BackendTransport {
    let code: Int
    func send(_ request: URLRequest) async throws -> (Data, Int) { (Data(), code) }
}

@MainActor
final class FormatTests: XCTestCase {
    func testJavaHashCodeMatchesJava() {
        XCTAssertEqual(JavaHash.hashCode(""), 0)
        XCTAssertEqual(JavaHash.hashCode("a"), 97)
        XCTAssertEqual(JavaHash.hashCode("hello"), 99162322)
        XCTAssertEqual(JavaHash.hashCode("documents/sample_text.txt"), JavaHash.hashCode("documents/sample_text.txt"))
        // Long strings wrap around like a Java int.
        XCTAssertEqual(JavaHash.hashCode("The quick brown fox jumps over the lazy dog"), -609428141)
        XCTAssertEqual(JavaHash.id(forPath: "a"), "97")
    }

    func testJavaDoubleToString() {
        XCTAssertEqual(JavaNumber.doubleString(25), "25.0")
        XCTAssertEqual(JavaNumber.doubleString(46.5), "46.5")
        XCTAssertEqual(JavaNumber.doubleString(0.125), "0.125")
        XCTAssertEqual(JavaNumber.doubleString(1937.5), "1937.5")
        XCTAssertEqual(JavaNumber.doubleString(100), "100.0")
        XCTAssertEqual(JavaNumber.doubleString(0.001), "0.001")
        XCTAssertEqual(JavaNumber.doubleString(0.0001), "1.0E-4")
        XCTAssertEqual(JavaNumber.doubleString(10_000_000), "1.0E7")
        XCTAssertEqual(JavaNumber.doubleString(12_345_678.9), "1.23456789E7")
        XCTAssertEqual(JavaNumber.doubleString(-2.5), "-2.5")
        XCTAssertEqual(JavaNumber.doubleString(0), "0.0")
    }

    func testSpreadsheetNumberText() {
        XCTAssertEqual(JavaNumber.cellString(2), "2")
        XCTAssertEqual(JavaNumber.cellString(12.5), "12.5")
        XCTAssertEqual(JavaNumber.cellString(-7), "-7")
        XCTAssertEqual(JavaNumber.cellString(46095), "46095")
    }

    func testFileUtils() {
        XCTAssertEqual(FileUtils.getFileSizeInMB(0), "0 B")
        XCTAssertEqual(FileUtils.getFileSizeInMB(500), "500 B")
        XCTAssertEqual(FileUtils.getFileSizeInMB(1024), "1 KB")
        XCTAssertEqual(FileUtils.getFileSizeInMB(1536), "1.5 KB")
        XCTAssertEqual(FileUtils.getFileSizeInMB(5 * 1024 * 1024), "5 MB")
        XCTAssertEqual(FileUtils.getFileNameWithoutExtension("report.final.docx"), "report.final")
        XCTAssertEqual(FileUtils.getFileNameWithoutExtension("noending"), "noending")
        XCTAssertEqual(FileUtils.getFileNameWithoutExtension(".hidden"), ".hidden")
        XCTAssertEqual(FileUtils.getFileExtension("report.final.docx"), "docx")
        XCTAssertEqual(FileUtils.getFileExtension("noending"), "")
    }

    func testDetailsFormats() {
        XCTAssertEqual(DocFormat.detailsSize(0), "0 B")
        XCTAssertEqual(DocFormat.detailsSize(1536), "1.5 KB")
        XCTAssertEqual(DocFormat.detailsSize(2 * 1024 * 1024), "2.00 MB")
        XCTAssertEqual(DocFormat.detailsSize(3 * 1024 * 1024 * 1024), "3.00 GB")
        XCTAssertEqual(DocFormat.detailsDate(0).count, 16)
        let item = DocItem(id: "1", fileName: "a.txt", fileType: .txt, size: 4096, lastModified: 0, filePath: "documents/a.txt")
        XCTAssertTrue(DocFormat.listSubtitle(item).hasPrefix("4 KB • "))
    }

    func testWordCount() {
        XCTAssertEqual(DocFormat.wordCount(""), 0)
        XCTAssertEqual(DocFormat.wordCount("   "), 0)
        XCTAssertEqual(DocFormat.wordCount("one two\nthree\t four "), 4)
    }

    func testFileTypeFollowsTheEnding() {
        XCTAssertEqual(DocFileType.detect("a.PDF"), .pdf)
        XCTAssertEqual(DocFileType.detect("a.docx"), .docx)
        XCTAssertEqual(DocFileType.detect("a.doc"), .doc)
        XCTAssertEqual(DocFileType.detect("a.xlsx"), .xlsx)
        XCTAssertEqual(DocFileType.detect("a.xls"), .xls)
        XCTAssertEqual(DocFileType.detect("a.pptx"), .pptx)
        XCTAssertEqual(DocFileType.detect("a.ppt"), .ppt)
        XCTAssertEqual(DocFileType.detect("a.txt"), .txt)
        for name in ["a.csv", "a.html", "a.md", "a.jpg", "a.png", "a.rtf", "a"] {
            XCTAssertEqual(DocFileType.detect(name), .unknown, name)
        }
        XCTAssertEqual(DocFileType.unknown.name, "UNKNOWN")
    }

    func testTargetFormatsPerKind() {
        XCTAssertEqual(ConversionEngine.availableFormats(for: .docx), ["PDF", "TXT"])
        XCTAssertEqual(ConversionEngine.availableFormats(for: .doc), ["PDF", "TXT"])
        XCTAssertEqual(ConversionEngine.availableFormats(for: .xlsx), ["PDF", "CSV"])
        XCTAssertEqual(ConversionEngine.availableFormats(for: .xls), ["PDF", "CSV"])
        XCTAssertEqual(ConversionEngine.availableFormats(for: .pptx), ["PDF"])
        XCTAssertEqual(ConversionEngine.availableFormats(for: .ppt), ["PDF"])
        XCTAssertEqual(ConversionEngine.availableFormats(for: .txt), ["PDF", "DOCX"])
        XCTAssertEqual(ConversionEngine.availableFormats(for: .pdf), ["DOCX", "TXT"])
        XCTAssertEqual(ConversionEngine.availableFormats(for: .unknown), ["PDF"])
        XCTAssertEqual(ConversionEngine.availableFormats(for: nil), ["PDF"])
    }

    func testCSVLine() {
        XCTAssertEqual(ConversionEngine.csvLine(["a", "b c", "1.5"]), "a,b c,1.5")
        XCTAssertEqual(ConversionEngine.csvLine(["a,b", "say \"hi\"", "two\nlines"]), "\"a,b\",\"say \"\"hi\"\"\",\"two\nlines\"")
    }

    func testSortOrders() {
        let a = DocItem(id: "a", fileName: "beta.txt", fileType: .txt, size: 10, lastModified: 300, filePath: "documents/beta.txt")
        let b = DocItem(id: "b", fileName: "Alpha.txt", fileType: .txt, size: 30, lastModified: 100, filePath: "documents/Alpha.txt")
        let c = DocItem(id: "c", fileName: "gamma.txt", fileType: .txt, size: 20, lastModified: 200, filePath: "documents/gamma.txt")
        XCTAssertEqual(FileListModel.sortDocuments([a, b, c], .recent).map { $0.id }, ["a", "c", "b"])
        // Capital letters come before small ones, as in Kotlin's string order.
        XCTAssertEqual(FileListModel.sortDocuments([a, b, c], .name).map { $0.id }, ["b", "a", "c"])
        XCTAssertEqual(FileListModel.sortDocuments([a, b, c], .size).map { $0.id }, ["b", "c", "a"])
        XCTAssertEqual(SortOption.allCases.map { $0.name }, ["RECENT", "NAME", "SIZE"])
    }

    func testTextEncodings() {
        XCTAssertEqual(DocumentTextLoader.decodeText(Data("plain".utf8)), "plain")
        XCTAssertEqual(DocumentTextLoader.decodeText(Data([0xEF, 0xBB, 0xBF, 0x68, 0x69])), "hi")
        XCTAssertEqual(DocumentTextLoader.decodeText(Data([0xFF, 0xFE, 0x68, 0x00, 0x69, 0x00])), "hi")
        // Windows-1252: "café".
        XCTAssertEqual(DocumentTextLoader.decodeText(Data([0x63, 0x61, 0x66, 0xE9])), "café")
        XCTAssertEqual(DocumentTextLoader.decodeText(Data()), "")
    }

    func testViewerPageCountAndLengthLimit() {
        XCTAssertEqual(DocumentTextLoader.pageCount(""), 1)
        XCTAssertEqual(DocumentTextLoader.pageCount(String(repeating: "a", count: 1799)), 1)
        XCTAssertEqual(DocumentTextLoader.pageCount(String(repeating: "a", count: 3600)), 2)
        XCTAssertEqual(DocumentTextLoader.pageCount(String(repeating: "a", count: 9100)), 5)
        let long = String(repeating: "x", count: DocumentTextLoader.displayLimit + 500)
        XCTAssertEqual(DocumentTextLoader.displayText(long).count, DocumentTextLoader.displayLimit)
        XCTAssertEqual(DocumentTextLoader.displayText("short"), "short")
    }

    func testConstantsMatchAndroid() {
        XCTAssertEqual(BackendConfig.baseURL, "http://178.105.240.223/api/")
        XCTAssertEqual(AppBuildConfig.versionName, "1.0.0")
        XCTAssertEqual(AppConstants.maxUndoStackSize, 50)
        XCTAssertEqual(AppConstants.searchDebounceMs, 300)
        XCTAssertEqual(EditorView.fontSizes, [10, 12, 14, 16, 18, 20, 24, 28, 32])
        XCTAssertEqual(SettingsView.themes, ["Light", "Dark", "System"])
        XCTAssertEqual(ImportChoice.allCases.map { $0.title },
                       ["Browse Files", "Select Multiple", "Cloud Storage", "From Gallery", "Scan Document", "Create New"])
        XCTAssertEqual(ImportChoice.cloudStorage.subtitle, "Google Drive, OneDrive, Dropbox (via system picker)")
    }
}

final class RichTextStateTests: XCTestCase {
    private func type(_ state: RichTextState, _ added: String) {
        let old = state.textFieldValue
        let text = old.text + added
        let end = text.utf16.count
        state.onTextChange(RichTextValue(text, selectionStart: end, selectionEnd: end))
    }

    func testTypingWithActiveBoldMakesABoldSpan() {
        let state = RichTextState()
        state.setInitialText("plain ")
        state.select(6, 6)
        state.toggleBold()
        XCTAssertTrue(state.activeBold)
        type(state, "bold")
        XCTAssertEqual(state.spans, [FormattingSpan(start: 6, end: 10, isBold: true)])
        XCTAssertEqual(state.textFieldValue.text, "plain bold")
        XCTAssertEqual(state.getWordCount(), 2)
        XCTAssertEqual(state.getCharCount(), 10)
    }

    func testSelectionTogglesFormatTheRange() {
        let state = RichTextState()
        state.setInitialText("one two three")
        state.select(4, 7)
        state.toggleItalic()
        XCTAssertEqual(state.spans, [FormattingSpan(start: 4, end: 7, isItalic: true)])
        // With a selection the active flags stay as they were.
        XCTAssertFalse(state.activeItalic)
        state.toggleUnderline()
        // As in the Android class, a new toggle replaces the span of the range.
        XCTAssertEqual(state.spans, [FormattingSpan(start: 4, end: 7, isUnderline: true)])
        state.setFontSize(24)
        XCTAssertEqual(state.spans, [FormattingSpan(start: 4, end: 7, fontSize: 24)])
        XCTAssertEqual(state.visibleSpans().count, 1)
    }

    func testCollapsedSelectionSetsTheActiveFlags() {
        let state = RichTextState()
        state.setInitialText("abc")
        state.select(1, 1)
        state.toggleItalic()
        state.toggleUnderline()
        state.setFontSize(18)
        XCTAssertTrue(state.activeItalic)
        XCTAssertTrue(state.activeUnderline)
        XCTAssertEqual(state.activeFontSize, 18)
        XCTAssertTrue(state.spans.isEmpty)
        XCTAssertFalse(state.canUndo, "flags are not undo steps")
    }

    func testInsertBeforeASpanShiftsIt() {
        let state = RichTextState()
        state.setInitialText("abcdef")
        state.select(3, 6)
        state.toggleBold()
        // Type "XX" at the start.
        state.onTextChange(RichTextValue("XXabcdef", selectionStart: 2, selectionEnd: 2))
        XCTAssertEqual(state.spans, [FormattingSpan(start: 5, end: 8, isBold: true)])
        // Type inside the span: it grows.
        state.onTextChange(RichTextValue("XXabcdYef", selectionStart: 7, selectionEnd: 7))
        XCTAssertEqual(state.spans.first?.start, 5)
        XCTAssertEqual(state.spans.first?.end, 9)
    }

    func testDeleteShrinksAndRemovesSpans() {
        let state = RichTextState()
        state.setInitialText("abcdef")
        state.select(2, 4)
        state.toggleBold()
        // Delete "a" (before the span): it moves left.
        state.onTextChange(RichTextValue("bcdef", selectionStart: 0, selectionEnd: 0))
        XCTAssertEqual(state.spans, [FormattingSpan(start: 1, end: 3, isBold: true)])
        // Delete the two bold letters: the span is gone.
        state.onTextChange(RichTextValue("bef", selectionStart: 1, selectionEnd: 1))
        XCTAssertTrue(state.spans.isEmpty)
    }

    func testCursorInsideASpanTakesItsFormatting() {
        let state = RichTextState()
        state.setInitialText("abcdef")
        state.select(2, 4)
        state.toggleBold()
        state.select(3, 3)
        XCTAssertTrue(state.activeBold)
        XCTAssertFalse(state.activeItalic)
    }

    func testUndoAndRedo() {
        let state = RichTextState()
        state.setInitialText("")
        type(state, "a")
        type(state, "b")
        XCTAssertTrue(state.canUndo)
        XCTAssertFalse(state.canRedo)
        state.undo()
        XCTAssertEqual(state.textFieldValue.text, "a")
        XCTAssertTrue(state.canRedo)
        state.redo()
        XCTAssertEqual(state.textFieldValue.text, "ab")
        state.undo()
        type(state, "c")
        XCTAssertFalse(state.canRedo, "typing after an undo clears redo")
        XCTAssertEqual(state.textFieldValue.text, "ac")
        // A formatting change with a selection is an undo step too.
        state.select(0, 2)
        state.toggleBold()
        XCTAssertEqual(state.spans.count, 1)
        state.undo()
        XCTAssertTrue(state.spans.isEmpty)
    }

    func testUndoKeepsFiftySteps() {
        let state = RichTextState()
        state.setInitialText("")
        for _ in 0..<60 { type(state, "x") }
        XCTAssertEqual(state.undoDepth, 50)
        for _ in 0..<50 { state.undo() }
        XCTAssertFalse(state.canUndo)
        XCTAssertEqual(state.textFieldValue.text, String(repeating: "x", count: 10))
        state.undo()
        XCTAssertEqual(state.textFieldValue.text.count, 10)
    }

    func testSetInitialTextClearsEverything() {
        let state = RichTextState()
        state.setInitialText("abc")
        state.select(0, 3)
        state.toggleBold()
        state.setInitialText("new")
        XCTAssertTrue(state.spans.isEmpty)
        XCTAssertFalse(state.canUndo)
        XCTAssertFalse(state.canRedo)
    }

    func testToDocxParagraphsOnePerLine() {
        let state = RichTextState()
        state.setInitialText("Title\nbody line\n\nlast")
        state.select(0, 5)
        state.toggleBold()
        state.select(6, 15)
        state.setFontSize(20)
        let paragraphs = state.toDocxParagraphs()
        XCTAssertEqual(paragraphs.map { $0.text }, ["Title", "body line", "", "last"])
        XCTAssertEqual(paragraphs.map { $0.isBold }, [true, false, false, false])
        XCTAssertEqual(paragraphs.map { $0.fontSize }, [12, 20, 12, 12])
        XCTAssertEqual(paragraphs.map { $0.alignment }, ["LEFT", "LEFT", "LEFT", "LEFT"])
        let empty = RichTextState()
        XCTAssertEqual(empty.toDocxParagraphs(), [DocxParagraph(text: "")])
    }

    func testRichTextSavedAsWordFileComesBackWithFormatting() throws {
        let state = RichTextState()
        state.setInitialText("")
        state.toggleBold()
        type(state, "Bold heading")
        state.toggleBold()
        type(state, "\nplain line")
        state.select(13, 23)
        state.toggleUnderline()
        let url = try TestFolder.make().appendingPathComponent("rich.docx")
        XCTAssertTrue(DocxWriter.write(url: url, paragraphs: state.toDocxParagraphs()))
        let reopened = DocxParser.parse(url: url)
        XCTAssertEqual(reopened.paragraphs.map { $0.text }, ["Bold heading", "plain line"])
        XCTAssertEqual(reopened.paragraphs.map { $0.isBold }, [true, false])
        XCTAssertEqual(reopened.paragraphs.map { $0.isUnderline }, [false, true])
        // Opening the file in the rich text model again gives the same spans.
        let again = RichTextState()
        again.setInitialParagraphs(reopened.paragraphs)
        XCTAssertEqual(again.textFieldValue.text, "Bold heading\nplain line")
        XCTAssertEqual(again.toDocxParagraphs().map { $0.isBold }, [true, false])
        XCTAssertEqual(again.toDocxParagraphs().map { $0.isUnderline }, [false, true])
    }
}
