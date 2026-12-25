import SwiftUI
import UIKit

/// The open workbook: edits, selection, recalculation, undo and autosave.
@MainActor
final class EditorModel: ObservableObject {
    /// Not @Published: a published struct is read, copied and written back on every in-place change, so
    /// each edit copied the whole 1M-cell sheet. Every change bumps `revision` (published) instead.
    private(set) var workbook: Workbook
    @Published private(set) var sheetIndex = 0
    /// The cell typing goes into.
    @Published private(set) var active = CellRef(row: 0, col: 0)
    @Published private(set) var selection = CellRange(CellRef(row: 0, col: 0))
    /// Bumped whenever cells change so the grid redraws.
    @Published private(set) var revision = 0
    /// Bumped when the grid should scroll the active cell into view.
    @Published private(set) var revealToken = 0
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private var calculators: [UUID: Calculator] = [:]
    /// Clears and pastes up to this many cells update the calculator cell by cell instead of rebuilding it.
    static let incrementalLimit = 1_000
    private var undoStack: [UndoEntry] = []
    private var redoStack: [UndoEntry] = []
    static let undoLimit = 50
    private var saveTask: Task<Void, Never>?
    private let onSave: (Workbook) -> Void
    /// True when something changed after the last save.
    private var needsSave = false
    /// The file couldn't be read. Nothing is shown to edit, so an empty sheet never replaces the file.
    let isUnreadable: Bool
    /// The cells copied last, with their formulas and formats, and the text put on the clipboard for them.
    /// Shared by every open workbook, so a copy keeps its formulas when it is pasted into another file.
    private static var copied: CopiedCells?
    /// Formulas showing a saved value that read other sheets, or cells that aren't known. Made when first needed.
    private var outsideReaders: [UUID: [(CellRef, FormulaRewriter.OutsideReads)]]?

    private struct CopiedCells {
        let text: String
        let range: CellRange
        let cells: [CellRef: Cell]
        /// The workbook they came from.
        let owner: ObjectIdentifier
    }

    init(workbook: Workbook, isUnreadable: Bool = false, onSave: @escaping (Workbook) -> Void) {
        self.workbook = workbook
        self.isUnreadable = isUnreadable
        self.onSave = onSave
    }

    static func open(_ id: UUID, in store: WorkbookStore) -> EditorModel {
        guard let workbook = store.load(id), !workbook.sheets.isEmpty else {
            return EditorModel(workbook: .blank(name: "Spreadsheet"), isUnreadable: true) { _ in }
        }
        return EditorModel(workbook: workbook) { [weak store] wb in store?.save(wb) }
    }

    var sheet: Sheet { workbook.sheets[sheetIndex] }

    var calc: Calculator {
        if let c = calculators[sheet.id] { return c }
        let c = Calculator(sheet: sheet)
        calculators[sheet.id] = c
        return c
    }

    func calculator(for index: Int) -> Calculator {
        let s = workbook.sheets[index]
        if let c = calculators[s.id] { return c }
        let c = Calculator(sheet: s)
        calculators[s.id] = c
        return c
    }

    // MARK: Reading

    func input(at ref: CellRef) -> String { sheet.input(ref) }
    /// What the formula bar shows: the input, with the decimal sign of the user's region.
    func editText(at ref: CellRef) -> String { CellFormatter.editText(sheet.input(ref)) }
    func value(at ref: CellRef) -> FormulaValue { calc.value(at: ref) }

    func display(at ref: CellRef) -> String {
        CellFormatter.display(calc.value(at: ref), style: sheet.style(ref))
    }

    var activeStyle: CellStyle { sheet.style(active) }

    // MARK: Selection

    func select(_ ref: CellRef) {
        active = clamp(ref)
        selection = CellRange(active)
    }

    func select(_ range: CellRange, active anchor: CellRef? = nil) {
        let a = clamp(range.start), b = clamp(range.end)
        selection = CellRange(a, b)
        active = anchor.map(clamp) ?? selection.start
    }

    func selectColumn(_ col: Int) {
        let bottom = max((sheet.usedRange?.bottom ?? 0), 0)
        select(CellRange(CellRef(row: 0, col: col), CellRef(row: bottom, col: col)), active: CellRef(row: 0, col: col))
    }

    func selectRow(_ row: Int) {
        let right = max((sheet.usedRange?.right ?? 0), 0)
        select(CellRange(CellRef(row: row, col: 0), CellRef(row: row, col: right)), active: CellRef(row: row, col: 0))
    }

    /// Name box: "B7" or "A1:C9". Returns false for anything that isn't an address.
    @discardableResult
    func goTo(_ text: String) -> Bool {
        guard let range = CellRange(text.uppercased()) else { return false }
        ensureSize(range.end)
        select(range)
        revealToken += 1
        return true
    }

    func reveal() { revealToken += 1 }

    func moveActive(rows: Int, cols: Int) {
        let next = CellRef(row: max(0, active.row + rows), col: max(0, active.col + cols))
        ensureSize(next)
        select(next)
        revealToken += 1
    }

    private func clamp(_ r: CellRef) -> CellRef {
        CellRef(row: max(0, min(r.row, sheet.rowCount - 1)), col: max(0, min(r.col, sheet.colCount - 1)))
    }

    private func ensureSize(_ ref: CellRef) {
        guard ref.row >= sheet.rowCount - 1 || ref.col >= sheet.colCount - 1 else { return }
        workbook.sheets[sheetIndex].growToFit(ref)
        revision += 1
    }

    /// Called by the grid as the user scrolls towards the edge.
    func extend(rows: Bool, cols: Bool) {
        var s = workbook.sheets[sheetIndex]
        if rows { s.rowCount = min(Sheet.maxRowCount, s.rowCount + 100) }
        if cols { s.colCount = min(Sheet.maxColCount, s.colCount + 10) }
        guard s.rowCount != sheet.rowCount || s.colCount != sheet.colCount else { return }
        workbook.sheets[sheetIndex] = s
        revision += 1
    }

    // MARK: Editing

    enum CommitResult: Equatable { case unchanged, saved, needsPro }

    /// Stores what the user typed. "$12.50", "15%" and dates also set a matching number format.
    @discardableResult
    func commit(_ typed: String, at ref: CellRef, isPro: Bool) -> CommitResult {
        guard typed != sheet.input(ref), typed != editText(at: ref) else { return .unchanged }
        let text = FormulaRewriter.completed(typed)
        if Calculator.isFormula(text), !isPro {
            let locked = FormulaRewriter.functionNames(in: text).intersection(FormulaEvaluator.proFunctions)
            if !locked.isEmpty { return .needsPro }
        }
        let interpreted = CellFormatter.interpret(text)
        pushCellUndo([ref])
        // Changed in place: copying the sheet out and back made every keystroke copy all of its cells.
        let i = sheetIndex
        workbook.sheets[i].setInput(interpreted.input, at: ref)
        if let format = interpreted.format, workbook.sheets[i].style(ref).format == .general {
            var st = workbook.sheets[i].style(ref)
            st.format = format
            st.currency = interpreted.currency
            workbook.sheets[i].setStyle(st, at: ref)
        }
        markStale(calc.update(ref, input: interpreted.input))
        changed()
        return .saved
    }

    func clearSelection() {
        let i = sheetIndex
        let cleared = selection.cells.filter { workbook.sheets[i].cells[$0] != nil }
        let incremental = cleared.count <= EditorModel.incrementalLimit
        if incremental { pushCellUndo(cleared) } else { pushUndo() }
        for ref in cleared { workbook.sheets[i].cells.removeValue(forKey: ref) }
        // A few cells only recalculate their dependents; rebuilding re-evaluated every formula on each Delete.
        if incremental {
            let c = calc
            var read = Set<CellRef>()
            for ref in cleared { read.formUnion(c.update(ref, input: nil)) }
            markStale(read)
        } else {
            rebuildCalc()
            markStale(nil)
        }
        changed()
    }

    func applyStyle(_ change: (inout CellStyle) -> Void) {
        pushUndo()
        var s = workbook.sheets[sheetIndex]
        for ref in selection.cells {
            var st = s.style(ref)
            change(&st)
            s.setStyle(st, at: ref)
        }
        workbook.sheets[sheetIndex] = s
        changed()
    }

    // MARK: Rows and columns

    func insertRow(below: Bool) {
        apply(.insertRows(at: below ? selection.bottom + 1 : selection.top, count: 1))
        if !below { select(CellRef(row: active.row + 1, col: active.col)) }
    }

    func deleteRows() {
        let count = selection.rowCount
        guard sheet.rowCount > count else { return }
        apply(.deleteRows(at: selection.top, count: count))
        select(CellRef(row: selection.top, col: active.col))
    }

    func insertColumn(right: Bool) {
        apply(.insertColumns(at: right ? selection.right + 1 : selection.left, count: 1))
        if !right { select(CellRef(row: active.row, col: active.col + 1)) }
    }

    func deleteColumns() {
        let count = selection.colCount
        guard sheet.colCount > count else { return }
        apply(.deleteColumns(at: selection.left, count: count))
        select(CellRef(row: active.row, col: selection.left))
    }

    private func apply(_ edit: StructuralEdit) {
        pushUndo()
        if workbook.apply(edit, sheet: sheetIndex) { calculators = [:] }
        rebuildCalc()
        outsideReaders = nil
        // Saved values stay right when rows or columns are added; deleted cells may have been part of them.
        switch edit {
        case .deleteRows, .deleteColumns: markStale(nil)
        case .insertRows, .insertColumns: break
        }
        changed()
    }

    func setColumnWidth(_ col: Int, _ width: Double) {
        let w = max(Sheet.minColWidth, min(600, width.rounded()))
        guard w != sheet.width(of: col) else { return }
        pushUndo()
        workbook.sheets[sheetIndex].colWidths[col] = w
        changed()
    }

    func autoFitColumns() {
        pushUndo()
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        let bold = UIFont.boldSystemFont(ofSize: font.pointSize)
        for col in selection.left...selection.right {
            var widest: CGFloat = 0
            for (ref, cell) in sheet.cells where ref.col == col {
                let text = display(at: ref) as NSString
                let size = text.size(withAttributes: [.font: cell.style.bold ? bold : font])
                widest = max(widest, size.width)
            }
            workbook.sheets[sheetIndex].colWidths[col] = max(Sheet.minColWidth, min(400, Double(widest + 18).rounded()))
        }
        changed()
    }

    // MARK: Sheets

    func rename(to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != workbook.name else { return }
        pushUndo()
        workbook.name = String(clean.prefix(80))
        changed()
    }

    func selectSheet(_ index: Int) {
        guard index >= 0, index < workbook.sheets.count, index != sheetIndex else { return }
        sheetIndex = index
        select(CellRef(row: 0, col: 0))
        revision += 1
        revealToken += 1
    }

    func addSheet() {
        pushUndo()
        workbook.sheets.append(Sheet(name: workbook.nextSheetName()))
        sheetIndex = workbook.sheets.count - 1
        select(CellRef(row: 0, col: 0))
        changed()
        revealToken += 1
    }

    func duplicateSheet(_ index: Int) {
        pushUndo()
        var copy = workbook.sheets[index]
        copy.id = UUID()
        copy.name = workbook.nextSheetName(base: workbook.sheets[index].name + " ")
        workbook.sheets.insert(copy, at: index + 1)
        outsideReaders = nil
        sheetIndex = index + 1
        select(CellRef(row: 0, col: 0))
        changed()
    }

    func renameSheet(_ index: Int, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, index < workbook.sheets.count else { return }
        pushUndo()
        // Only names Excel accepts, and no two the same: formulas use the name to find the sheet.
        let others = workbook.sheets.enumerated().filter { $0.offset != index }.map(\.element.name)
        workbook.renameSheet(index, to: XLSXWriter.sheetNames(others + [clean]).last ?? clean)
        calculators = [:]
        outsideReaders = nil
        changed()
    }

    func deleteSheet(_ index: Int) {
        guard workbook.sheets.count > 1, index < workbook.sheets.count else { return }
        pushUndo()
        calculators.removeValue(forKey: workbook.sheets[index].id)
        workbook.sheets.remove(at: index)
        sheetIndex = min(sheetIndex, workbook.sheets.count - 1)
        select(CellRef(row: 0, col: 0))
        changed()
    }

    // MARK: Sort, find, clipboard

    func sort(by column: Int, ascending: Bool, hasHeader: Bool, range: CellRange) {
        pushUndo()
        let c = calc
        workbook.sheets[sheetIndex].sort(range, by: column, ascending: ascending, hasHeader: hasHeader) { c.value(at: $0) }
        rebuildCalc()
        outsideReaders = nil
        markStale(nil)
        changed()
    }

    /// The selection, or the used area when only one cell is selected.
    var workingRange: CellRange {
        if !selection.isSingleCell { return selection }
        return sheet.usedRange ?? selection
    }

    struct FindResult: Identifiable, Hashable {
        let sheetIndex: Int
        let sheetName: String
        let ref: CellRef
        let text: String
        var id: String { "\(sheetIndex)-\(ref.name)" }
    }

    func find(_ query: String) -> [FindResult] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        var out: [FindResult] = []
        for (i, s) in workbook.sheets.enumerated() {
            let c = calculator(for: i)
            for (ref, cell) in s.cells {
                let shown = CellFormatter.display(c.value(at: ref), style: cell.style)
                if shown.localizedCaseInsensitiveContains(q) || cell.input.localizedCaseInsensitiveContains(q) {
                    out.append(FindResult(sheetIndex: i, sheetName: s.name, ref: ref, text: shown))
                }
            }
        }
        return out.sorted { ($0.sheetIndex, $0.ref.row, $0.ref.col) < ($1.sheetIndex, $1.ref.row, $1.ref.col) }
    }

    func show(_ result: FindResult) {
        if result.sheetIndex != sheetIndex {
            sheetIndex = result.sheetIndex
            revision += 1
        }
        select(result.ref)
        revealToken += 1
    }

    /// Tab-separated text of the selection, like Excel puts on the clipboard.
    func copySelection() -> String {
        var rows: [[String]] = []
        for r in selection.top...selection.bottom {
            rows.append((selection.left...selection.right).map { display(at: CellRef(row: r, col: $0)) })
        }
        // Quoted like Excel does, so a line break inside a cell doesn't start a new row.
        func field(_ s: String) -> String {
            s.contains("\n") || s.contains("\t") ? CSV.escape(s, delimiter: "\t") : s
        }
        let text = rows.map { $0.map(field).joined(separator: "\t") }.joined(separator: "\n")
        let range = selection
        var cells: [CellRef: Cell] = [:]
        let source = sheet.cells
        if range.cellCount < source.count {
            for ref in range.cells { cells[ref] = source[ref] }
        } else {
            cells = source.filter { range.contains($0.key) }
        }
        Self.copied = CopiedCells(text: text, range: range, cells: cells, owner: ObjectIdentifier(self))
        return text
    }

    /// Pastes cells copied here with their formulas and formats, and text from other apps as values, starting
    /// at the active cell. Returns the number of cells written.
    @discardableResult
    func paste(_ text: String) -> Int {
        if let copied = Self.copied, copied.text == text { return pasteCells(copied) }
        let rows = CSV.parseClipboard(text)
        guard !rows.isEmpty else { return 0 }
        var count = 0
        var written: [(CellRef, String)] = []
        var formats: [CellRef: (NumberFormat, String?)] = [:]
        for (r, fields) in rows.enumerated() {
            for (c, value) in fields.enumerated() {
                let ref = CellRef(row: active.row + r, col: active.col + c)
                guard ref.row < Sheet.maxRowCount, ref.col < Sheet.maxColCount else { continue }
                let typed = CellFormatter.interpret(value)
                // Pasted text never becomes a formula.
                let input = value.hasPrefix("=") ? Cell.textInput(value) : typed.input
                if let f = typed.format { formats[ref] = (f, typed.currency) }
                written.append((ref, input))
                count += 1
            }
        }
        if written.count <= EditorModel.incrementalLimit { pushCellUndo(written.map { $0.0 }) } else { pushUndo() }
        let i = sheetIndex
        for (ref, input) in written {
            workbook.sheets[i].setInput(input, at: ref)
            if let f = formats[ref], workbook.sheets[i].style(ref).format == .general {
                var st = workbook.sheets[i].style(ref); st.format = f.0; st.currency = f.1
                workbook.sheets[i].setStyle(st, at: ref)
            }
        }
        let maxCols = rows.map(\.count).max() ?? 1
        selection = CellRange(active, CellRef(row: active.row + rows.count - 1, col: active.col + max(maxCols, 1) - 1))
        recalculate(written.map { $0.0 })
        changed()
        return count
    }

    private func pasteCells(_ copy: CopiedCells) -> Int {
        let dRow = active.row - copy.range.top, dCol = active.col - copy.range.left
        let sources = copy.range.cells.filter { $0.row + dRow < Sheet.maxRowCount && $0.col + dCol < Sheet.maxColCount }
        guard !sources.isEmpty else { return 0 }
        let targets = sources.map { CellRef(row: $0.row + dRow, col: $0.col + dCol) }
        if targets.count <= EditorModel.incrementalLimit { pushCellUndo(targets) } else { pushUndo() }
        let i = sheetIndex
        for (source, target) in zip(sources, targets) {
            var cell = copy.cells[source] ?? Cell(input: "")
            if cell.isFormula {
                let input = "=" + FormulaRewriter.translate(String(cell.input.dropFirst()), dRow: dRow, dCol: dCol)
                // The saved value belongs to the cells the formula read before.
                if input != cell.input { cell.input = input; cell.cached = nil; cell.stale = false }
                // In another file the formula reads other cells: a value saved with it may be out of date.
                else if copy.owner != ObjectIdentifier(self), cell.cached != nil { cell.stale = true }
            }
            workbook.sheets[i].store(cell, at: target)
        }
        selection = CellRange(active, targets.last ?? active)
        noteOutsideReaders(targets)
        recalculate(targets)
        changed()
        return sources.count
    }

    /// Small pastes recalculate only what they touch, like typing does.
    private func recalculate(_ refs: [CellRef]) {
        guard refs.count <= EditorModel.incrementalLimit else {
            rebuildCalc()
            markStale(nil)
            return
        }
        let c = calc
        let cells = refs.map { ($0, sheet.cells[$0]) }
        var read = Set<CellRef>()
        for (ref, cell) in cells { read.formUnion(c.update(ref, input: cell?.input, cached: cell?.cached)) }
        markStale(read.subtracting(refs))
    }

    // MARK: Values that can't be recalculated

    func isStale(_ ref: CellRef) -> Bool { sheet.cells[ref]?.stale == true }

    /// Marks formulas that show a value saved by another app when something they read has changed.
    /// `read` holds the cells of this sheet that were recalculated, nil = any of them.
    private func markStale(_ read: Set<CellRef>?) {
        let i = sheetIndex
        let saved = calc.savedValueCells
        for ref in read.map({ saved.intersection($0) }) ?? saved { workbook.sheets[i].cells[ref]?.stale = true }

        let readers = outsideReaders ?? findOutsideReaders()
        outsideReaders = readers
        let edited = sheet.name.lowercased()
        for s in workbook.sheets.indices {
            for (ref, reads) in readers[workbook.sheets[s].id] ?? [] where reads.isUnknown || reads.sheets.contains(edited) {
                // The cell may have been replaced since the list was made.
                guard let cell = workbook.sheets[s].cells[ref], cell.isFormula, cell.cached != nil, !cell.stale else { continue }
                workbook.sheets[s].cells[ref]?.stale = true
            }
        }
    }

    /// Adds cells of this sheet that were just pasted or put back.
    private func noteOutsideReaders(_ refs: [CellRef]) {
        guard outsideReaders != nil else { return }
        for ref in refs {
            guard let cell = sheet.cells[ref], cell.cached != nil, cell.isFormula else { continue }
            let reads = FormulaRewriter.outsideReads(of: cell.input)
            if reads.isUnknown || !reads.sheets.isEmpty { outsideReaders?[sheet.id, default: []].append((ref, reads)) }
        }
    }

    private func findOutsideReaders() -> [UUID: [(CellRef, FormulaRewriter.OutsideReads)]] {
        var out: [UUID: [(CellRef, FormulaRewriter.OutsideReads)]] = [:]
        for sheet in workbook.sheets {
            for (ref, cell) in sheet.cells where cell.cached != nil && cell.isFormula {
                let reads = FormulaRewriter.outsideReads(of: cell.input)
                if reads.isUnknown || !reads.sheets.isEmpty { out[sheet.id, default: []].append((ref, reads)) }
            }
        }
        return out
    }

    // MARK: Undo

    /// Previous contents of a few cells of one sheet.
    private struct CellChange {
        let sheetID: UUID
        let sheetIndex: Int
        let cells: [(CellRef, Cell?)]
        let rowCount: Int
        let colCount: Int
    }

    private enum UndoEntry {
        /// The whole workbook, for structural and large edits.
        case snapshot(Workbook, Int)
        /// Typing, clearing and pasting a few cells. A snapshot shares the sheet's storage with the live
        /// workbook, so the next edit had to copy every cell (10 edits of a 1M-cell sheet took minutes).
        case cells(CellChange)

        var isSnapshot: Bool {
            if case .snapshot = self { return true }
            return false
        }
    }

    private func pushUndo() {
        pushUndo(.snapshot(workbook, sheetIndex))
    }

    /// Records the current contents of `refs` on the active sheet before they change.
    private func pushCellUndo(_ refs: [CellRef]) {
        pushUndo(.cells(cellChange(sheet: sheetIndex, refs)))
    }

    private func cellChange(sheet i: Int, _ refs: [CellRef]) -> CellChange {
        CellChange(sheetID: workbook.sheets[i].id, sheetIndex: i,
                   cells: refs.map { ($0, workbook.sheets[i].cells[$0]) },
                   rowCount: workbook.sheets[i].rowCount, colCount: workbook.sheets[i].colCount)
    }

    private func pushUndo(_ entry: UndoEntry) {
        undoStack.append(entry)
        // Every snapshot ends up holding its own copy of the edited sheet, so 50 of a 1M-cell sheet
        // were several GB. Keep about 1M cells' worth of snapshots (at least 2, at most 50); cell
        // entries are small, so up to `undoLimit` of them are kept.
        let cells = workbook.sheets.reduce(0) { $0 + $1.cells.count }
        let snapshotLimit = max(2, min(EditorModel.undoLimit, 1_000_000 / max(cells, 1)))
        var snapshots = undoStack.reduce(0) { $0 + ($1.isSnapshot ? 1 : 0) }
        while undoStack.count > EditorModel.undoLimit || snapshots > snapshotLimit {
            if undoStack.removeFirst().isSnapshot { snapshots -= 1 }
        }
        redoStack.removeAll()
        canUndo = true
        canRedo = false
    }

    func undo() {
        guard let entry = undoStack.popLast() else { return }
        redoStack.append(revert(entry))
        finishUndo()
    }

    func redo() {
        guard let entry = redoStack.popLast() else { return }
        undoStack.append(revert(entry))
        finishUndo()
    }

    /// Puts `entry` back and returns the entry that undoes that.
    private func revert(_ entry: UndoEntry) -> UndoEntry {
        switch entry {
        case .snapshot(let wb, let index):
            let current = UndoEntry.snapshot(workbook, sheetIndex)
            workbook = wb
            sheetIndex = min(index, wb.sheets.count - 1)
            calculators = [:]
            outsideReaders = nil
            return current
        case .cells(let change):
            guard let i = workbook.sheets.firstIndex(where: { $0.id == change.sheetID })
                    ?? (change.sheetIndex < workbook.sheets.count ? change.sheetIndex : nil) else {
                return entry
            }
            let current = UndoEntry.cells(cellChange(sheet: i, change.cells.map { $0.0 }))
            let calculator = calculators[workbook.sheets[i].id]
            var read = Set<CellRef>()
            for (ref, cell) in change.cells {
                if let cell { workbook.sheets[i].cells[ref] = cell } else { workbook.sheets[i].cells.removeValue(forKey: ref) }
                read.formUnion(calculator?.update(ref, input: cell?.input, cached: cell?.cached) ?? [])
            }
            workbook.sheets[i].rowCount = change.rowCount
            workbook.sheets[i].colCount = change.colCount
            sheetIndex = i
            noteOutsideReaders(change.cells.map { $0.0 })
            markStale(read.subtracting(change.cells.map { $0.0 }))
            return current
        }
    }

    private func finishUndo() {
        select(CellRef(row: min(active.row, sheet.rowCount - 1), col: min(active.col, sheet.colCount - 1)))
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        changed()
    }

    // MARK: Saving

    private func rebuildCalc() {
        calculators[sheet.id] = Calculator(sheet: sheet)
    }

    private func changed() {
        revision += 1
        scheduleSave()
    }

    private func scheduleSave() {
        needsSave = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let self else { return }
            self.saveNow()
        }
    }

    /// Saves when something changed. Looking at a spreadsheet doesn't rewrite it.
    func saveNow() {
        saveTask?.cancel()
        guard needsSave else { return }
        needsSave = false
        onSave(workbook)
    }

    // MARK: Export

    func xlsxData() -> Data { XLSXWriter.write(workbook) }
    func csvData() -> Data { Data(CSV.export(sheet, calc: calc).utf8) }
    func pdfData() -> Data { PDFExporter.render(sheet: sheet, calc: calc, title: workbook.name) }
}
