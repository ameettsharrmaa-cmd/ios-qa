import XCTest
@testable import AllDocReader

/// Formulas: reading them, working them out, following changes, and writing them into .xlsx files.
final class FormulaTests: RootedTestCase {
    private typealias Key = XlsxEditor.CellKey

    private func key(_ name: String, sheet: Int = 0) -> Key {
        let place = Xlsx.parseRef(name)
        return Key(sheet: sheet, row: place.row, col: place.col)
    }

    /// The result of a formula typed into Z99 of a sheet with these texts.
    private func result(_ formula: String, _ cells: [String: String] = [:]) -> FormulaValue? {
        let engine = FormulaEngine(sheets: ["Sheet1"])
        for (name, text) in cells { engine.edit(key(name), text) }
        engine.edit(key("Z99"), formula)
        return engine.results()[key("Z99")]
    }

    private func isFormula(_ text: String) -> Bool {
        if case .formula = CellEntry.read(text, sheets: ["Sheet1", "My sheet"]) { return true }
        return false
    }

    // MARK: The evaluator

    func testArithmetic() {
        XCTAssertEqual(result("=C2/B2", ["B2": "4", "C2": "10"]), .number(2.5))
        XCTAssertEqual(result("=1+2*3"), .number(7))
        XCTAssertEqual(result("=(1+2)*3"), .number(9))
        XCTAssertEqual(result("=10-4-3"), .number(3), "from left to right")
        XCTAssertEqual(result("=2^3^2"), .number(64), "from left to right, as Excel does")
        XCTAssertEqual(result("=-2^2"), .number(4), "the sign binds stronger, as in Excel")
        XCTAssertEqual(result("=2*-3"), .number(-6))
        XCTAssertEqual(result("= 1.5E2 + .5 "), .number(150.5))
        XCTAssertEqual(result("=50%"), .number(0.5))
        XCTAssertEqual(result("=$a$1+a1", ["A1": "3"]), .number(6), "small letters and fixed references")
        XCTAssertEqual(result("=A1", ["A1": "hello"]), .text("hello"))
        XCTAssertEqual(result("=A1"), .number(0), "an empty cell counts as 0")
        XCTAssertEqual(result("=A1+1", ["A1": "hello"]), .error(.value))
    }

    func testFunctions() {
        let cells: [String: String] = ["A1": "1", "A2": "2", "A3": "6", "B1": "text", "B2": "-4"]
        XCTAssertEqual(result("=SUM(A1:A3)", cells), .number(9))
        XCTAssertEqual(result("=sum(A1:A3, 10, A1)", cells), .number(20))
        XCTAssertEqual(result("=AVERAGE(A1:A3)", cells), .number(3))
        XCTAssertEqual(result("=MIN(A1:B3)", cells), .number(-4), "texts and empty cells are passed over")
        XCTAssertEqual(result("=MAX(A3:A1)", cells), .number(6), "a block named from its other end")
        XCTAssertEqual(result("=COUNT(A1:B3)", cells), .number(4))
        XCTAssertEqual(result("=ABS(B2)", cells), .number(4))
        XCTAssertEqual(result("=ROUND(2.345,2)"), .number(2.35))
        XCTAssertEqual(result("=ROUND(1.005,2)"), .number(1.01))
        XCTAssertEqual(result("=ROUND(-2.5,0)"), .number(-3))
        XCTAssertEqual(result("=ROUND(1234,-2)"), .number(1200))
        XCTAssertEqual(result("=SUM(A1:A3)/COUNT(A1:A3)", cells), .number(3))
    }

    func testErrors() {
        XCTAssertEqual(result("=1/0"), .error(.divisionByZero))
        XCTAssertEqual(result("=A1/B1", ["A1": "5"]), .error(.divisionByZero), "an empty cell is 0")
        XCTAssertEqual(result("=AVERAGE(A1:A3)"), .error(.divisionByZero), "no numbers")
        XCTAssertEqual(result("=A1048577"), .error(.reference), "below the last row of a sheet")
        XCTAssertEqual(result("=SUM(XFD1:XFE1)"), .error(.reference), "right of the last column of a sheet")
        XCTAssertEqual(result("=XFD1048576"), .number(0), "the last cell of a sheet")
        XCTAssertEqual(result("=FOO(1)"), .error(.name))
        XCTAssertEqual(result("=price*2"), .error(.name))
        XCTAssertEqual(result("=A1:A3"), .error(.value))
        XCTAssertEqual(result("=(-8)^0.5"), .error(.number))
        XCTAssertEqual(result("=SUM(A1:A2)", ["A1": "=1/0", "A2": "4"]), .error(.divisionByZero), "errors run through")
        XCTAssertEqual(FormulaError.divisionByZero.rawValue, "#DIV/0!")
        XCTAssertEqual(FormulaError.reference.rawValue, "#REF!")
        XCTAssertEqual(FormulaError.name.rawValue, "#NAME?")
        XCTAssertEqual(FormulaError.cycle.rawValue, "#CYCLE!")
    }

    func testCycles() {
        XCTAssertEqual(result("=Z99+1"), .error(.cycle), "a cell that needs itself")
        XCTAssertEqual(result("=SUM(Z1:Z99)"), .error(.cycle))
        let engine = FormulaEngine(sheets: ["Sheet1"])
        engine.edit(key("A1"), "=B1")
        engine.edit(key("B1"), "=C1+1")
        engine.edit(key("C1"), "=A1")
        engine.edit(key("D1"), "=A1")
        engine.edit(key("E1"), "=2")
        let results = engine.results()
        for name in ["A1", "B1", "C1", "D1"] { XCTAssertEqual(results[key(name)], .error(.cycle), name) }
        XCTAssertEqual(results[key("E1")], .number(2))
        engine.edit(key("C1"), "5")
        XCTAssertEqual(engine.results()[key("A1")], .number(6), "the circle is open again")
        XCTAssertEqual(engine.results()[key("D1")], .number(6))
    }

    func testWhatIsAFormula() {
        for text in ["=1", "=C2/B2", " =A1", "=SUM(A1:B2)", "=Sheet1!A1", "='My sheet'!A1:B2", "=sheet1!A1", "=#REF!+1"] {
            XCTAssertTrue(isFormula(text), text)
        }
        // Half typed, or not readable here: a text, and never written into a file as a formula.
        for text in ["=", "=C2/", "=SUM(A1", "=SUM()", "=ABS(1,2)", "=ROUND(1)", "=A1 B1", "=1..2", "=A1&B1", "=A1>1", "=\"x\"",
                     "=Nowhere!A1", "=A:A", "=2A", "A1+1", "12", ""] {
            XCTAssertFalse(isFormula(text), text)
        }
        let deep: String = "=" + String(repeating: "(", count: 1500) + "1" + String(repeating: ")", count: 1500 / 4)
        XCTAssertFalse(isFormula(deep))
        XCTAssertFalse(isFormula("=1" + String(repeating: "+1", count: 900)))
        XCTAssertEqual(try FormulaParser.parse("= sum( a1:$b$2 ) * 2").text, "SUM(A1:$B$2)*2", "as it is written into a file")
    }

    func testLongColumnOfRunningTotals() {
        let engine = FormulaEngine(sheets: ["Sheet1"])
        engine.edit(key("A1"), "1")
        for row in 2...5000 { engine.edit(key("A\(row)"), "=A\(row - 1)+1") }
        XCTAssertEqual(engine.results()[key("A5000")], .number(5000))
    }

    // MARK: Formulas of a file

    /// Results saved in the file stay until a cell they need changes.
    func testOnlyDependentFormulasOfTheFileChange() {
        let engine = FormulaEngine(sheets: ["Budget", "Summary"])
        engine.setCell(key("A1"), .number(2))
        engine.setCell(key("A2"), .number(3))
        XCTAssertTrue(engine.setCell(key("A3"), .number(5), formula: "=SUM(A1:A2)"))
        XCTAssertTrue(engine.setCell(key("B1"), .number(777), formula: "=B2*2"))
        XCTAssertFalse(engine.setCell(key("C1"), .number(42), formula: "=VLOOKUP(A1,A1:B2,2)"), "Excel's own work")
        XCTAssertTrue(engine.setCell(key("A1", sheet: 1), .number(5), formula: "=Budget!A3"))
        XCTAssertTrue(engine.results().isEmpty, "nothing was changed")
        engine.edit(key("A1"), "10")
        XCTAssertEqual(engine.results(), [key("A3"): .number(13), key("A1", sheet: 1): .number(13)])
        engine.edit(key("D1"), "=C1+1")
        XCTAssertEqual(engine.results()[key("D1")], .number(43), "the saved result of a formula that cannot be read here")
        engine.clearEdit(key("A1"))
        engine.clearEdit(key("D1"))
        XCTAssertTrue(engine.results().isEmpty)
        // A formula without a saved result (files made by other programs) is worked out.
        engine.setCell(key("E1"), .blank, formula: "=A1*4", saved: false)
        XCTAssertEqual(engine.results(), [key("E1"): .number(8)])
    }

    private func budget() -> Data {
        XlsxBuilder.build(sheets: [
            (name: "Budget", rows: [
                [.text("Pens"), .number(5)],
                [.text("Paper"), .number(3)],
                [.text("Total"), .formula("SUM(B1:B2)", cached: 8)],
            ]),
            (name: "Summary", rows: [[.formula("Budget!B3*2", cached: 16)]]),
        ])
    }

    @MainActor
    private func opened(_ data: Data, _ name: String = "Book.xlsx") throws -> (vm: XlsxEditorViewModel, url: URL) {
        let url = try TestSupport.write(data, name, in: AppPaths.openedDir)
        let vm = XlsxEditorViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()))
        vm.load(url: url, name: name)
        return (vm: vm, url: url)
    }

    @MainActor
    func testTypedFormulaIsSavedWithItsResult() throws {
        let (vm, url) = try opened(budget())
        XCTAssertTrue(vm.shown.isEmpty, "the texts of the file are shown until something changes")
        vm.editCell(sheet: 0, row: 0, col: 1, value: "7")
        XCTAssertEqual(vm.shown[key("B3")], "10")
        XCTAssertEqual(vm.shown[key("A1", sheet: 1)], "20", "a formula on another sheet follows")
        vm.editCell(sheet: 0, row: 0, col: 2, value: "=b3/4")
        XCTAssertEqual(vm.shown[key("C1")], "2.5")
        XCTAssertTrue(vm.formulaCells.contains(key("C1")))
        vm.editCell(sheet: 0, row: 1, col: 2, value: "=C2")
        XCTAssertEqual(vm.shown[key("C2")], "#CYCLE!")
        vm.editCell(sheet: 0, row: 2, col: 2, value: "=1/0")
        vm.editCell(sheet: 0, row: 3, col: 2, value: "=NOPE(1)")
        XCTAssertEqual(vm.shown[key("C4")], "#NAME?")
        vm.editCell(sheet: 0, row: 4, col: 2, value: "=1+")
        XCTAssertEqual(vm.shown[key("C5")], "=1+")
        vm.save(isSubscribed: true, asCopy: false)
        XCTAssertEqual(vm.lastMessage, "Saved")

        let book = try XlsxReader.read(try Data(contentsOf: url))
        let rows = book.sheets[0].rows
        XCTAssertEqual(rows[2][1].value, "10", "the new result of the file's own formula")
        XCTAssertEqual(rows[2][1].formula, "=SUM(B1:B2)")
        XCTAssertEqual(rows[0][2].value, "2.5")
        XCTAssertEqual(rows[0][2].formula, "=B3/4")
        XCTAssertEqual(rows[1][2].formula, "=C2")
        XCTAssertEqual(rows[1][2].value, "", "Excel has no value for a circle")
        XCTAssertEqual(rows[2][2].value, "#DIV/0!")
        XCTAssertNil(rows[3][2].formula, "an unknown function is kept as a text, not as a formula")
        XCTAssertEqual(rows[3][2].value, "=NOPE(1)")
        XCTAssertEqual(rows[4][2].value, "=1+")
        XCTAssertEqual(book.sheets[1].rows[0][0].value, "20")

        // The order Excel wants: the formula, then its result.
        let sheet = try XCTUnwrap(try OfficePackage(data: try Data(contentsOf: url)).tree("xl/worksheets/sheet1.xml"))
        let cells = sheet.descendants("c")
        let typed = try XCTUnwrap(cells.first { $0.attr("r") == "C1" })
        XCTAssertEqual(typed.children.map { $0.name }, ["f", "v"])
        XCTAssertEqual(try XCTUnwrap(cells.first { $0.attr("r") == "C3" }).attr("t"), "e")
        XCTAssertEqual(try XCTUnwrap(cells.first { $0.attr("r") == "C2" }).children.map { $0.name }, ["f"])

        // Opened again: the formula can be edited, and goes when a value is typed over it.
        vm.load(url: url, name: "Book.xlsx")
        XCTAssertEqual(vm.editText(key("C1")), "=B3/4")
        XCTAssertFalse(vm.isReadOnly(key("C1")))
        XCTAssertEqual(vm.shown[key("C2")], "#CYCLE!", "a formula without a saved result is worked out")
        vm.editCell(sheet: 0, row: 0, col: 2, value: "9")
        vm.save(isSubscribed: true, asCopy: false)
        let after = try XlsxReader.read(try Data(contentsOf: url)).sheets[0].rows[0][2]
        XCTAssertEqual(after.value, "9")
        XCTAssertNil(after.formula)
    }

    /// A formula Excel stored once for a block of cells, a block formula, one with an unknown function, and the
    /// calculation chain.
    @MainActor
    func testFormulasAsExcelStoresThem() throws {
        var package = try OfficePackage(data: budget())
        let path = "xl/worksheets/sheet1.xml"
        let xml: String = [
            "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
            "<row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f t=\"shared\" ref=\"B1:B3\" si=\"0\">A1*2</f><v>2</v></c>",
            "<c r=\"C1\"><f t=\"array\" ref=\"C1\">SUM(A1:A3)</f><v>6</v></c></row>",
            "<row r=\"2\"><c r=\"A2\"><v>2</v></c><c r=\"B2\"><f t=\"shared\" si=\"0\"/><v>4</v></c>",
            "<c r=\"C2\"><f>IF(A1&gt;0,1,2)</f><v>1</v></c></row>",
            "<row r=\"3\"><c r=\"A3\"><v>3</v></c><c r=\"B3\"><f t=\"shared\" si=\"0\"/><v>6</v></c></row>",
            "</sheetData></worksheet>",
        ].joined()
        package.set(path, Data(xml.utf8))
        package.set("xl/calcChain.xml", Data("<calcChain><c r=\"B1\" i=\"1\"/></calcChain>".utf8))
        package.addOverrideContentType(part: "xl/calcChain.xml", type: "chain")
        _ = package.addRelationship(to: "xl/workbook.xml", type: Docx.relBase + "calcChain", target: "calcChain.xml")

        let (vm, url) = try opened(package.data())
        XCTAssertTrue(vm.isReadOnly(key("C1")), "a block formula")
        XCTAssertTrue(vm.isReadOnly(key("C2")), "a function the app does not know")
        vm.editCell(sheet: 0, row: 1, col: 2, value: "5")
        XCTAssertTrue(vm.edits.isEmpty, "a read-only cell does not change")
        // The first cell of the shared formula gets a value: the others must keep theirs.
        vm.editCell(sheet: 0, row: 0, col: 1, value: "100")
        vm.editCell(sheet: 0, row: 1, col: 0, value: "20")
        XCTAssertEqual(vm.shown[key("B2")], "40")
        vm.save(isSubscribed: true, asCopy: false)
        let saved = try Data(contentsOf: url)
        let rows = try XlsxReader.read(saved).sheets[0].rows
        XCTAssertNil(rows[0][1].formula)
        XCTAssertEqual(rows[0][1].value, "100")
        XCTAssertEqual(rows[1][1].formula, "=A2*2")
        XCTAssertEqual(rows[1][1].value, "40")
        XCTAssertEqual(rows[2][1].formula, "=A3*2")
        XCTAssertEqual(rows[2][1].value, "6")
        XCTAssertEqual(rows[1][2].formula, "=IF(A1>0,1,2)", "kept as it was")
        XCTAssertEqual(rows[0][2].formula, "=SUM(A1:A3)")
        let after = try OfficePackage(data: saved)
        XCTAssertFalse(after.has("xl/calcChain.xml"), "the old order of calculation is gone")
        XCTAssertFalse(after.relationships(of: "xl/workbook.xml").values.contains("xl/calcChain.xml"))
    }

    /// The editor shows 500 rows, but a sum over more of them counts them all.
    @MainActor
    func testFormulaOverRowsBeyondTheEditor() throws {
        var rows: [[XlsxBuilder.Cell]] = []
        for _ in 0..<600 { rows.append([.number(1)]) }
        rows[0].append(.formula("SUM(A1:A600)", cached: 600))
        let (vm, _) = try opened(XlsxBuilder.build(sheets: [(name: "Long", rows: rows)]))
        vm.editCell(sheet: 0, row: 0, col: 0, value: "11")
        XCTAssertEqual(vm.shown[key("B1")], "610")
        XCTAssertFalse(vm.addRow(0), "the grid is full")
    }

    // MARK: Rows, columns, sheets

    @MainActor
    func testAddedRowColumnAndSheetAreSaved() throws {
        let (vm, url) = try opened(budget())
        XCTAssertEqual(vm.gridSize(0), XlsxEditorViewModel.GridSize(rows: 30, cols: 8))
        XCTAssertTrue(vm.addRow(0))
        XCTAssertTrue(vm.addColumn(0))
        XCTAssertTrue(vm.addColumn(0))
        XCTAssertEqual(vm.gridSize(0), XlsxEditorViewModel.GridSize(rows: 31, cols: 10))
        XCTAssertEqual(vm.gridSize(1), XlsxEditorViewModel.GridSize(rows: 30, cols: 8), "only this sheet")
        XCTAssertEqual(vm.addSheet(), 2)
        XCTAssertEqual(vm.addSheet(), 3)
        XCTAssertEqual(vm.workbook?.sheets.map { $0.name }, ["Budget", "Summary", "Sheet3", "Sheet4"])
        vm.editCell(sheet: 2, row: 0, col: 0, value: "=Budget!B3+1")
        XCTAssertEqual(vm.shown[key("A1", sheet: 2)], "9")
        vm.editCell(sheet: 3, row: 1, col: 1, value: "last")
        vm.save(isSubscribed: true, asCopy: false)

        let saved = try Data(contentsOf: url)
        let book = try XlsxReader.read(saved)
        XCTAssertEqual(book.sheets.map { $0.name }, ["Budget", "Summary", "Sheet3", "Sheet4"])
        XCTAssertEqual(book.sheets[0].rows.count, 31)
        XCTAssertEqual(book.sheets[0].maxCols, 10)
        XCTAssertEqual(book.sheets[0].rows[0][0].value, "Pens", "the old cells are kept")
        XCTAssertEqual(book.sheets[2].rows[0][0].value, "9")
        XCTAssertEqual(book.sheets[3].rows[1][1].value, "last")
        let package = try OfficePackage(data: saved)
        let entries = package.tree("xl/workbook.xml")?.child("sheets")?.all("sheet") ?? []
        XCTAssertEqual(Set(entries.compactMap { $0.attr("sheetId") }).count, 4, "sheet numbers are unique")
        XCTAssertEqual(XlsxEditor.newSheetName(["Data"]), "Sheet2")
        XCTAssertEqual(XlsxEditor.newSheetName(["sheet3", "Data"]), "Sheet4")
    }
}
