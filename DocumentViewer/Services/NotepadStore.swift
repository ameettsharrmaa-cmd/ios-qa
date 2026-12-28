import Foundation

/// "Now" for the notepad. `-fakeToday 2026-12-28` fixes the day, so that tests do not depend on the calendar.
enum NotepadClock {
    static func now() -> Date {
        LaunchSetup.fakeToday ?? Date()
    }
}

/// File names of the notepad. Its pages are ordinary Word files in `documents/`:
/// `2026-12-28 Journal.docx` for a day, `Note <title>.docx` for a quick note.
enum NotepadNames {
    static let journalEnding = " Journal.docx"
    static let noteStart = "Note "
    static let noteEnding = ".docx"
    /// A file name holds 255 bytes; this leaves room for "Note ", " (12)" and the ending.
    static let maxTitleBytes = 180

    private static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    /// The day on the device's own calendar date, as "2026-12-28".
    static func dayKey(_ date: Date, timeZone: TimeZone = TimeZone.current) -> String {
        formatter("yyyy-MM-dd", timeZone).string(from: date)
    }

    /// Noon of the day "2026-12-28"; nil when the text is not a real day.
    /// (Noon, because in some time zones midnight is skipped when the clocks change.)
    static func date(fromDayKey key: String, timeZone: TimeZone = TimeZone.current) -> Date? {
        guard key.count == 10 else { return nil }
        guard let date = formatter("yyyy-MM-dd HH:mm", timeZone).date(from: key + " 12:00") else { return nil }
        return dayKey(date, timeZone: timeZone) == key ? date : nil
    }

    static func journalFileName(day: String) -> String {
        day + journalEnding
    }

    /// The day of a journal file, or nil for every other file.
    static func journalDay(fromFileName fileName: String) -> String? {
        guard fileName.hasSuffix(journalEnding) else { return nil }
        let day = String(fileName.dropLast(journalEnding.count))
        return date(fromDayKey: day) == nil ? nil : day
    }

    /// The title of a note file, or nil for every other file.
    static func noteTitle(fromFileName fileName: String) -> String? {
        guard fileName.hasPrefix(noteStart), fileName.hasSuffix(noteEnding) else { return nil }
        let withoutStart = String(fileName.dropFirst(noteStart.count))
        guard withoutStart.count > noteEnding.count else { return nil }
        return String(withoutStart.dropLast(noteEnding.count))
    }

    static func isNotepadFile(_ fileName: String) -> Bool {
        journalDay(fromFileName: fileName) != nil || noteTitle(fromFileName: fileName) != nil
    }

    /// A typed title without the characters a file name cannot hold, and not too long.
    static func cleanTitle(_ typed: String) -> String {
        var title = typed
        for bad in ["/", "\\", ":"] {
            title = title.replacingOccurrences(of: bad, with: "-")
        }
        title = title.components(separatedBy: CharacterSet.newlines).joined(separator: " ")
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while title.utf8.count > maxTitleBytes { title.removeLast() }
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Monday, 28 December 2026", in the order and language of the device.
    static func longDate(day: String) -> String {
        guard let date = date(fromDayKey: day) else { return day }
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMMyyyy")
        return formatter.string(from: date)
    }
}

/// One row of the daily journal. `item` is nil for today while nothing was opened yet.
struct JournalEntry: Identifiable, Equatable {
    let day: String
    let item: DocItem?

    var id: String { day }
}

/// The notepad's view of the app's document list. It keeps no list of its own: a page is a journal page or a
/// note because of its file name.
@MainActor
struct NotepadStore {
    let documents: DocumentStore
    /// "2026-12-28"
    let today: String

    init(documents: DocumentStore, now: Date) {
        self.documents = documents
        today = NotepadNames.dayKey(now)
    }

    /// Today first, also when it has no file; then the other days, newest first.
    func journalEntries() -> [JournalEntry] {
        var todayItem: DocItem?
        var others: [JournalEntry] = []
        for item in documents.documents {
            guard let day = NotepadNames.journalDay(fromFileName: item.fileName) else { continue }
            if day == today {
                todayItem = item
            } else {
                others.append(JournalEntry(day: day, item: item))
            }
        }
        // Days written as yyyy-MM-dd sort like text.
        others.sort { $0.day > $1.day }
        return [JournalEntry(day: today, item: todayItem)] + others
    }

    /// The page of a day. The Word file is made the first time; later the same file comes back.
    func openJournal(day: String) throws -> DocItem {
        let fileName = NotepadNames.journalFileName(day: day)
        if let item = documents.documents.first(where: { $0.fileName == fileName }) { return item }
        // The file is there but its row is lost: list it again, never write over it.
        if let item = documents.registerLocalFile(named: fileName) { return item }
        return try documents.createDocument(name: fileName, type: .docx)
    }

    /// The quick notes, last changed first.
    func notes() -> [DocItem] {
        documents.getAllDocuments().filter { NotepadNames.noteTitle(fromFileName: $0.fileName) != nil }
    }

    /// The notes with the searched words in the title or in the text (`texts`: note id to text).
    func notes(matching query: String, texts: [String: String]) -> [DocItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty { return notes() }
        return notes().filter { item in
            let title: String = NotepadNames.noteTitle(fromFileName: item.fileName) ?? ""
            let text: String = texts[item.id] ?? ""
            return title.localizedCaseInsensitiveContains(needle) || text.localizedCaseInsensitiveContains(needle)
        }
    }

    /// A new, empty note. Without a title it is named after today; a taken name gets " (1)", " (2)" ...
    func createNote(title: String) throws -> DocItem {
        let clean = NotepadNames.cleanTitle(title)
        let base = NotepadNames.noteStart + (clean.isEmpty ? today : clean)
        let fileName = documents.freeFileName(base: base, ending: "docx")
        return try documents.createDocument(name: fileName, type: .docx)
    }
}
