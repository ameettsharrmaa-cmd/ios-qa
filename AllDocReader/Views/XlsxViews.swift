import SwiftUI

struct CellPos: Equatable {
    let row: Int
    let col: Int

    /// "B3"
    var name: String { Xlsx.colName(col) + String(row + 1) }
}

/// The grid of a sheet with column letters and row numbers. The column letters stay at the top;
/// everything scrolls sideways together.
@MainActor
struct SheetGridView: View {
    let sheet: SheetContent
    let sheetIndex: Int
    var edits: [XlsxEditor.CellKey: String] = [:]
    /// The editor tints formula cells; the viewer does not.
    var markFormulas = false
    /// The cells with a formula; nil takes them from the sheet.
    var formulaCells: Set<XlsxEditor.CellKey>?
    let selected: CellPos?
    let onSelect: (CellPos) -> Void

    static let cellWidth: CGFloat = 92
    static let rowHeaderWidth: CGFloat = 44
    static let cellHeight: CGFloat = 36

    private var cols: Int { max(sheet.maxCols, 1) }

    // The new last row or column is brought into view when one is added.
    var body: some View {
        ScrollViewReader { sideways in
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    headerRow
                    rowList
                        .frame(width: SheetGridView.rowHeaderWidth + CGFloat(cols) * SheetGridView.cellWidth)
                }
            }
            .onChange(of: cols) { old, new in
                if new == old + 1 { sideways.scrollTo("column-\(new - 1)", anchor: .trailing) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("sheetGrid")
    }

    private var rowList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<sheet.rows.count, id: \.self) { r in
                        row(r)
                    }
                }
            }
            .onChange(of: sheet.rows.count) { old, new in
                if new == old + 1 { proxy.scrollTo(new - 1, anchor: .bottom) }
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            headerCell("", width: SheetGridView.rowHeaderWidth)
            ForEach(0..<cols, id: \.self) { c in
                headerCell(Xlsx.colName(c), width: SheetGridView.cellWidth).id("column-\(c)")
            }
        }
    }

    private func headerCell(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Pal.xlsxGreen)
            .frame(width: width, height: SheetGridView.cellHeight)
            .background(Pal.fillTeal)
            .border(Pal.borderGray, width: 0.5)
    }

    private func row(_ r: Int) -> some View {
        let cells = sheet.rows[r]
        return HStack(spacing: 0) {
            headerCell("\(r + 1)", width: SheetGridView.rowHeaderWidth)
            ForEach(0..<cols, id: \.self) { c in
                cell(r, c, base: c < cells.count ? cells[c] : nil)
            }
        }
    }

    private func cell(_ r: Int, _ c: Int, base: SheetCell?) -> some View {
        let key = XlsxEditor.CellKey(sheet: sheetIndex, row: r, col: c)
        let edited = edits[key]
        let text: String = edited ?? base?.value ?? ""
        let hasFormula: Bool = formulaCells?.contains(key) ?? (base?.formula != nil)
        let isFormula = markFormulas && hasFormula
        let position = CellPos(row: r, col: c)
        let isSelected = selected == position
        let fill: Color = isSelected ? Pal.selectionBlue : (isFormula ? Pal.fillBlue : Pal.surfaceWhite)
        return Button { onSelect(position) } label: {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(isFormula ? Pal.docxBlue : Pal.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 6)
                .frame(width: SheetGridView.cellWidth, height: SheetGridView.cellHeight, alignment: .leading)
                .background(fill)
                .border(Pal.borderGray, width: 0.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text.isEmpty ? position.name : text)
        .accessibilityIdentifier("cell-\(position.name)")
    }
}

/// The row of sheet names under the grid (only for workbooks with more than one sheet).
@MainActor
struct SheetTabs: View {
    let names: [String]
    let selected: Int
    let onSelect: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Pal.borderGray).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                        tab(index, name)
                    }
                }
                .padding(.horizontal, 8)
            }
        }
        .background(Pal.surfaceWhite)
    }

    private func tab(_ index: Int, _ name: String) -> some View {
        let isSelected = index == selected
        return Button { onSelect(index) } label: {
            VStack(spacing: 0) {
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Pal.xlsxGreen : Pal.textSecondary)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                Rectangle().fill(isSelected ? Pal.xlsxGreen : Color.clear).frame(height: 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sheetTab-\(name)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The spreadsheet viewer: sheet tabs, the grid, and a formula bar for the selected cell.
@MainActor
struct XlsxViewerView: View {
    @EnvironmentObject private var app: AppModel
    let doc: OpenedDoc
    let workbook: WorkbookContent

    @State private var sheetIndex = 0
    @State private var selected: CellPos?

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: doc.displayName, color: Pal.xlsxGreen, titleSize: 15, onBack: { app.home() }, actions: {
                BarIcon(symbol: "square.and.arrow.up", label: "Share", id: "xlsxShareButton") {
                    app.openExport(doc.url, name: doc.displayName, format: doc.format)
                }
                BarIcon(symbol: "pencil", label: "Edit", id: "xlsxEditButton") { app.editXlsx(doc.url, name: doc.displayName) }
            })
            if workbook.sheets.isEmpty {
                Text("No sheets").foregroundStyle(Pal.textHint).screenBackground().accessibilityIdentifier("noSheets")
            } else {
                sheetBody
            }
        }
        .background(Pal.surfaceWhite)
    }

    private var index: Int { min(max(sheetIndex, 0), workbook.sheets.count - 1) }

    @ViewBuilder private var sheetBody: some View {
        let sheet = workbook.sheets[index]
        formulaBar(sheet)
        Rectangle().fill(Pal.borderGray).frame(height: 1)
        SheetGridView(sheet: sheet, sheetIndex: index, selected: selected) { selected = $0 }
        if sheet.truncated {
            Text("Large sheet — showing the first \(sheet.rows.count) rows.")
                .font(.system(size: 11))
                .foregroundStyle(Pal.textHint)
                .padding(8)
                .accessibilityIdentifier("sheetTruncated")
        }
        if workbook.sheets.count > 1 {
            SheetTabs(names: workbook.sheets.map { $0.name }, selected: index) { picked in
                sheetIndex = picked
                selected = nil
            }
        }
    }

    private func formulaBar(_ sheet: SheetContent) -> some View {
        var cell: SheetCell?
        if let selected, selected.row < sheet.rows.count, selected.col < sheet.rows[selected.row].count {
            cell = sheet.rows[selected.row][selected.col]
        }
        let shown: String = selected == nil ? "Tap a cell" : (cell?.formula ?? cell?.value ?? "")
        return HStack(spacing: 0) {
            Text(selected?.name ?? "—")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Pal.xlsxGreen)
                .frame(width: 52, alignment: .leading)
                .accessibilityIdentifier("cellRef")
            Rectangle().fill(Pal.borderGray).frame(width: 1, height: 18)
            Text(shown)
                .font(.system(size: 13))
                .foregroundStyle(cell?.formula != nil ? Pal.docxBlue : Pal.textPrimary)
                .lineLimit(1)
                .padding(.leading, 10)
                .accessibilityIdentifier("formulaBar")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Pal.surfaceGray)
    }
}

/// The spreadsheet editor: tap a cell, change its value or formula in the edit bar, add rows, columns and sheets,
/// Save or Save as copy. Formulas the app cannot work out are read-only.
@MainActor
struct XlsxEditorView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: XlsxEditorViewModel

    @State private var sheetIndex = 0
    @State private var selected: CellPos?

    private var saveTitle: String {
        app.entitled ? L10n.t("action_save") : L10n.t("action_save") + " 🔒"
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: L10n.t("edit_spreadsheet"), color: Pal.xlsxGreen, titleSize: 15, onBack: { app.officeEditorBack() }, actions: {
                BarTextButton(title: saveTitle, id: "xlsxSave") { vm.save(isSubscribed: app.entitled, asCopy: false) }
                PopupMenuButton(name: "More", id: "xlsxMore", items: {
                    [PopupItem(L10n.t("action_save_copy")) { vm.save(isSubscribed: app.entitled, asCopy: true) }]
                }) {
                    MoreLabel()
                }
            })
            if let workbook = vm.workbook {
                if workbook.sheets.isEmpty {
                    Text("No sheets").foregroundStyle(Pal.textHint).screenBackground()
                } else {
                    editor(workbook)
                }
            } else {
                ProgressView().tint(Pal.xlsxGreen).screenBackground()
            }
        }
        .background(Pal.surfaceWhite)
    }

    @ViewBuilder private func editor(_ workbook: WorkbookContent) -> some View {
        let index: Int = min(max(sheetIndex, 0), workbook.sheets.count - 1)
        let sheet = workbook.sheets[index]
        let size = vm.gridSize(index)
        editBar(index: index)
        Rectangle().fill(Pal.borderGray).frame(height: 1)
        // Empty cells around the data, so that a new or small sheet has room to type in.
        SheetGridView(sheet: sheet.padded(rows: size.rows, cols: size.cols), sheetIndex: index, edits: vm.shown, markFormulas: true,
                      formulaCells: vm.formulaCells, selected: selected) { selected = $0 }
            .id(index)
        addBar(index)
        if workbook.sheets.count > 1 {
            SheetTabs(names: workbook.sheets.map { $0.name }, selected: index) { picked in
                sheetIndex = picked
                selected = nil
            }
        }
    }

    /// Adds a row, a column or a sheet at the end.
    private func addBar(_ index: Int) -> some View {
        HStack(spacing: 8) {
            OutlineButton(title: "Row", symbol: "plus", color: Pal.xlsxGreen, fullWidth: true, id: "xlsxAddRow") {
                if vm.addRow(index) { selected = CellPos(row: vm.gridSize(index).rows - 1, col: 0) }
            }
            .accessibilityLabel("Add row")
            OutlineButton(title: "Column", symbol: "plus", color: Pal.xlsxGreen, fullWidth: true, id: "xlsxAddColumn") {
                if vm.addColumn(index) { selected = CellPos(row: 0, col: vm.gridSize(index).cols - 1) }
            }
            .accessibilityLabel("Add column")
            OutlineButton(title: "Sheet", symbol: "plus", color: Pal.xlsxGreen, fullWidth: true, id: "xlsxAddSheet") {
                if let added = vm.addSheet() {
                    sheetIndex = added
                    selected = nil
                }
            }
            .accessibilityLabel("Add sheet")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Pal.surfaceWhite)
    }

    private func editBar(index: Int) -> some View {
        HStack(spacing: 8) {
            Text(selected?.name ?? "—")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Pal.xlsxGreen)
                .frame(width: 48, alignment: .leading)
                .accessibilityIdentifier("cellRef")
            editBarValue(index: index)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .background(Pal.surfaceGray)
    }

    @ViewBuilder private func editBarValue(index: Int) -> some View {
        if let selected {
            let key = XlsxEditor.CellKey(sheet: index, row: selected.row, col: selected.col)
            if vm.isReadOnly(key) {
                Text("\(vm.editText(key))  (formula — read-only)")
                    .font(.system(size: 13))
                    .foregroundStyle(Pal.docxBlue)
                    .lineLimit(1)
                    .accessibilityIdentifier("cellFormula")
            } else {
                OutlinedField(placeholder: "", text: Binding(
                    get: { vm.editText(key) },
                    set: { value in
                        if value != vm.editText(key) {
                            vm.editCell(sheet: index, row: selected.row, col: selected.col, value: value)
                        }
                    }), accent: Pal.xlsxGreen, id: "cellField")
            }
        } else {
            Text(L10n.t("tap_cell")).font(.system(size: 13)).foregroundStyle(Pal.textHint).accessibilityIdentifier("tapCellHint")
        }
    }
}
