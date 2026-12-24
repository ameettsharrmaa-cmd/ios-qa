import XCTest
@testable import SheetEditor

private func ref(_ name: String) -> CellRef { CellRef(name)! }

private func calc(_ cells: [String: String]) -> Calculator {
    var inputs: [CellRef: String] = [:]
    for (k, v) in cells { inputs[ref(k)] = v }
    return Calculator(inputs)
}

/// Evaluates `formula` in Z99 next to the given cells.
private func eval(_ formula: String, _ cells: [String: String] = [:]) -> FormulaValue {
    var all = cells
    all["Z99"] = formula
    return calc(all).value(at: ref("Z99"))
}

private extension Calculator {
    func v(_ name: String) -> FormulaValue { value(at: CellRef(name)!) }
}

final class FormulaParserTests: XCTestCase {

    func testOperatorPrecedence() {
        XCTAssertEqual(eval("=1+2*3"), .number(7))
        XCTAssertEqual(eval("=(1+2)*3"), .number(9))
        XCTAssertEqual(eval("=10-4-3"), .number(3))
        XCTAssertEqual(eval("=8/2/2"), .number(2))
        XCTAssertEqual(eval("=2*3^2"), .number(18))
        XCTAssertEqual(eval("=2^3^2"), .number(64), "^ is left-associative, as in Excel")
        XCTAssertEqual(eval("=-2^2"), .number(4), "negation binds tighter than ^, as in Excel")
        XCTAssertEqual(eval("=2^-1"), .number(0.5))
        XCTAssertEqual(eval("=50%*10"), .number(5))
        XCTAssertEqual(eval("=1+2=3"), .bool(true))
        XCTAssertEqual(eval("=\"a\"&1+1"), .text("a2"), "& binds looser than +")
        XCTAssertEqual(eval("= 1 +  2 "), .number(3))
        XCTAssertEqual(eval("=1.5e2"), .number(150))
        XCTAssertEqual(eval("=\"b\">\"A\""), .bool(true), "text compares case-insensitively")
        XCTAssertEqual(eval("=3<>3"), .bool(false))
    }

    func testParserBuildsTree() {
        XCTAssertEqual(try FormulaParser.parse("A1+B2*2"),
                       .binary("+", .ref(ref("A1")), .binary("*", .ref(ref("B2")), .number(2))))
        XCTAssertEqual(try FormulaParser.parse("SUM(A1:B5)"), .call("SUM", [.range(CellRange("A1:B5")!)]))
        XCTAssertEqual(try FormulaParser.parse("_xlfn.CONCAT(\"x\")"), .call("CONCAT", [.text("x")]))
        XCTAssertEqual(try FormulaParser.parse("sum()"), .call("SUM", []))
        XCTAssertEqual(try FormulaParser.parse("\"say \"\"hi\"\"\""), .text("say \"hi\""))
        XCTAssertThrowsError(try FormulaParser.parse("1+"))
        XCTAssertThrowsError(try FormulaParser.parse("SUM(1,2"))
        XCTAssertThrowsError(try FormulaParser.parse("\"open"))
        XCTAssertThrowsError(try FormulaParser.parse("(1+2"))
        XCTAssertThrowsError(try FormulaParser.parse("1 2"))
    }

    func testReferencesAndRanges() {
        let c = calc([
            "A1": "1", "A2": "2", "A3": "3", "A4": "text",
            "B1": "=SUM(A1:A4)", "B2": "=A1+A2*A3", "B3": "=C9", "B4": "=$A$1+A$2", "B5": "=SUM(A3:A1)",
            "B6": "=a1*10",
        ])
        XCTAssertEqual(c.v("B1"), .number(6), "text in a range is skipped")
        XCTAssertEqual(c.v("B2"), .number(7))
        XCTAssertEqual(c.v("B3"), .number(0), "an empty cell reads as 0")
        XCTAssertEqual(c.v("B4"), .number(3))
        XCTAssertEqual(c.v("B5"), .number(6), "reversed ranges are normalized")
        XCTAssertEqual(c.v("B6"), .number(10), "references are case-insensitive")
    }

    func testFunctions() {
        let cells = ["A1": "4", "A2": "8", "A4": "abc", "A5": "TRUE"]
        XCTAssertEqual(eval("=SUM(A1:A2, 10, \"5\")", cells), .number(27))
        XCTAssertEqual(eval("=AVERAGE(A1:A5)", cells), .number(6))
        XCTAssertEqual(eval("=MIN(A1:A5)", cells), .number(4))
        XCTAssertEqual(eval("=MAX(A1:A5)", cells), .number(8))
        XCTAssertEqual(eval("=MAX(C1:C3)", cells), .number(0))
        XCTAssertEqual(eval("=COUNT(A1:A5)", cells), .number(2))
        XCTAssertEqual(eval("=COUNT(1,\"2\",\"x\",TRUE)"), .number(3))
        XCTAssertEqual(eval("=IF(A1>5,\"big\",\"small\")", cells), .text("small"))
        XCTAssertEqual(eval("=IF(A2>5,\"big\")", cells), .text("big"))
        XCTAssertEqual(eval("=IF(A1>5,\"big\")", cells), .bool(false))
        XCTAssertEqual(eval("=IF(A1, 1/0, 2)", cells), .error(.div0), "the taken branch is evaluated")
        XCTAssertEqual(eval("=IF(FALSE, 1/0, 2)"), .number(2), "the other branch is not")
        XCTAssertEqual(eval("=ROUND(2.675,2)"), .number(2.68))
        XCTAssertEqual(eval("=ROUND(-1.5)"), .number(-2))
        XCTAssertEqual(eval("=ROUND(1234.5678,-2)"), .number(1200))
        XCTAssertEqual(eval("=ROUND(1/3,3)"), .number(0.333))
        XCTAssertEqual(eval("=CONCAT(\"Total: \",A1,\"/\",A2)", cells), .text("Total: 4/8"))
        XCTAssertEqual(eval("=CONCAT(A1:A2)", cells), .text("48"))
        XCTAssertEqual(eval("=CONCATENATE(\"a\",\"b\")"), .text("ab"))
        XCTAssertEqual(eval("=IF(SUM(A1:A2)>10,ROUND(AVERAGE(A1:A2)*1.111,1),0)", cells), .number(6.7))
        XCTAssertEqual(eval("=sum(a1:a2)", cells), .number(12))
    }

    func testErrors() {
        XCTAssertEqual(eval("=1/0"), .error(.div0))
        XCTAssertEqual(eval("=FOO(1)"), .error(.name))
        XCTAssertEqual(eval("=unknownname+1"), .error(.name))
        XCTAssertEqual(eval("=A1+"), .error(.syntax))
        XCTAssertEqual(eval("=\"a\"+1"), .error(.value))
        XCTAssertEqual(eval("=#REF!+1"), .error(.ref))
        XCTAssertEqual(eval("=SUM(A1,1/0)"), .error(.div0))
        XCTAssertEqual(eval("=AVERAGE(B1:B3)"), .error(.div0))
        XCTAssertEqual(eval("=IF(1)"), .error(.value))
        XCTAssertEqual(eval("=(-8)^0.5"), .error(.num))
        XCTAssertEqual(eval("=A1:A3"), .error(.value), "a bare range can't be a single value")
        XCTAssertEqual(eval("=A2", ["A1": "=1/0", "A2": "=A1+1"]), .error(.div0), "errors propagate")
        XCTAssertEqual(eval("=SUM(A1:A2)", ["A1": "5", "A2": "#N/A"]), .error(.na))
    }

    func testCyclesAreDetected() {
        let c = calc(["A1": "=B1+1", "B1": "=A1", "C1": "=C1", "D1": "5", "E1": "=A1*2", "F1": "=SUM(F1:F3)"])
        XCTAssertEqual(c.v("A1"), .error(.cycle))
        XCTAssertEqual(c.v("B1"), .error(.cycle))
        XCTAssertEqual(c.v("C1"), .error(.cycle), "self reference")
        XCTAssertEqual(c.v("D1"), .number(5))
        XCTAssertEqual(c.v("E1"), .error(.cycle), "depends on a cycle")
        XCTAssertEqual(c.v("F1"), .error(.cycle), "a range that contains its own cell")

        c.update(ref("B1"), input: "3")
        XCTAssertEqual(c.v("B1"), .number(3))
        XCTAssertEqual(c.v("A1"), .number(4), "breaking the cycle recalculates")
        XCTAssertEqual(c.v("E1"), .number(8))
    }

    func testIncrementalRecalculation() {
        let c = calc(["A1": "1", "A2": "=A1+1", "A3": "=A2+1", "B1": "=SUM(A1:A10)"])
        XCTAssertEqual(c.v("A3"), .number(3))
        XCTAssertEqual(c.v("B1"), .number(6))

        let changed = c.update(ref("A1"), input: "10")
        XCTAssertTrue(changed.isSuperset(of: [ref("A2"), ref("A3"), ref("B1")]))
        XCTAssertEqual(c.v("A3"), .number(12))
        XCTAssertEqual(c.v("B1"), .number(33))

        c.update(ref("A7"), input: "100")
        XCTAssertEqual(c.v("B1"), .number(133), "a range picks up a cell that was empty")

        c.update(ref("A2"), input: nil)
        XCTAssertEqual(c.v("A3"), .number(1))
        XCTAssertEqual(c.v("B1"), .number(111))

        c.update(ref("A2"), input: "=A1*3")
        XCTAssertEqual(c.v("A3"), .number(31))
    }

    func testLongChainDoesNotOverflowTheStack() {
        var cells: [String: String] = ["A1": "1"]
        for r in 2...5000 { cells["A\(r)"] = "=A\(r - 1)+1" }
        let c = calc(cells)
        XCTAssertEqual(c.v("A5000"), .number(5000))
        c.update(ref("A1"), input: "-4999")
        XCTAssertEqual(c.v("A5000"), .number(0))
    }

    func testCachedValueIsShownForUnsupportedFormulas() {
        let a1 = ref("A1")
        let withCache = Calculator([a1: "=VLOOKUP(1,B1:C2,2,FALSE)"], cached: [a1: "42"])
        XCTAssertEqual(withCache.value(at: a1), .number(42))
        let noCache = Calculator([a1: "=VLOOKUP(1,B1:C2,2,FALSE)"])
        XCTAssertEqual(noCache.value(at: a1), .error(.name))
    }

    func testConstants() {
        XCTAssertEqual(Calculator.constant("12"), .number(12))
        XCTAssertEqual(Calculator.constant(" 3.5 "), .number(3.5))
        XCTAssertEqual(Calculator.constant("1e3"), .number(1000))
        XCTAssertEqual(Calculator.constant("'12"), .text("12"))
        XCTAssertEqual(Calculator.constant("true"), .bool(true))
        XCTAssertEqual(Calculator.constant("#N/A"), .error(.na))
        XCTAssertEqual(Calculator.constant("inf"), .text("inf"))
        XCTAssertEqual(Calculator.constant("nan"), .text("nan"))
        XCTAssertEqual(Calculator.constant("0x1p3"), .text("0x1p3"))
        XCTAssertEqual(Calculator.constant("="), .text("="))
        XCTAssertEqual(Cell.textInput("123"), "'123")
        XCTAssertEqual(Cell.textInput("=cmd"), "'=cmd")
        XCTAssertEqual(Cell.textInput("hello"), "hello")
    }
}

final class FormulaRewriterTests: XCTestCase {

    func testInsertAndDeleteRows() {
        XCTAssertEqual(FormulaRewriter.adjust("=SUM(A1:A5)+B3", for: .insertRows(at: 1, count: 1)), "=SUM(A1:A6)+B4")
        XCTAssertEqual(FormulaRewriter.adjust("=SUM(A1:A5)+B3", for: .deleteRows(at: 2, count: 1)), "=SUM(A1:A4)+#REF!")
        XCTAssertEqual(FormulaRewriter.adjust("=$A$1*2", for: .insertRows(at: 0, count: 2)), "=$A$3*2")
        XCTAssertEqual(FormulaRewriter.adjust("=SUM(A2:A3)", for: .deleteRows(at: 1, count: 2)), "=SUM(#REF!)")
        XCTAssertEqual(FormulaRewriter.adjust("=SUM(A2:A6)", for: .deleteRows(at: 0, count: 2)), "=SUM(A1:A4)")
        XCTAssertEqual(FormulaRewriter.adjust("=\"A1\"&A1", for: .insertRows(at: 0, count: 1)), "=\"A1\"&A2",
                       "text inside quotes is left alone")
        XCTAssertEqual(FormulaRewriter.adjust("=LOG10(A1)", for: .insertRows(at: 0, count: 1)), "=LOG10(A2)",
                       "function names that look like references are left alone")
    }

    func testInsertAndDeleteColumns() {
        XCTAssertEqual(FormulaRewriter.adjust("=B1+C1", for: .insertColumns(at: 1, count: 1)), "=C1+D1")
        XCTAssertEqual(FormulaRewriter.adjust("=A1+C1", for: .deleteColumns(at: 1, count: 1)), "=A1+B1")
        XCTAssertEqual(FormulaRewriter.adjust("=SUM(A1:D1)", for: .deleteColumns(at: 1, count: 2)), "=SUM(A1:B1)")
        XCTAssertEqual(FormulaRewriter.adjust("=B1", for: .deleteColumns(at: 1, count: 1)), "=#REF!")
    }

    /// A sheet of 100,000 rows holds about a million cells, so every byte here is a megabyte.
    func testCellStaysSmall() {
        XCTAssertLessThanOrEqual(MemoryLayout<Cell>.stride, 80)
    }

    func testReferencesNextToOtherExcelSyntaxStillMove() {
        let insert = StructuralEdit.insertRows(at: 0, count: 1)
        XCTAssertEqual(FormulaRewriter.adjust("=VLOOKUP(A1,'My Sheet'!A1:B9,2,0)", for: insert, editedSheet: "S", formulaSheet: "S"),
                       "=VLOOKUP(A2,'My Sheet'!A1:B9,2,0)")
        XCTAssertEqual(FormulaRewriter.adjust("=SUM(A1:A2*{1;2})", for: insert), "=SUM(A2:A3*{1;2})")
        XCTAssertEqual(FormulaRewriter.adjust("=SUM(B:B)", for: .insertColumns(at: 0, count: 1)), "=SUM(C:C)")
        XCTAssertEqual(FormulaRewriter.adjust("=SUM(B:B)", for: insert), "=SUM(B:B)")
        XCTAssertEqual(FormulaRewriter.adjust("=SUM($2:3)", for: insert), "=SUM($3:4)")
        XCTAssertEqual(FormulaRewriter.renameSheet("=Data!A1+'Data'!B1+Other!A1", from: "Data", to: "Q1"),
                       "='Q1'!A1+'Q1'!B1+Other!A1")
    }

    func testWholeColumnsAreCalculated() {
        XCTAssertEqual(calc(["A1": "1", "A2": "2", "B1": "=SUM(A:A)", "C3": "=SUM(1:1)"]).v("B1"), .number(3))
        XCTAssertEqual(calc(["A1": "1", "B1": "2", "C3": "=SUM(1:1)"]).v("C3"), .number(3))
    }

    func testTypedFormulasAreCompleted() {
        XCTAssertEqual(FormulaRewriter.completed("=SUM(A1:A3"), "=SUM(A1:A3)")
        XCTAssertEqual(FormulaRewriter.completed("=A1&“x”"), "=A1&\"x\"")
        XCTAssertEqual(FormulaRewriter.completed("=A1+"), "=A1+")
        XCTAssertEqual(FormulaRewriter.completed("(hello"), "(hello")
    }

    func testTranslateMovesOnlyRelativeParts() {
        XCTAssertEqual(FormulaRewriter.translate("A1+$B$1+B$2+$C3", dRow: 2, dCol: 1), "B3+$B$1+C$2+$C5")
        XCTAssertEqual(FormulaRewriter.translate("SUM(A1:A3)", dRow: 1, dCol: 0), "SUM(A2:A4)")
        XCTAssertEqual(FormulaRewriter.translate("A1", dRow: -1, dCol: 0), "#REF!")
    }

    func testFunctionNamesAndExcelPrefix() {
        XCTAssertEqual(FormulaRewriter.functionNames(in: "=IF(SUM(A1:A2)>1,ROUND(A1,2),0)"), ["IF", "SUM", "ROUND"])
        XCTAssertEqual(FormulaRewriter.functionNames(in: "=A1+2"), [])
        XCTAssertEqual(FormulaRewriter.excelBody("CONCAT(A1,\"x\")"), "_xlfn.CONCAT(A1,\"x\")")
        XCTAssertEqual(FormulaRewriter.excelBody("SUM(A1)"), "SUM(A1)")
        XCTAssertEqual(FormulaRewriter.excelBody("SORT(Data!A1:A9;1)"), "_xlfn._xlws.SORT(Data!A1:A9,1)")
        XCTAssertEqual(XLSXReader.cleanFormula("_xlfn.XLOOKUP(A1,B:B,C:C)"), "XLOOKUP(A1,B:B,C:C)")
        XCTAssertEqual(XLSXReader.cleanFormula("_xlfn.BRANDNEW(A1)"), "_xlfn.BRANDNEW(A1)")
    }
}

final class CellFormatterTests: XCTestCase {

    func testGeneral() {
        XCTAssertEqual(CellFormatter.general(0.1 + 0.2), "0.3")
        XCTAssertEqual(CellFormatter.general(-3), "-3")
        XCTAssertEqual(CellFormatter.general(1.0 / 3.0), "0.3333333333")
        XCTAssertEqual(CellFormatter.general(1e20), "1E+20")
        XCTAssertEqual(CellFormatter.general(0), "0")
    }

    func testNumberFormats() {
        XCTAssertEqual(CellFormatter.display(.number(1234.5), format: .currency), "$1,234.50")
        XCTAssertEqual(CellFormatter.display(.number(-5), format: .currency), "-$5.00")
        XCTAssertEqual(CellFormatter.display(.number(0.125), format: .percent), "12.50%")
        XCTAssertEqual(CellFormatter.display(.number(1234.567), format: .number), "1,234.57")
        XCTAssertEqual(CellFormatter.display(.number(46023), format: .date), "1/1/2026")
        XCTAssertEqual(CellFormatter.display(.text("x"), format: .currency), "x")
        XCTAssertEqual(CellFormatter.display(.bool(true), format: .general), "TRUE")
        XCTAssertEqual(CellFormatter.display(.error(.div0), format: .general), "#DIV/0!")
    }

    func testTypedValuesAreRecognised() {
        func check(_ raw: String, _ input: String, _ format: NumberFormat?, line: UInt = #line) {
            let r = CellFormatter.interpret(raw)
            XCTAssertEqual(r.input, input, line: line)
            XCTAssertEqual(r.format, format, line: line)
        }
        check("$1,200.50", "1200.5", .currency)
        check("-$12", "-12", .currency)
        check("15%", "0.15", .percent)
        check("1/1/2026", "46023", .date)
        check("2026-01-01", "46023", .date)
        check("1,234", "1234", nil)
        check("12", "12", nil)
        check("hello", "hello", nil)
        check("=A1", "=A1", nil)
        check("'15%", "'15%", nil)
        check("13/45/2026", "13/45/2026", nil)
        check("14:30", CellFormatter.numberText(52_200.0 / 86_400), .time)
        XCTAssertEqual(CellFormatter.interpret("€5").currency, "€")
    }

    func testTypingAndDisplayFollowTheRegion() {
        let german = LocaleFormats(Locale(identifier: "de_DE"))
        XCTAssertEqual(CellFormatter.interpret("1.234,50", formats: german).input, "1234.5")
        XCTAssertEqual(CellFormatter.interpret("1,5", formats: german).input, "1.5")
        XCTAssertEqual(CellFormatter.interpret("31.12.2026", formats: german).input, "46387")
        XCTAssertEqual(CellFormatter.display(.number(1234.5), format: .number, formats: german), "1.234,50")
        XCTAssertEqual(CellFormatter.editText("1.5", formats: german), "1,5")
        XCTAssertEqual(CellFormatter.editText("=A1*1.5", formats: german), "=A1*1.5")
        let british = LocaleFormats(Locale(identifier: "en_GB"))
        XCTAssertEqual(CellFormatter.interpret("31/12/2026", formats: british).input, "46387")
        let indian = LocaleFormats(Locale(identifier: "en_IN"))
        XCTAssertEqual(CellFormatter.interpret("1,23,456", formats: indian).input, "123456")
    }

    func testTimesAreShown() {
        XCTAssertEqual(CellFormatter.display(.number(0.5), format: .time), "12:00")
        XCTAssertEqual(CellFormatter.display(.number(46023.75), format: .dateTime, formats: .us), "1/1/2026 18:00")
    }
}

final class SheetModelTests: XCTestCase {

    func testCellNames() {
        XCTAssertEqual(CellRef.columnName(0), "A")
        XCTAssertEqual(CellRef.columnName(25), "Z")
        XCTAssertEqual(CellRef.columnName(26), "AA")
        XCTAssertEqual(CellRef.columnName(701), "ZZ")
        XCTAssertEqual(CellRef.columnName(702), "AAA")
        XCTAssertEqual(CellRef.columnIndex("AA"), 26)
        XCTAssertEqual(CellRef("$B$7"), CellRef(row: 6, col: 1))
        XCTAssertNil(CellRef("A0"))
        XCTAssertNil(CellRef("1A"))
        XCTAssertNil(CellRef("ABCD1"))
        XCTAssertEqual(CellRange("C3:A1")?.name, "A1:C3")
        XCTAssertNil(CellRange("A1:"))
    }

    func testInsertAndDeleteRowsMoveCellsAndFormulas() {
        var s = Sheet(name: "S")
        s.setInput("1", at: ref("A1"))
        s.setInput("2", at: ref("A2"))
        s.setInput("=SUM(A1:A2)", at: ref("A3"))
        s.colWidths[2] = 150

        s.apply(.insertRows(at: 1, count: 1))
        XCTAssertEqual(s.input(ref("A1")), "1")
        XCTAssertEqual(s.input(ref("A2")), "")
        XCTAssertEqual(s.input(ref("A3")), "2")
        XCTAssertEqual(s.input(ref("A4")), "=SUM(A1:A3)")

        s.apply(.deleteRows(at: 0, count: 1))
        XCTAssertEqual(s.input(ref("A2")), "2")
        XCTAssertEqual(s.input(ref("A3")), "=SUM(A1:A2)")
        XCTAssertEqual(Calculator(sheet: s).value(at: ref("A3")), .number(2))

        s.apply(.insertColumns(at: 1, count: 1))
        XCTAssertEqual(s.colWidths[3], 150, "custom widths move with their column")
        XCTAssertNil(s.colWidths[2])
    }

    func testSortKeepsRowsTogether() {
        var s = Sheet(name: "S")
        Templates.fill(&s, [["Name", "Score", "Double"], ["Bea", "72", "=B2*2"], ["Al", "95", "=B3*2"], ["Cy", "88", "=B4*2"], ["Dee", "", ""]])
        let calc = Calculator(sheet: s)
        s.sort(CellRange("A1:C5")!, by: 1, ascending: false, hasHeader: true) { calc.value(at: $0) }
        XCTAssertEqual(s.input(ref("A1")), "Name")
        XCTAssertEqual((2...5).map { s.input(ref("A\($0)")) }, ["Al", "Cy", "Bea", "Dee"], "empty keys go last")
        XCTAssertEqual(s.input(ref("C2")), "=B2*2", "formulas follow their row")
        XCTAssertEqual(Calculator(sheet: s).value(at: ref("C2")), .number(190))
    }

    func testChartDataFromRange() {
        let s = calc(["A1": "Region", "B1": "Jan", "C1": "Feb",
                      "A2": "North", "B2": "10", "C2": "12",
                      "A3": "South", "B3": "7", "C3": "-2",
                      "A4": "East", "B4": "5", "C4": "9"])
        let data = ChartData.make(range: CellRange("A1:C4")!, value: { s.value(at: $0) },
                                  text: { CellFormatter.display(s.value(at: $0), format: .general) })
        XCTAssertEqual(data?.seriesNames, ["Jan", "Feb"])
        XCTAssertEqual(data?.categories, ["North", "South", "East"])
        XCTAssertEqual(data?.points.count, 6)
        XCTAssertEqual(data?.pieSlices.map(\.value), [10, 7, 5])

        let row = ChartData.make(range: CellRange("B2:C2")!, value: { s.value(at: $0) }, text: { _ in "" })
        XCTAssertEqual(row?.categories, ["Column B", "Column C"])
        XCTAssertEqual(row?.seriesNames.count, 1)

        XCTAssertNil(ChartData.make(range: CellRange("A1:A4")!, value: { s.value(at: $0) }, text: { _ in "" }),
                     "labels without numbers can't be charted")
    }

    func testTemplatesCalculate() {
        for t in Templates.all {
            let wb = t.make()
            let c = Calculator(sheet: wb.sheets[0])
            for (r, cell) in wb.sheets[0].cells where cell.isFormula {
                if case .error(let e) = c.value(at: r) { XCTFail("\(t.id) \(r.name) = \(e.rawValue)") }
            }
        }
        let loan = Calculator(sheet: Templates.loan().sheets[0])
        guard case .number(let payment) = loan.value(at: ref("B4")) else { return XCTFail("no payment") }
        XCTAssertEqual(payment, 489.15, accuracy: 0.02)
    }
}
