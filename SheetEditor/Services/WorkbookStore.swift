import Foundation

/// What the library shows for a spreadsheet. Cached on disk, so drawing a card never loads the workbook.
struct WorkbookSummary: Identifiable, Hashable, Codable {
    let id: UUID
    let name: String
    let modified: Date
    let sheetCount: Int
    /// First rows/columns of the first sheet as displayed, for the library card.
    let grid: GridPreview
    let chart: ChartPreview?

    var preview: [[String]] { grid.rows.map { $0.map(\.text) } }
}

struct LegacyFile: Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    let modified: Date
    let bytes: Int64
}

enum StoreError: Error, LocalizedError {
    case limitReached

    var errorDescription: String? {
        "The free version holds \(WorkbookStore.freeLimit) spreadsheets. Upgrade to Pro for unlimited spreadsheets."
    }
}

enum ImportResult: Equatable {
    case workbook(UUID)
    case legacy(URL)
}

/// Workbooks are JSON files in Application Support; legacy .xls files are kept as-is for Quick Look.
/// Everything stays on the device.
@MainActor
final class WorkbookStore: ObservableObject {
    static let freeLimit = 3

    @Published private(set) var workbooks: [WorkbookSummary] = []
    @Published private(set) var legacyFiles: [LegacyFile] = []
    /// The newest version of a workbook that couldn't be written. Kept until a save works.
    private var unsaved: Workbook?
    /// Set when a save fails, so the user is told and can try again.
    @Published var showSaveError = false
    /// What was left out of the file opened last.
    @Published var importNote: String?

    let root: URL
    private var booksDir: URL { root.appendingPathComponent("Workbooks", isDirectory: true) }
    private var legacyDir: URL { root.appendingPathComponent("Legacy", isDirectory: true) }
    private var summariesDir: URL { root.appendingPathComponent("Summaries", isDirectory: true) }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init(directory: URL? = nil) {
        root = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("XLSSheets", isDirectory: true)
        let args = ProcessInfo.processInfo.arguments
        if directory == nil, args.contains("-resetData") { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: booksDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: summariesDir, withIntermediateDirectories: true)
        reload()
        if directory == nil, args.contains("-sampleData"), workbooks.isEmpty { seedSamples() }
    }

    func canAddWorkbook(isPro: Bool) -> Bool { isPro || workbooks.count < WorkbookStore.freeLimit }

    // MARK: Workbooks

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: booksDir, includingPropertiesForKeys: nil)) ?? []
        workbooks = files.filter { $0.pathExtension == "xlsheet" }
            .compactMap { url in cachedSummary(for: url) ?? rebuildSummary(for: url) }
            .sorted { $0.modified > $1.modified }

        let legacy = (try? FileManager.default.contentsOfDirectory(
            at: legacyDir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        legacyFiles = legacy.filter { $0.pathExtension.lowercased() == "xls" }.map { url in
            let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return LegacyFile(url: url, modified: v?.contentModificationDate ?? Date(), bytes: Int64(v?.fileSize ?? 0))
        }
        .sorted { $0.modified > $1.modified }
    }

    private func url(for id: UUID) -> URL { booksDir.appendingPathComponent(id.uuidString).appendingPathExtension("xlsheet") }

    func load(_ id: UUID) -> Workbook? {
        if let unsaved, unsaved.id == id { return unsaved }
        guard let data = try? Data(contentsOf: url(for: id)) else { return nil }
        return try? decoder.decode(Workbook.self, from: data)
    }

    /// Saves, or keeps the workbook in memory and tells the user. Returns whether it is on disk.
    @discardableResult
    func save(_ workbook: Workbook) -> Bool {
        do {
            try write(workbook)
            return true
        } catch {
            unsaved = workbook
            showSaveError = true
            return false
        }
    }

    /// Tries again after a failed save. Does nothing when everything is saved.
    func retrySave() {
        if let unsaved { save(unsaved) }
    }

    private func write(_ workbook: Workbook) throws {
        var wb = workbook
        wb.modified = Date()
        // Streamed to disk: encoding a 1M-cell workbook in one go peaked at over 1 GB.
        do {
            try autoreleasepool { try WorkbookJSONWriter.write(wb, encoder: encoder, to: url(for: wb.id)) }
        } catch {
            let data = try encoder.encode(wb)
            try data.write(to: url(for: wb.id), options: [.atomic, .completeFileProtection])
        }
        let summary = WorkbookStore.summary(wb)
        writeSummary(summary)
        if let i = workbooks.firstIndex(where: { $0.id == wb.id }) { workbooks.remove(at: i) }
        workbooks.insert(summary, at: 0)
        if unsaved?.id == wb.id { unsaved = nil }
    }

    /// Adds a new workbook with a unique name. Callers check `canAddWorkbook` first.
    @discardableResult
    func add(_ workbook: Workbook) -> UUID {
        var wb = workbook
        wb.name = uniqueName(wb.name)
        save(wb)
        return wb.id
    }

    func rename(_ id: UUID, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, var wb = load(id) else { return }
        wb.name = uniqueName(name, excluding: id)
        save(wb)
    }

    func duplicate(_ id: UUID) -> UUID? {
        guard var wb = load(id) else { return nil }
        wb.id = UUID()
        wb.name = uniqueName(wb.name + " copy")
        return save(wb) ? wb.id : nil
    }

    func delete(_ id: UUID) {
        if unsaved?.id == id { unsaved = nil }
        try? FileManager.default.removeItem(at: url(for: id))
        try? FileManager.default.removeItem(at: summaryURL(for: id))
        workbooks.removeAll { $0.id == id }
    }

    func deleteLegacy(_ file: LegacyFile) {
        try? FileManager.default.removeItem(at: file.url)
        reload()
    }

    func uniqueName(_ base: String, excluding: UUID? = nil) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = trimmed.isEmpty ? "Untitled" : String(trimmed.prefix(80))
        let taken = Set(workbooks.filter { $0.id != excluding }.map { $0.name.lowercased() })
        if !taken.contains(clean.lowercased()) { return clean }
        var n = 2
        while taken.contains("\(clean) \(n)".lowercased()) { n += 1 }
        return "\(clean) \(n)"
    }

    func nextUntitledName() -> String { uniqueName("Untitled Spreadsheet") }

    // MARK: Import

    /// Imports a file picked in Files or opened from another app.
    func importFile(at url: URL, isPro: Bool) throws -> ImportResult {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let name = url.deletingPathExtension().lastPathComponent
        guard let kind = SpreadsheetFile.kind(of: data, fileExtension: url.pathExtension) else {
            throw SpreadsheetFile.OpenError.unknownFormat
        }
        switch kind {
        case .xls:
            if SpreadsheetFile.isPasswordProtected(data) { throw SpreadsheetFile.OpenError.passwordProtected }
            var target = legacyDir.appendingPathComponent(name).appendingPathExtension("xls")
            var n = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = legacyDir.appendingPathComponent("\(name) \(n)").appendingPathExtension("xls")
                n += 1
            }
            try data.write(to: target, options: [.atomic, .completeFileProtection])
            reload()
            return .legacy(target)
        case .xlsx, .csv:
            guard canAddWorkbook(isPro: isPro) else { throw StoreError.limitReached }
            var leftOut = Set<LeftOut>()
            var wb = try SpreadsheetFile.workbook(from: data, kind: kind, name: name, leftOut: &leftOut)
            wb.name = uniqueName(wb.name)
            try write(wb)
            importNote = LeftOut.message(leftOut)
            return .workbook(wb.id)
        }
    }

    // MARK: Helpers

    /// Runs on every autosave, so it looks at the first sheet's corner only.
    static func summary(_ wb: Workbook) -> WorkbookSummary {
        let sheet = wb.sheets.first
        return WorkbookSummary(id: wb.id, name: wb.name, modified: wb.modified, sheetCount: wb.sheets.count,
                               grid: sheet.map { GridPreview.make(sheet: $0) } ?? GridPreview.blank,
                               chart: sheet.flatMap { ChartPreview.make(sheet: $0) })
    }

    // MARK: Summary cache

    /// A summary with the size and date of the workbook file it was made from. If the file has changed
    /// since (or the format of the cache has), the summary is made again.
    private struct CachedSummary: Codable {
        static let currentVersion = 1
        let version: Int
        let bytes: Int
        let fileDate: Double
        let summary: WorkbookSummary
    }

    private func summaryURL(for id: UUID) -> URL {
        summariesDir.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    private func fileStamp(_ file: URL) -> (bytes: Int, date: Double)? {
        guard let info = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = info[.size] as? NSNumber, let date = info[.modificationDate] as? Date else { return nil }
        return (bytes: size.intValue, date: date.timeIntervalSinceReferenceDate)
    }

    private func cachedSummary(for bookURL: URL) -> WorkbookSummary? {
        guard let id = UUID(uuidString: bookURL.deletingPathExtension().lastPathComponent),
              let stamp = fileStamp(bookURL),
              let data = try? Data(contentsOf: summaryURL(for: id)),
              let cached = try? decoder.decode(CachedSummary.self, from: data),
              cached.version == CachedSummary.currentVersion, cached.summary.id == id,
              cached.bytes == stamp.bytes, abs(cached.fileDate - stamp.date) < 0.01 else { return nil }
        return cached.summary
    }

    /// Files saved before summaries were cached, or changed since: read the workbook once.
    private func rebuildSummary(for bookURL: URL) -> WorkbookSummary? {
        autoreleasepool { () -> WorkbookSummary? in
            guard let data = try? Data(contentsOf: bookURL),
                  let wb = try? decoder.decode(Workbook.self, from: data) else { return nil }
            let summary = WorkbookStore.summary(wb)
            writeSummary(summary)
            return summary
        }
    }

    private func writeSummary(_ summary: WorkbookSummary) {
        guard let stamp = fileStamp(url(for: summary.id)) else { return }
        let entry = CachedSummary(version: CachedSummary.currentVersion, bytes: stamp.bytes,
                                  fileDate: stamp.date, summary: summary)
        guard let data = try? encoder.encode(entry) else { return }
        try? data.write(to: summaryURL(for: summary.id), options: [.atomic, .completeFileProtection])
    }

    /// Demo workbooks for first-run QA and screenshots (launch argument -sampleData).
    private func seedSamples() {
        let budget = Templates.budget()
        save(Workbook(name: "Household Budget", sheets: budget.sheets))

        var sales = Sheet(name: "Q1")
        let rows: [[String]] = [
            ["Region", "Jan", "Feb", "Mar", "Total"],
            ["North", "12000", "13500", "14250", "=SUM(B2:D2)"],
            ["South", "9800", "10250", "11100", "=SUM(B3:D3)"],
            ["East", "15400", "14900", "16300", "=SUM(B4:D4)"],
            ["West", "8700", "9300", "10150", "=SUM(B5:D5)"],
            ["Total", "=SUM(B2:B5)", "=SUM(C2:C5)", "=SUM(D2:D5)", "=SUM(E2:E5)"],
        ]
        Templates.fill(&sales, rows)
        Templates.style(&sales, "A1:E1") { $0.bold = true; $0.fillColor = "DBEAFE" }
        Templates.style(&sales, "A6:E6") { $0.bold = true }
        save(Workbook(name: "Q1 Sales", sheets: [sales]))
    }
}
