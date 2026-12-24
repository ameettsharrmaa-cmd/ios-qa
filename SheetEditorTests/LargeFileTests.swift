import XCTest
import PDFKit
@testable import SheetEditor

/// Big-file stress tests: every file operation, both directions, on a 3-sheet workbook of about 1M cells
/// (a 100,000-row x 10-column "Data" sheet with numbers, text, dates, booleans, styles and ~20,000 formulas,
/// plus a 20,000-row "Archive" sheet) and a ~20 MB CSV. Each step prints a "LARGE:" line with time and peak
/// memory, and fails if memory grows past `limitMB` (an iPhone kills apps at roughly 1.5–3 GB) or the step
/// is slower than its time limit (limits are for a Debug build on an M2 simulator).
final class LargeFileTests: XCTestCase {

    private let limitMB = 700
    /// Full recalculation of the 100k-row sheet. Was 20 s; running totals now share cached column sums
    /// (no longer quadratic), and the limit is 1.5x because CI's Intel macOS runners are slower than an M2.
    private let recalcSeconds: Double = 30
    static let dataRows = 100_000
    static let archiveRows = 20_000
    static let headers = ["ID", "Amount", "Name", "Date", "Flag", "Price", "Note", "Pct", "Calc", "Region"]
    private static var cachedWorkbook: Workbook?
    private static var cachedXLSX: Data?

    // MARK: Memory sampling

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    private final class Sampler {
        private let lock = NSLock()
        private var running = true
        private var peakMB = 0
        let baseMB = LargeFileTests.footprintMB()

        init() {
            Thread.detachNewThread { [self] in
                while true {
                    let now = LargeFileTests.footprintMB()
                    lock.lock()
                    peakMB = max(peakMB, now)
                    let go = running
                    lock.unlock()
                    if !go { return }
                    usleep(15_000)
                }
            }
        }

        func stop() -> Int {
            let now = LargeFileTests.footprintMB()
            lock.lock(); running = false; peakMB = max(peakMB, now); let p = peakMB; lock.unlock()
            return max(0, p - baseMB)
        }
    }

    private func check(_ name: String, _ sampler: Sampler, _ start: Date, _ maxSeconds: Double, _ detail: String) {
        let grew = sampler.stop()
        let secs = Date().timeIntervalSince(start)
        print(String(format: "LARGE: %@ | %.1fs | +%d MB peak | %@", name, secs, grew, detail))
        XCTAssertLessThan(grew, limitMB, "\(name) used +\(grew) MB")
        XCTAssertLessThan(secs, maxSeconds, "\(name) took \(secs) s")
    }

    @discardableResult
    private func track<T>(_ name: String, maxSeconds: Double, _ body: () throws -> T,
                          detail: (T) -> String = { _ in "" }) rethrows -> T {
        let s = Sampler(), t = Date()
        let r = try autoreleasepool { try body() }
        check(name, s, t, maxSeconds, detail(r))
        return r
    }

    @discardableResult
    private func trackAsync<T>(_ name: String, maxSeconds: Double, _ body: () async throws -> T,
                               detail: (T) -> String = { _ in "" }) async rethrows -> T {
        let s = Sampler(), t = Date()
        let r = try await body()
        check(name, s, t, maxSeconds, detail(r))
        return r
    }

    // MARK: Inputs

    /// Formula in column I (index 8) of data row `r`: on every 5th row, cycling SUM, AVERAGE, IF and ROUND,
    /// and a running total of column A on every 1000th row.
    static func formula(row r: Int) -> String? {
        guard r % 5 == 0 else { return nil }
        let n = r + 1
        if r % 1000 == 0 { return "=SUM(A$2:A\(n))" }
        switch (r / 5) % 4 {
        case 0: return "=SUM(A\(n):B\(n))"
        case 1: return "=AVERAGE(B\(max(2, n - 9)):B\(n))"
        case 2: return "=IF(A\(n)>50000,\"high\",\"low\")"
        default: return "=ROUND(B\(n)*F\(n),2)"
        }
    }

    static func amount(_ r: Int) -> Double { Double(r % 1000) + 0.25 }
    static func price(_ r: Int) -> Double { Double(r % 500) + 0.5 }

    /// What `formula(row:)` must evaluate to, computed the same way (same summation order) without the engine.
    static func expected(row r: Int) -> FormulaValue? {
        guard r % 5 == 0 else { return nil }
        if r % 1000 == 0 { return .number(Double(r * (r + 1) / 2)) }
        switch (r / 5) % 4 {
        case 0: return .number(0 + Double(r) + amount(r))
        case 1:
            let values = (max(1, r - 9)...r).map(amount)
            return .number(values.reduce(0, +) / Double(values.count))
        case 2: return .text(r > 50000 ? "high" : "low")
        default: return .number(FormulaEvaluator.round(amount(r) * price(r), 2))
        }
    }

    static func formulaRowCount(_ rows: Int) -> Int { (rows - 1) / 5 }

    static func makeSheet(name: String, rows: Int) -> Sheet {
        var sheet = Sheet(name: name)
        let header = CellStyle(bold: true, fillColor: "DCFCE7")
        let date = CellStyle(format: .date)
        let money = CellStyle(format: .currency)
        let moneyBold = CellStyle(bold: true, format: .currency)
        let pct = CellStyle(format: .percent, alignment: .right)
        let red = CellStyle(textColor: "B91C1C")
        for (c, h) in headers.enumerated() { sheet.cells[CellRef(row: 0, col: c)] = Cell(input: h, style: header) }
        for r in 1..<rows {
            sheet.cells[CellRef(row: r, col: 0)] = Cell(input: "\(r)")
            sheet.cells[CellRef(row: r, col: 1)] = Cell(input: String(amount(r)))
            sheet.cells[CellRef(row: r, col: 2)] = Cell(input: "Item \(r)")
            sheet.cells[CellRef(row: r, col: 3)] = Cell(input: "\(45000 + r % 3000)", style: date)
            sheet.cells[CellRef(row: r, col: 4)] = Cell(input: r % 2 == 0 ? "TRUE" : "FALSE")
            sheet.cells[CellRef(row: r, col: 5)] = Cell(input: String(price(r)), style: r % 10 == 0 ? moneyBold : money)
            if r % 5 == 0 {
                sheet.cells[CellRef(row: r, col: 6)] = Cell(input: "Note <\(r)> & \"quoted\", ok", style: red)
            }
            sheet.cells[CellRef(row: r, col: 7)] = Cell(input: String((Double(r % 100) + 0.5) / 100), style: pct)
            if let f = formula(row: r) { sheet.cells[CellRef(row: r, col: 8)] = Cell(input: f) }
            sheet.cells[CellRef(row: r, col: 9)] = Cell(input: "Region \(r % 7)")
        }
        sheet.colWidths[2] = 150
        sheet.rowCount = min(Sheet.maxRowCount, rows + 50)
        return sheet
    }

    static func workbook() -> Workbook {
        if let wb = cachedWorkbook { return wb }
        var notes = Sheet(name: "Notes & Ünïcødé")
        notes.cells[CellRef(row: 0, col: 0)] = Cell(input: "Large file test ✓", style: CellStyle(bold: true))
        notes.cells[CellRef(row: 1, col: 0)] = Cell(input: "=SUM(B1:B3)")
        for i in 0..<3 { notes.cells[CellRef(row: i, col: 1)] = Cell(input: "\(i + 1)") }
        notes.colWidths[0] = 200
        let wb = Workbook(name: "Large", sheets: [makeSheet(name: "Data", rows: dataRows),
                                                  makeSheet(name: "Archive", rows: archiveRows), notes])
        cachedWorkbook = wb
        return wb
    }

    static func xlsx() -> Data {
        if let d = cachedXLSX { return d }
        let d = XLSXWriter.write(workbook())
        cachedXLSX = d
        return d
    }

    static let lorem = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua"
    static let cities = ["Mumbai", "Delhi", "London", "New York", "São Paulo", "Tokyo", "Zürich"]

    /// ~20 MB of CSV: 100,000 rows x 10 columns with quoted commas, doubled quotes, line breaks inside
    /// quotes and empty fields. Written by hand (LF line ends), not with the app's CSV writer.
    static func bigCSV() -> (text: String, rows: [[String]]) {
        var rows: [[String]] = [["id", "amount", "customer", "date", "order", "memo", "description", "city", "score", "tag"]]
        rows.reserveCapacity(dataRows)
        for r in 1..<dataRows {
            rows.append([
                "\(r)",
                String(Double(r % 997) + 0.75),
                "Customer \(r)",
                String(format: "2026-%02d-%02d", r % 12 + 1, r % 28 + 1),
                "Order \(r), shipped \"fast\"",
                r % 50 == 0 ? "Line one\nLine two \(r)" : "Single line \(r)",
                lorem + " #\(r)",
                cities[r % cities.count],
                "\(r * 37 % 100_000)",
                r % 3 == 0 ? "" : "tag-\(r % 13)",
            ])
        }
        func quoted(_ s: String) -> String {
            s.contains(",") || s.contains("\"") || s.contains("\n")
                ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        var text = ""
        text.reserveCapacity(26_000_000)
        for row in rows {
            text += row.map(quoted).joined(separator: ",")
            text += "\n"
        }
        return (text, rows)
    }

    static func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }

    // MARK: Comparisons (first few problems only, so a failure doesn't print a million lines)

    static func formulaMismatches(rows: Int, value: (CellRef) -> FormulaValue) -> [String] {
        var bad: [String] = []
        for r in 1..<rows {
            guard let want = expected(row: r) else { continue }
            let got = value(CellRef(row: r, col: 8))
            if got != want {
                bad.append("I\(r + 1): \(got) != \(want)")
                if bad.count >= 5 { break }
            }
        }
        return bad
    }

    static func cellDifferences(_ a: Sheet, _ b: Sheet) -> [String] {
        var bad: [String] = []
        if a.cells.count != b.cells.count { bad.append("cell count \(a.cells.count) != \(b.cells.count)") }
        for (ref, cell) in a.cells {
            if let other = b.cells[ref] {
                if other.input != cell.input { bad.append("\(ref.name) input \(other.input) != \(cell.input)") }
                if other.style != cell.style { bad.append("\(ref.name) style \(other.style) != \(cell.style)") }
            } else {
                bad.append("\(ref.name) missing")
            }
            if bad.count >= 5 { break }
        }
        return bad
    }

    /// Compares what every cell of `a`'s used range shows with what the same cell of `b` shows.
    static func displayDifferences(_ a: Sheet, _ ca: Calculator, _ b: Sheet, _ cb: Calculator) -> [String] {
        guard let used = a.usedRange else { return ["empty sheet"] }
        var bad: [String] = []
        for r in 0...used.bottom {
            for c in 0...used.right {
                let ref = CellRef(row: r, col: c)
                let x = CellFormatter.display(ca.value(at: ref), format: a.style(ref).format)
                let y = CellFormatter.display(cb.value(at: ref), format: b.style(ref).format)
                if x != y {
                    bad.append("\(ref.name): \(y) != \(x)")
                    if bad.count >= 5 { return bad }
                }
            }
        }
        return bad
    }

    static func firstDifference(_ a: [[String]], _ b: [[String]]) -> String {
        if a.count != b.count { return "row count \(a.count) vs \(b.count)" }
        for i in a.indices where a[i] != b[i] { return "row \(i): \(a[i]) vs \(b[i])" }
        return "none"
    }

    // MARK: Model and formulas

    func testLargeWorkbookIsBuilt() {
        let wb = track("build 3-sheet workbook", maxSeconds: 60, { Self.workbook() },
                       detail: { "\($0.sheets.map(\.cells.count)) cells" })
        // Header + 8 cells per row + a note and a formula on every 5th row.
        XCTAssertEqual(wb.sheets[0].cells.count, 10 + 8 * (Self.dataRows - 1) + 2 * Self.formulaRowCount(Self.dataRows))
        XCTAssertEqual(wb.sheets[0].cells.values.filter(\.isFormula).count, 19_999)
        XCTAssertEqual(wb.sheets[0].usedRange, CellRange(top: 0, left: 0, bottom: Self.dataRows - 1, right: 9))
        XCTAssertEqual(Sheet.maxRowCount, Self.dataRows, "a 100k-row file must open without losing rows")
    }

    func testRecalculate100kRowSheet() {
        let sheet = Self.workbook().sheets[0]
        let calc = track("recalculate 100k rows / 20k formulas", maxSeconds: recalcSeconds, { Calculator(sheet: sheet) },
                         detail: { _ in "\(sheet.cells.count) cells" })
        XCTAssertEqual(Self.formulaMismatches(rows: Self.dataRows, value: calc.value(at:)), [])
        XCTAssertEqual(calc.value(at: CellRef(row: 2, col: 4)), .bool(true))
        XCTAssertEqual(calc.value(at: CellRef(row: 99_999, col: 2)), .text("Item 99999"))
        XCTAssertEqual(calc.value(at: CellRef(row: 99_000, col: 8)), .number(Double(99_000 * 99_001 / 2)))
    }

    func testIncrementalEditsOnLargeSheet() {
        let calc = Calculator(sheet: Self.workbook().sheets[0])

        // A2 feeds the 99 running totals (=SUM(A$2:An)); nothing else may be recalculated.
        let a2 = track("edit A2 → 99 running totals", maxSeconds: 2,
                       { calc.update(CellRef(row: 1, col: 0), input: "1001") }, detail: { "\($0.count) cells" })
        XCTAssertEqual(a2.count, 100)
        XCTAssertEqual(calc.value(at: CellRef(row: 1000, col: 8)), .number(500_500 + 1000))
        XCTAssertEqual(calc.value(at: CellRef(row: 99_000, col: 8)), .number(Double(99_000 * 99_001 / 2 + 1000)))

        // B501 is read by =SUM(A501:B501) and by =AVERAGE(B497:B506).
        let b501 = track("edit B501 → 2 formulas", maxSeconds: 2,
                         { calc.update(CellRef(row: 500, col: 1), input: "7.25") }, detail: { "\($0.count) cells" })
        XCTAssertEqual(b501, [CellRef(row: 500, col: 1), CellRef(row: 500, col: 8), CellRef(row: 505, col: 8)])
        XCTAssertEqual(calc.value(at: CellRef(row: 500, col: 8)), .number(500 + 7.25))

        // A new formula and deleting one.
        calc.update(CellRef(row: 3, col: 10), input: "=SUM(A2:A100000)")
        XCTAssertEqual(calc.value(at: CellRef(row: 3, col: 10)), .number(Double(99_999 * 100_000 / 2 + 1000)))
        calc.update(CellRef(row: 3, col: 10), input: nil)
        XCTAssertEqual(calc.value(at: CellRef(row: 3, col: 10)), .empty)

        // Typing: 1,000 single-cell edits in a column no formula reads.
        track("1,000 single-cell edits", maxSeconds: 10, {
            for i in 0..<1_000 { calc.update(CellRef(row: 2 + i * 97, col: 9), input: "Edited \(i)") }
        })
        XCTAssertEqual(calc.value(at: CellRef(row: 2, col: 9)), .text("Edited 0"))
    }

    // MARK: XLSX

    func testXLSXRoundTripKeepsValuesAndFormulas() throws {
        let wb = Self.workbook()
        let data = track("model→XLSX (3 sheets)", maxSeconds: 90, { XLSXWriter.write(wb) }, detail: { Self.mb($0.count) })
        Self.cachedXLSX = data
        let back = try track("XLSX→model (3 sheets)", maxSeconds: 90, { try XLSXReader.read(data, name: "Large") },
                             detail: { "\($0.sheets.map(\.cells.count)) cells" })

        XCTAssertEqual(back.sheets.map(\.name), wb.sheets.map(\.name))
        for (a, b) in zip(wb.sheets, back.sheets) {
            XCTAssertEqual(Self.cellDifferences(a, b), [], a.name)
            XCTAssertEqual(b.colWidths, a.colWidths, a.name)
        }
        XCTAssertEqual(back.sheets[0].rowCount, Self.dataRows)
        let calc = track("recalculate re-opened Data sheet", maxSeconds: recalcSeconds, { Calculator(sheet: back.sheets[0]) })
        XCTAssertEqual(Self.formulaMismatches(rows: Self.dataRows, value: calc.value(at:)), [])
        let archive = Calculator(sheet: back.sheets[1])
        XCTAssertEqual(Self.formulaMismatches(rows: Self.archiveRows, value: archive.value(at:)), [])
        XCTAssertEqual(Calculator(sheet: back.sheets[2]).value(at: CellRef(row: 1, col: 0)), .number(6))
    }

    /// Excel writes DEFLATE-compressed parts; our writer stores them. Re-pack and read it the way an Excel file arrives.
    func testDeflatedXLSXLikeExcelWrites() throws {
        let stored = Self.xlsx()
        let zip = try ZipReader(data: stored)
        var writer = ZipWriter()
        try track("deflate XLSX parts", maxSeconds: 60, {
            for name in zip.order {
                let part = try zip.read(name)
                writer.add(name, data: part, deflate: true)
            }
        })
        let packed = writer.finish()
        XCTAssertLessThan(packed.count, stored.count / 3)
        let back = try track("deflated XLSX→model", maxSeconds: 90, { try XLSXReader.read(packed, name: "Packed") },
                             detail: { _ in "\(Self.mb(packed.count)) zipped, \(Self.mb(stored.count)) stored" })
        XCTAssertEqual(Self.cellDifferences(Self.workbook().sheets[0], back.sheets[0]), [])
        XCTAssertEqual(back.sheets.count, 3)
    }

    func testXLSXToCSVToXLSX() throws {
        let opened = try XLSXReader.read(Self.xlsx(), name: "Large")
        let sheet = opened.sheets[0]
        let calc = Calculator(sheet: sheet)
        let csv = track("XLSX sheet→CSV", maxSeconds: 60, { CSV.export(sheet, calc: calc) }, detail: { Self.mb($0.utf8.count) })
        let xlsx = track("CSV→XLSX", maxSeconds: 90, {
            XLSXWriter.write(Workbook(name: "From CSV", sheets: [CSV.sheet(from: CSV.parse(csv), name: "Data")]))
        }, detail: { Self.mb($0.count) })
        let reopened = try XLSXReader.read(xlsx, name: "From CSV").sheets[0]
        // CSV keeps what cells show (formula results, "$12.50", dates), so compare the displayed text.
        XCTAssertEqual(Self.displayDifferences(sheet, calc, reopened, Calculator(sheet: reopened)), [])
    }

    // MARK: CSV

    func testLarge20MBCSVBothWays() throws {
        let (text, rows) = Self.bigCSV()
        let data = Data(text.utf8)
        XCTAssertGreaterThan(data.count, 18_000_000)
        let wb = try track("CSV→sheet", maxSeconds: 60, {
            try SpreadsheetFile.workbook(from: data, kind: .csv, name: "Big CSV")
        }, detail: { "\(Self.mb(data.count)), \($0.sheets[0].cells.count) cells" })
        let sheet = wb.sheets[0]
        XCTAssertEqual(sheet.usedRange, CellRange(top: 0, left: 0, bottom: rows.count - 1, right: 9))
        XCTAssertEqual(sheet.input(CellRef(row: 1, col: 4)), "Order 1, shipped \"fast\"")
        XCTAssertEqual(sheet.input(CellRef(row: 50, col: 5)), "Line one\nLine two 50")
        XCTAssertEqual(sheet.input(CellRef(row: 99_999, col: 0)), "99999")

        let calc = Calculator(sheet: sheet)
        let exported = track("sheet→CSV", maxSeconds: 60, { CSV.export(sheet, calc: calc) }, detail: { Self.mb($0.utf8.count) })
        let parsed = CSV.parse(exported)
        XCTAssertTrue(parsed == rows, "CSV → sheet → CSV changed data: \(Self.firstDifference(parsed, rows))")

        // CSV → XLSX → CSV.
        let xlsx = track("CSV sheet→XLSX", maxSeconds: 90, { XLSXWriter.write(wb) }, detail: { Self.mb($0.count) })
        let reopened = try track("XLSX→sheet", maxSeconds: 90, { try XLSXReader.read(xlsx, name: "Big CSV") }).sheets[0]
        XCTAssertEqual(Self.cellDifferences(sheet, reopened), [])
        let again = CSV.export(reopened, calc: Calculator(sheet: reopened))
        XCTAssertTrue(again == exported, "CSV → XLSX → CSV changed the text")
    }

    // MARK: PDF

    func testPDFExportOf20kRowSheet() {
        let sheet = Self.workbook().sheets[1]
        let calc = Calculator(sheet: sheet)
        let pdf = track("sheet→PDF (20k rows)", maxSeconds: 180, { PDFExporter.render(sheet: sheet, calc: calc, title: "Large") },
                        detail: { Self.mb($0.count) })
        let doc = PDFDocument(data: pdf)
        let pages = doc?.pageCount ?? 0
        print("LARGE: PDF pages | \(pages)")
        XCTAssertGreaterThan(pages, Self.archiveRows / 60)
        XCTAssertTrue(doc?.page(at: 0)?.string?.contains("Item 1") == true)
    }

    // MARK: Editor (find, edit, undo, clear, paste, sort, export) and the library store

    @MainActor
    func testEditorOnLargeWorkbook() {
        let model = EditorModel(workbook: Self.workbook()) { _ in }

        let hits = track("find 'Item 9999' in 3 sheets", maxSeconds: 60, { model.find("Item 9999") },
                         detail: { "\($0.count) hits" })
        XCTAssertEqual(hits.count, 12, "Item 9999 and 99990–99999 on Data, Item 9999 on Archive")

        // Each edit copies the sheet for undo; memory must stay bounded however many edits are made.
        track("10 edits with undo on 1M cells", maxSeconds: 30, {
            for i in 0..<10 {
                XCTAssertEqual(model.commit("\(1 + i + 1)", at: CellRef(row: 1, col: 0), isPro: true), .saved)
            }
        })
        XCTAssertEqual(model.value(at: CellRef(row: 1000, col: 8)), .number(500_500 + 10))
        track("undo on 1M cells", maxSeconds: 30, { model.undo() })
        XCTAssertEqual(model.value(at: CellRef(row: 1, col: 0)), .number(10))
        XCTAssertTrue(model.canUndo)

        // Delete one cell: B6 feeds =AVERAGE(B2:B6) in I6.
        model.select(CellRef(row: 5, col: 1))
        track("clear 1 cell", maxSeconds: 3, { model.clearSelection() })
        let rest = (1...4).map(Self.amount)
        XCTAssertEqual(model.value(at: CellRef(row: 5, col: 8)), .number(rest.reduce(0, +) / 4))

        model.select(CellRef(row: 20, col: 1))
        let pasted = track("paste 4 cells", maxSeconds: 3, { model.paste("1\t2\n3\t4") })
        XCTAssertEqual(pasted, 4)
        XCTAssertEqual(model.value(at: CellRef(row: 20, col: 8)), .number(20 + 1), "=SUM(A21:B21) sees the pasted 1")

        let csv = track("editor CSV export", maxSeconds: 60, { model.csvData() }, detail: { Self.mb($0.count) })
        XCTAssertGreaterThan(csv.count, 5_000_000)
    }

    @MainActor
    func testSortLargeSheet() {
        let model = EditorModel(workbook: Self.workbook()) { _ in }
        let range = CellRange(top: 0, left: 0, bottom: Self.dataRows - 1, right: 9)
        track("sort 100k rows by ID, descending", maxSeconds: 90, {
            model.sort(by: 0, ascending: false, hasHeader: true, range: range)
        })
        XCTAssertEqual(model.sheet.input(CellRef(row: 0, col: 0)), "ID", "header stays")
        XCTAssertEqual(model.value(at: CellRef(row: 1, col: 0)), .number(99_999))
        // Formulas keep pointing at their own (moved) row.
        XCTAssertEqual(model.value(at: CellRef(row: 20, col: 8)), Self.expected(row: 99_980))
        XCTAssertEqual(model.value(at: CellRef(row: 10, col: 8)), .text("high"))
        // =SUM(A$2:A99001) moved from row 99001 to row 1001: it now sums the first 1000 sorted IDs.
        XCTAssertEqual(model.sheet.input(CellRef(row: 1000, col: 8)), "=SUM(A$2:A1001)")
        XCTAssertEqual(model.value(at: CellRef(row: 1000, col: 8)), .number(Double((99_000 + 99_999) * 1000 / 2)))
    }

    @MainActor
    func testStoreSavesAndLoadsLargeWorkbook() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("large-store-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let wb = Self.workbook()
        let store = WorkbookStore(directory: dir)
        let id = track("save workbook (JSON)", maxSeconds: 60, { store.add(wb) })
        let files = try FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent("Workbooks"),
                                                                includingPropertiesForKeys: [.fileSizeKey])
        let size = try files.first?.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        print("LARGE: saved workbook | \(Self.mb(size))")

        let reopened = track("reopen library", maxSeconds: 60, { WorkbookStore(directory: dir) })
        XCTAssertEqual(reopened.workbooks.first?.preview.first?.first, "ID")
        let loaded = track("load workbook (JSON)", maxSeconds: 60, { reopened.load(id) })
        XCTAssertEqual(loaded?.sheets.count, 3)
        for (a, b) in zip(wb.sheets, loaded?.sheets ?? []) {
            XCTAssertTrue(a.cells == b.cells, "\(a.name) changed: \(Self.cellDifferences(a, b))")
            XCTAssertEqual(a.colWidths, b.colWidths)
        }
    }
}
