import XCTest
@testable import DocumentViewer

/// The notepad: file names, the order of the journal, one file per day, notes, and what the editor may save by itself.
@MainActor
final class NotepadTests: XCTestCase {

    private func date(_ day: String) throws -> Date {
        try XCTUnwrap(NotepadNames.date(fromDayKey: day), day)
    }

    private func notepad(_ store: DocumentStore, _ day: String) throws -> NotepadStore {
        NotepadStore(documents: store, now: try date(day))
    }

    /// Saves as the editor does.
    private func write(_ text: String, into item: DocItem, of store: DocumentStore) {
        XCTAssertTrue(EditorSaver.save(text: text, to: store.url(for: item), type: item.fileType, bold: false, italic: false,
                                       underline: false, fontSize: 14, alignment: .left))
        store.fileWasSaved(item.id)
    }

    private func filesOnDisk(_ store: DocumentStore) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: store.documentsDir.path).sorted()
    }

    func testJournalFileNameFollowsTheLocalDate() throws {
        // 28 December 2026, 20:00 UTC: already the 29th in India, still the 28th in Los Angeles.
        let moment = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-28T20:00:00Z"))
        let india = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        let losAngeles = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        XCTAssertEqual(NotepadNames.dayKey(moment, timeZone: india), "2026-12-29")
        XCTAssertEqual(NotepadNames.dayKey(moment, timeZone: losAngeles), "2026-12-28")
        XCTAssertEqual(NotepadNames.dayKey(try date("2027-01-05")), "2027-01-05")
        XCTAssertEqual(NotepadNames.journalFileName(day: "2026-12-28"), "2026-12-28 Journal.docx")
        XCTAssertEqual(NotepadNames.journalDay(fromFileName: "2026-12-28 Journal.docx"), "2026-12-28")
        for other in ["2026-13-28 Journal.docx", "2026-02-30 Journal.docx", "Journal.docx", "My Journal.docx", "2026-12-28 Journal.pdf"] {
            XCTAssertNil(NotepadNames.journalDay(fromFileName: other), other)
        }
    }

    func testTodayIsFirstEvenWhenEmptyAndTheListIsNewestFirst() throws {
        let store = try TestFolder.store()
        XCTAssertEqual(try notepad(store, "2026-12-28").journalEntries(), [JournalEntry(day: "2026-12-28", item: nil)])
        // Made in a mixed order.
        for day in ["2026-12-20", "2025-12-31", "2026-12-27"] {
            _ = try notepad(store, day).openJournal(day: day)
        }
        _ = try store.addFile(data: Data("x".utf8), fileName: "Report.txt")
        let entries = try notepad(store, "2026-12-28").journalEntries()
        XCTAssertEqual(entries.map { $0.day }, ["2026-12-28", "2026-12-27", "2026-12-20", "2025-12-31"])
        XCTAssertNil(entries.first?.item)
        XCTAssertEqual(entries.last?.item?.fileName, "2025-12-31 Journal.docx")
        // A day later than today (the clock was set back) does not take the first place.
        XCTAssertEqual(try notepad(store, "2026-12-26").journalEntries().map { $0.day },
                       ["2026-12-26", "2026-12-27", "2026-12-20", "2025-12-31"])
    }

    func testSavingTwiceOnOneDayKeepsOneFile() throws {
        let store = try TestFolder.store()
        let first = try notepad(store, "2026-12-28").openJournal(day: "2026-12-28")
        write("Morning", into: first, of: store)
        let second = try notepad(store, "2026-12-28").openJournal(day: "2026-12-28")
        XCTAssertEqual(second.id, first.id)
        write("Morning\nEvening", into: second, of: store)
        XCTAssertEqual(store.documents.map { $0.fileName }, ["2026-12-28 Journal.docx"])
        XCTAssertEqual(try filesOnDisk(store), ["2026-12-28 Journal.docx"])
        let entry = try XCTUnwrap(try notepad(store, "2026-12-28").journalEntries().first)
        let item = try XCTUnwrap(entry.item)
        XCTAssertEqual(item.size, Int64(try Data(contentsOf: store.url(for: item)).count))
    }

    func testSavedPageReadsBackWithTheSameText() throws {
        let store = try TestFolder.store()
        let item = try notepad(store, "2026-12-28").openJournal(day: "2026-12-28")
        XCTAssertEqual(item.fileType, .docx)
        XCTAssertEqual(item.filePath, "documents/2026-12-28 Journal.docx")
        let text = "Planted two pear trees\n\nCost < 500 & \"worth it\"\nआज अच्छा दिन था"
        write(text, into: item, of: store)
        XCTAssertEqual(DocumentTextLoader.wordText(DocxParser.parse(url: store.url(for: item))), text)
        XCTAssertEqual(DocumentTextLoader.viewerText(url: store.url(for: item), type: item.fileType), text)
    }

    func testAPageWhoseRowWasLostIsNotOverwritten() throws {
        let store = try TestFolder.store()
        let item = try notepad(store, "2026-12-28").openJournal(day: "2026-12-28")
        write("Keep me", into: item, of: store)
        store.deleteAllDocuments()
        let again = try notepad(store, "2026-12-28").openJournal(day: "2026-12-28")
        XCTAssertEqual(DocumentTextLoader.editorText(url: store.url(for: again), type: again.fileType), "Keep me")
    }

    /// A renamed page keeps its id; a new page for the same day must not take its place in the list.
    func testANewPageAfterARenameKeepsBothDocuments() throws {
        let store = try TestFolder.store()
        let old = try notepad(store, "2026-12-28").openJournal(day: "2026-12-28")
        write("The old page", into: old, of: store)
        XCTAssertTrue(store.renameDocument(old.id, to: "Holiday.docx"))
        let new = try notepad(store, "2026-12-28").openJournal(day: "2026-12-28")
        XCTAssertNotEqual(new.id, old.id)
        XCTAssertEqual(Set(store.documents.map { $0.fileName }), Set(["Holiday.docx", "2026-12-28 Journal.docx"]))
        let kept = try XCTUnwrap(store.getDocument(old.id))
        XCTAssertEqual(DocumentTextLoader.editorText(url: store.url(for: kept), type: kept.fileType), "The old page")
    }

    func testNotesAreNamedListedAndFound() throws {
        let store = try TestFolder.store()
        let pad = try notepad(store, "2026-12-28")
        let shopping = try pad.createNote(title: "  Shopping list ")
        XCTAssertEqual(shopping.fileName, "Note Shopping list.docx")
        XCTAssertEqual(try pad.createNote(title: "Shopping list").fileName, "Note Shopping list (1).docx")
        XCTAssertEqual(try pad.createNote(title: "").fileName, "Note 2026-12-28.docx")
        XCTAssertEqual(try pad.createNote(title: "a/b: c").fileName, "Note a-b- c.docx")
        let long = try pad.createNote(title: String(repeating: "अ", count: 300))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: long).path))
        _ = try pad.openJournal(day: "2026-12-28")
        XCTAssertEqual(pad.notes().count, 5, "a journal page is not a note")

        XCTAssertEqual(pad.notes(matching: "SHOPPING", texts: [:]).count, 2)
        XCTAssertEqual(pad.notes(matching: "apples", texts: [shopping.id: "Oats and apples"]).map { $0.id }, [shopping.id])
        XCTAssertEqual(pad.notes(matching: " ", texts: [:]).count, 5)
        XCTAssertTrue(pad.notes(matching: "zebra", texts: [:]).isEmpty)
    }

    /// The editor saves by itself only over files this app wrote, and gives back their look.
    func testOnlyOwnNotepadPagesAreSavedByThemselves() throws {
        let store = try TestFolder.store()
        let item = try notepad(store, "2026-12-28").openJournal(day: "2026-12-28")
        let url = store.url(for: item)
        let empty = EditorContent.read(url: url, type: .docx, notepadPage: true)
        XCTAssertEqual(empty.text, "")
        XCTAssertNil(empty.style)
        XCTAssertTrue(empty.canAutosave)

        XCTAssertTrue(EditorSaver.save(text: "\nBold day", to: url, type: .docx, bold: true, italic: false, underline: true,
                                       fontSize: 20, alignment: .center))
        let page = EditorContent.read(url: url, type: .docx, notepadPage: true)
        XCTAssertEqual(page.text, "\nBold day")
        let style = try XCTUnwrap(page.style)
        XCTAssertTrue(style.isBold)
        XCTAssertFalse(style.isItalic)
        XCTAssertTrue(style.isUnderline)
        XCTAssertEqual(style.fontSize, 20)
        XCTAssertEqual(EditorContent.textAlignment(style.alignment), .center)
        XCTAssertFalse(EditorContent.read(url: url, type: .docx, notepadPage: false).canAutosave)

        // A Word file with one more part, as other programs write it; and a file that is no Word file.
        var zip = ZipWriter()
        zip.add("[Content_Types].xml", Data("<a/>".utf8))
        zip.add("_rels/.rels", Data("<a/>".utf8))
        zip.add("word/document.xml", Data(DocxWriter.documentXML([DocxParagraph(text: "From elsewhere")]).utf8))
        zip.add("word/styles.xml", Data("<a/>".utf8))
        try zip.finish().write(to: url)
        let foreign = EditorContent.read(url: url, type: .docx, notepadPage: true)
        XCTAssertEqual(foreign.text, "From elsewhere")
        XCTAssertFalse(foreign.canAutosave)
        try Data("broken".utf8).write(to: url)
        XCTAssertFalse(EditorContent.read(url: url, type: .docx, notepadPage: true).canAutosave)
    }
}
