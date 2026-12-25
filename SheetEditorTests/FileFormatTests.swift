import XCTest
@testable import SheetEditor

private func ref(_ name: String) -> CellRef { CellRef(name)! }

final class ZipTests: XCTestCase {

    func testCRC32KnownValues() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(CRC32.checksum(Data()), 0)
    }

    func testStoredAndDeflatedEntriesRoundTrip() throws {
        let big = Data(String(repeating: "spreadsheet cell ", count: 600).utf8)
        var w = ZipWriter()
        w.add("a.txt", data: Data("hello".utf8))
        w.add("folder/b.xml", data: big, deflate: true)
        w.add("empty.txt", data: Data())
        w.add("unicode-名前.txt", data: Data("✓".utf8))
        let zip = try ZipReader(data: w.finish())

        XCTAssertEqual(zip.entries["a.txt"]?.method, 0)
        XCTAssertEqual(zip.entries["folder/b.xml"]?.method, 8)
        XCTAssertLessThan(zip.entries["folder/b.xml"]?.compressedSize ?? .max, big.count)
        XCTAssertEqual(try zip.read("a.txt"), Data("hello".utf8))
        XCTAssertEqual(try zip.read("folder/b.xml"), big)
        XCTAssertEqual(try zip.read("empty.txt"), Data())
        XCTAssertEqual(try zip.read("unicode-名前.txt"), Data("✓".utf8))
        XCTAssertEqual(try zip.read("/A.TXT"), Data("hello".utf8), "lookup ignores case and a leading slash")
        XCTAssertThrowsError(try zip.read("missing.xml"))
    }

    func testCorruptionIsDetected() throws {
        var w = ZipWriter()
        w.add("a.txt", data: Data("hello world".utf8))
        var bytes = w.finish()
        let at = try XCTUnwrap(bytes.range(of: Data("hello".utf8))).lowerBound
        bytes[at] ^= 0xFF
        XCTAssertThrowsError(try ZipReader(data: bytes).read("a.txt"))
        XCTAssertThrowsError(try ZipReader(data: Data("not a zip file at all, just text".utf8)))
        XCTAssertThrowsError(try ZipReader(data: Data()))
    }
}

final class XLSXTests: XCTestCase {

    private func sampleWorkbook() -> Workbook {
        var s1 = Sheet(name: "Budget & Plan")
        s1.setInput("Item", at: ref("A1"))
        s1.setInput("Amount", at: ref("B1"))
        s1.setInput("Rent", at: ref("A2"))
        s1.setInput("1500", at: ref("B2"))
        s1.setInput("  padded <tag> & \"quotes\"", at: ref("A3"))
        s1.setInput("0.25", at: ref("B3"))
        s1.setInput("'00123", at: ref("A4"))
        s1.setInput("46023", at: ref("B4"))
        s1.setInput("TRUE", at: ref("A5"))
        s1.setInput("=SUM(B2:B4)", at: ref("B5"))
        s1.setInput("=CONCAT(A2,\"!\")", at: ref("C5"))
        s1.setInput("=IF(B2>1000,\"high\",\"low\")", at: ref("D5"))
        s1.setInput("=1/0", at: ref("E5"))
        s1.setInput("Ünïcødé ✓ 日本", at: ref("A6"))
        s1.setInput("-0.5", at: ref("B6"))
        s1.setStyle(CellStyle(bold: true, textColor: "14532D", fillColor: "DCFCE7", format: .general, alignment: .center), at: ref("A1"))
        s1.setStyle(CellStyle(bold: true), at: ref("B1"))
        s1.setStyle(CellStyle(format: .currency), at: ref("B2"))
        s1.setStyle(CellStyle(format: .percent, alignment: .right), at: ref("B3"))
        s1.setStyle(CellStyle(format: .date), at: ref("B4"))
        s1.setStyle(CellStyle(format: .number), at: ref("B6"))
        s1.setStyle(CellStyle(fillColor: "FEF9C3"), at: ref("C1"))
        s1.colWidths[0] = 150

        var s2 = Sheet(name: "Second")
        s2.setInput("42", at: ref("A1"))
        s2.setInput("=A1*2", at: ref("B1"))
        return Workbook(name: "Round Trip", sheets: [s1, s2, Sheet(name: "Empty")])
    }

    func testWriteThenReadRoundTrip() throws {
        let original = sampleWorkbook()
        let back = try XLSXReader.read(XLSXWriter.write(original), name: "Round Trip")

        XCTAssertEqual(back.sheets.map(\.name), ["Budget & Plan", "Second", "Empty"])
        let s1 = original.sheets[0], r1 = back.sheets[0]
        XCTAssertEqual(Set(r1.cells.keys), Set(s1.cells.keys))
        for (ref, cell) in s1.cells {
            XCTAssertEqual(r1.input(ref), cell.input, "input of \(ref.name)")
            XCTAssertEqual(r1.style(ref), cell.style, "style of \(ref.name)")
        }
        XCTAssertEqual(r1.width(of: 0), 150, accuracy: 1)
        XCTAssertNil(r1.colWidths[1])

        let calc = Calculator(sheet: r1)
        XCTAssertEqual(calc.value(at: ref("B5")), .number(1500 + 0.25 + 46023))
        XCTAssertEqual(calc.value(at: ref("C5")), .text("Rent!"))
        XCTAssertEqual(calc.value(at: ref("D5")), .text("high"))
        XCTAssertEqual(calc.value(at: ref("A4")), .text("00123"))
        XCTAssertEqual(back.sheets[1].input(ref("B1")), "=A1*2")
        XCTAssertTrue(back.sheets[2].cells.isEmpty)
    }

    func testPackageHasEveryRequiredPartAndValidXML() throws {
        let zip = try ZipReader(data: XLSXWriter.write(sampleWorkbook()))
        let required = ["[Content_Types].xml", "_rels/.rels", "docProps/core.xml", "docProps/app.xml",
                        "xl/workbook.xml", "xl/_rels/workbook.xml.rels", "xl/styles.xml", "xl/sharedStrings.xml",
                        "xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml", "xl/worksheets/sheet3.xml"]
        for name in required { XCTAssertTrue(zip.contains(name), "missing \(name)") }
        XCTAssertEqual(zip.order.first, "[Content_Types].xml", "content types come first, like Excel writes them")
        for name in zip.order {
            XCTAssertEqual(zip.entries[name]?.method, 0, "\(name) should be stored")
            XCTAssertNoThrow(try XMLTree.parse(try zip.read(name)), "\(name) is not well-formed XML")
        }

        let types = String(decoding: try zip.read("[Content_Types].xml"), as: UTF8.self)
        XCTAssertTrue(types.contains("/xl/worksheets/sheet3.xml"))
        let styles = try XMLTree.parse(try zip.read("xl/styles.xml"))
        let fills = styles.child("fills")?.children("fill") ?? []
        XCTAssertGreaterThanOrEqual(fills.count, 2)
        XCTAssertEqual(fills[1].child("patternFill")?["patternType"], "gray125")
        XCTAssertEqual(styles.child("cellXfs")?["count"], String(styles.child("cellXfs")?.children("xf").count ?? -1))

        let sheet = String(decoding: try zip.read("xl/worksheets/sheet1.xml"), as: UTF8.self)
        XCTAssertTrue(sheet.contains("<f>_xlfn.CONCAT(A2,&quot;!&quot;)</f>"), "CONCAT gets Excel's _xlfn prefix")
        XCTAssertTrue(sheet.contains("<c r=\"E5\"><f>1/0</f></c>"), "errors are left for Excel to calculate")
        // <cols> must come before <sheetData> in SpreadsheetML.
        let cols = try XCTUnwrap(sheet.range(of: "<cols>")).lowerBound
        let data = try XCTUnwrap(sheet.range(of: "<sheetData>")).lowerBound
        XCTAssertLessThan(cols, data)
    }

    func testSheetNamesAreMadeValidForExcel() {
        XCTAssertEqual(XLSXWriter.sheetNames(["a/b", "A/B", "", String(repeating: "x", count: 40)]),
                       ["ab", "AB (2)", "Sheet3", String(repeating: "x", count: 31)])
    }

    func testReadsExcelStyleFile() throws {
        let wb = try XLSXReader.read(Fixtures.excelStyleXLSX, name: "Fixture")
        XCTAssertEqual(wb.name, "Fixture")
        XCTAssertEqual(wb.sheets.map(\.name), ["Prices", "Notes & Data"])

        let s = wb.sheets[0]
        let calc = Calculator(sheet: s)
        XCTAssertEqual(s.input(ref("A1")), "Item")
        XCTAssertEqual(s.style(ref("A1")).bold, true)
        XCTAssertEqual(s.style(ref("A1")).textColor, "FF0000")
        XCTAssertEqual(s.style(ref("A1")).fillColor, "FFFF00")
        XCTAssertEqual(s.input(ref("A2")), "Coffee beans", "rich text runs join; phonetic hints are skipped")
        XCTAssertEqual(s.style(ref("B2")).format, .currency)
        XCTAssertEqual(calc.value(at: ref("B2")), .number(12.5))
        XCTAssertEqual(s.input(ref("C2")), "=B2*2")
        XCTAssertEqual(s.input(ref("C3")), "=B3*2", "shared formula is translated to its own row")
        XCTAssertEqual(calc.value(at: ref("C3")), .number(8.5))
        XCTAssertEqual(s.style(ref("D2")).format, .date)
        XCTAssertEqual(CellFormatter.display(calc.value(at: ref("D2")), format: .date), "1/1/2026")
        XCTAssertEqual(s.input(ref("D3")), "Line\nbreak", "_x000A_ escapes are decoded")
        XCTAssertNil(s.cells[ref("E3")], "a bad shared-string index is ignored")
        XCTAssertEqual(calc.value(at: ref("E2")), .bool(true))
        XCTAssertEqual(s.input(ref("F2")), "=CONCAT(A2,\" x\")", "_xlfn. prefix is removed")
        XCTAssertEqual(calc.value(at: ref("F2")), .text("Coffee beans x"))
        XCTAssertEqual(calc.value(at: ref("G2")), .number(7), "unsupported VLOOKUP shows Excel's cached value")
        XCTAssertEqual(s.style(ref("H2")).format, .percent)
        XCTAssertEqual(s.style(ref("H2")).alignment, .center)
        XCTAssertEqual(s.input(ref("A3")), "Tea & Honey")
        XCTAssertEqual(calc.value(at: ref("B4")), .number(16.75))
        XCTAssertEqual(calc.value(at: ref("C4")), .error(.div0))
        XCTAssertEqual(s.width(of: 0), 145, accuracy: 1)
        XCTAssertEqual(s.colWidths.count, 1, "the 'rest of the sheet' column span is ignored")

        let notes = wb.sheets[1]
        XCTAssertEqual(notes.input(ref("A1")), "Left", "prefixed namespaces and missing r attributes")
        XCTAssertEqual(notes.input(ref("B1")), "42")
        XCTAssertEqual(notes.input(ref("A2")), "'007", "numeric-looking text stays text")
    }

    func testNumberFormatsOfOtherAppsAreRecognisedAndKept() throws {
        func style(_ id: Int, _ code: String?) -> CellStyle {
            var s = CellStyle()
            StyleTable.apply(id: id, code: code, to: &s)
            return s
        }
        XCTAssertEqual(style(165, "[$-409]mmmm d, yyyy").format, .date)
        XCTAssertEqual(style(165, "[h]:mm:ss").format, .time)
        XCTAssertEqual(style(22, nil).format, .dateTime)
        XCTAssertEqual(style(43, nil).format, .number)
        XCTAssertEqual(style(165, "#,##0.00\\ \"kr\"").format, .number)
        let euro = style(165, "#,##0.00\\ [$€-407]")
        XCTAssertEqual(euro.format, .currency)
        XCTAssertEqual(euro.currency, "€")
        XCTAssertEqual(CellFormatter.display(.number(5), style: euro, formats: .us), "€5.00")

        var sheet = Sheet(name: "S")
        for (i, s) in [euro, style(165, "[h]:mm"), style(3, nil), CellStyle(format: .time), CellStyle(format: .dateTime)].enumerated() {
            sheet.cells[CellRef(row: i, col: 0)] = Cell(input: "1", style: s)
        }
        let back = try XLSXReader.read(XLSXWriter.write(Workbook(name: "F", sheets: [sheet])), name: "F")
        XCTAssertEqual(back.sheets[0].cells, sheet.cells)
        var changed = euro
        changed.format = .currency
        XCTAssertEqual(changed, CellStyle(format: .currency), "a format chosen in the app replaces the one from the file")
    }

    func testFormulasExcelCantReadAreExportedAsValuesOrText() throws {
        var s = Sheet(name: "S")
        s.setInput("=A9+", at: ref("A1"))
        s.setInput("=SUM(1;2)", at: ref("A2"))
        s.cells[ref("A3")] = Cell(input: "=Table1[Total]", cached: "12")
        s.cells[ref("A4")] = Cell(input: "=IFS(A9>1,2)", cached: "3")
        let zip = try ZipReader(data: XLSXWriter.write(Workbook(name: "F", sheets: [s])))
        let xml = String(decoding: try zip.read("xl/worksheets/sheet1.xml"), as: UTF8.self)
        XCTAssertTrue(xml.contains("<c r=\"A1\" t=\"s\">"))
        XCTAssertTrue(xml.contains("<f>SUM(1,2)</f>"))
        XCTAssertTrue(xml.contains("<c r=\"A3\"><v>12</v></c>"))
        XCTAssertTrue(xml.contains("<f>_xlfn.IFS(A9&gt;1,2)</f>"))
    }

    func testDefinedNamesSurviveARoundTrip() throws {
        var wb = sampleWorkbook()
        wb.definedNames = [DefinedName(attributes: ["name": "Tax"], text: "Second!$A$1", sheet: nil),
                           DefinedName(attributes: ["name": "_xlnm.Print_Area"], text: "Second!$A$1:$B$2", sheet: wb.sheets[1].id)]
        let back = try XLSXReader.read(XLSXWriter.write(wb), name: "Names")
        XCTAssertEqual(back.definedNames?.map(\.text), ["Second!$A$1", "Second!$A$1:$B$2"])
        XCTAssertEqual(back.definedNames?.last?.sheet, back.sheets[1].id)
        let json = try JSONDecoder().decode(Workbook.self, from: JSONEncoder().encode(wb))
        XCTAssertEqual(json.definedNames, wb.definedNames)
    }

    func testPasswordProtectedFileIsRecognised() {
        var data = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
        XCTAssertFalse(SpreadsheetFile.isPasswordProtected(data))
        data.append("EncryptedPackage".data(using: .utf16LittleEndian)!)
        XCTAssertTrue(SpreadsheetFile.isPasswordProtected(data))
    }

    func testRejectsNonWorkbookZip() {
        var w = ZipWriter()
        w.add("hello.txt", data: Data("hi".utf8))
        XCTAssertThrowsError(try XLSXReader.read(w.finish(), name: "x"))
    }
}

final class CSVTests: XCTestCase {

    func testQuotesCommasAndLineBreaks() {
        let text = "name,notes,amount\r\n\"Smith, Jane\",\"She said \"\"hi\"\"\",12.50\r\nBob,\"two\nlines\",\r\n,,\r\n"
        XCTAssertEqual(CSV.parse(text), [
            ["name", "notes", "amount"],
            ["Smith, Jane", "She said \"hi\"", "12.50"],
            ["Bob", "two\nlines", ""],
            ["", "", ""],
        ])
    }

    func testDelimiterDetection() {
        XCTAssertEqual(CSV.parse("a;b;c\n1;2;3"), [["a", "b", "c"], ["1", "2", "3"]])
        XCTAssertEqual(CSV.detectDelimiter("x\ty\tz\n1,2"), "\t")
        XCTAssertEqual(CSV.detectDelimiter("a,b;c"), ",", "ties prefer commas")
        XCTAssertEqual(CSV.detectDelimiter("\"a;b;c\",d\n"), ",", "delimiters inside quotes don't count")
    }

    func testBOMEmptyQuotedFieldsAndLF() {
        XCTAssertEqual(CSV.parse("\u{FEFF}a,b\n1,2\n"), [["a", "b"], ["1", "2"]])
        XCTAssertEqual(CSV.parse("\"\",x\n"), [["", "x"]])
        XCTAssertEqual(CSV.parse("solo"), [["solo"]])
        XCTAssertEqual(CSV.parse(""), [])
        XCTAssertEqual(CSV.parse("a,b\n\n1,2"), [["a", "b"], ["1", "2"]], "blank lines are skipped")
    }

    func testWriteEscapesAndRoundTrips() {
        let rows = [["plain", "has,comma", "has \"quote\""], ["multi\nline", " lead", ""]]
        XCTAssertEqual(CSV.parse(CSV.write(rows)), rows)
        XCTAssertEqual(CSV.write([["a,b", "c"]]), "\"a,b\",c\r\n")
        XCTAssertEqual(CSV.escape("x\"y"), "\"x\"\"y\"")
    }

    func testSheetFromCSVKeepsNumbersAndNeverMakesFormulas() {
        let sheet = CSV.sheet(from: [["Name", "Qty"], ["=cmd", "007"], ["Ann", " 3.5 "]], name: "S")
        let calc = Calculator(sheet: sheet)
        XCTAssertEqual(calc.value(at: ref("A2")), .text("=cmd"))
        XCTAssertEqual(calc.value(at: ref("B2")), .text("007"), "codes keep their zeros")
        XCTAssertEqual(calc.value(at: ref("B3")), .number(3.5))
        XCTAssertEqual(sheet.input(ref("A1")), "Name")
    }

    func testExportUsesDisplayedValues() {
        var s = Sheet(name: "S")
        s.setInput("Total", at: ref("A1"))
        s.setInput("1234.5", at: ref("B1"))
        s.setStyle(CellStyle(format: .currency), at: ref("B1"))
        s.setInput("=B1*2", at: ref("C1"))
        XCTAssertEqual(CSV.export(s, calc: Calculator(sheet: s)), "Total,\"$1,234.50\",2469\r\n")
    }

    func testClipboardTabs() {
        XCTAssertEqual(CSV.parseClipboard("a\tb, c\n1\t2"), [["a", "b, c"], ["1", "2"]])
        XCTAssertEqual(CSV.parseClipboard("Hello, world\n\nBye"), [["Hello, world"], [""], ["Bye"]])
    }

    func testBlankLinesKeepTheRowsBelowInPlace() throws {
        let wb = try SpreadsheetFile.workbook(from: Data("a\n\nb\n".utf8), kind: .csv, name: "x")
        XCTAssertEqual(wb.sheets[0].input(ref("A3")), "b")
    }
}

@MainActor
final class StoreAndEditorTests: XCTestCase {

    private func tempStore() -> WorkbookStore {
        WorkbookStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("xls-\(UUID().uuidString)"))
    }

    func testFreeLimitAndUniqueNames() {
        let store = tempStore()
        XCTAssertTrue(store.canAddWorkbook(isPro: false))
        let a = store.add(.blank(name: "Budget"))
        store.add(.blank(name: "Budget"))
        store.add(.blank(name: "Other"))
        XCTAssertEqual(Set(store.workbooks.map(\.name)), ["Budget", "Budget 2", "Other"])
        XCTAssertFalse(store.canAddWorkbook(isPro: false), "free holds 3")
        XCTAssertTrue(store.canAddWorkbook(isPro: true))

        store.rename(a, to: "Renamed")
        XCTAssertEqual(store.load(a)?.name, "Renamed")
        store.delete(a)
        XCTAssertNil(store.load(a))
        XCTAssertTrue(store.canAddWorkbook(isPro: false))
    }

    func testSaveAndReloadKeepsEverything() {
        let store = tempStore()
        var wb = Templates.invoice()
        wb.sheets.append(Sheet(name: "Notes"))
        let id = store.add(wb)
        let reopened = WorkbookStore(directory: store.root)
        let loaded = reopened.load(id)
        XCTAssertEqual(loaded?.sheets.count, 2)
        XCTAssertEqual(loaded?.sheets[0].cells, wb.sheets[0].cells)
        XCTAssertEqual(loaded?.sheets[0].colWidths, wb.sheets[0].colWidths)
        XCTAssertEqual(reopened.workbooks.first?.preview.first?.first, "INVOICE")
    }

    func testImportCSVXLSXAndLegacyXLS() throws {
        let store = tempStore()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("in-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let csv = dir.appendingPathComponent("Prices.csv")
        try Data("item,price\ntea,3\n".utf8).write(to: csv)
        guard case .workbook(let csvID) = try store.importFile(at: csv, isPro: false) else { return XCTFail("csv") }
        XCTAssertEqual(store.load(csvID)?.sheets[0].input(ref("B2")), "3")

        let xlsx = dir.appendingPathComponent("Fixture.xlsx")
        try Fixtures.excelStyleXLSX.write(to: xlsx)
        guard case .workbook(let xlsxID) = try store.importFile(at: xlsx, isPro: false) else { return XCTFail("xlsx") }
        XCTAssertEqual(store.load(xlsxID)?.sheets.count, 2)

        let xls = dir.appendingPathComponent("Old.xls")
        try Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0, 0, 0, 0]).write(to: xls)
        guard case .legacy = try store.importFile(at: xls, isPro: false) else { return XCTFail("xls") }
        XCTAssertEqual(store.legacyFiles.count, 1)
        XCTAssertEqual(store.workbooks.count, 2, ".xls files don't count against the free limit")

        store.add(.blank(name: "Third"))
        XCTAssertThrowsError(try store.importFile(at: csv, isPro: false)) { error in
            guard case StoreError.limitReached = error else { return XCTFail("expected the free limit, got \(error)") }
        }
        XCTAssertNoThrow(try store.importFile(at: csv, isPro: true))
    }

    func testEditorCommitFormatsProGateAndUndo() {
        var saved: Workbook?
        let model = EditorModel(workbook: .blank(name: "T")) { saved = $0 }
        XCTAssertEqual(model.commit("$12.50", at: ref("A1"), isPro: false), .saved)
        XCTAssertEqual(model.sheet.input(ref("A1")), "12.5")
        XCTAssertEqual(model.sheet.style(ref("A1")).format, .currency)
        XCTAssertEqual(model.display(at: ref("A1")), "$12.50")

        XCTAssertEqual(model.commit("=IF(A1>10,\"yes\",\"no\")", at: ref("B1"), isPro: false), .needsPro)
        XCTAssertEqual(model.sheet.input(ref("B1")), "")
        XCTAssertEqual(model.commit("=IF(A1>10,\"yes\",\"no\")", at: ref("B1"), isPro: true), .saved)
        XCTAssertEqual(model.value(at: ref("B1")), .text("yes"))
        XCTAssertEqual(model.commit("=SUM(A1:A2)*2", at: ref("C1"), isPro: false), .saved, "basic functions are free")
        XCTAssertEqual(model.value(at: ref("C1")), .number(25))

        model.select(ref("A1"))
        model.insertRow(below: false)
        XCTAssertEqual(model.sheet.input(ref("A2")), "12.5")
        XCTAssertEqual(model.sheet.input(ref("C2")), "=SUM(A2:A3)*2")
        model.undo()
        XCTAssertEqual(model.sheet.input(ref("A1")), "12.5")
        model.redo()
        XCTAssertEqual(model.sheet.input(ref("A2")), "12.5")

        model.select(ref("D5"))
        XCTAssertEqual(model.paste("1\t2\n3\t=4"), 4)
        XCTAssertEqual(model.value(at: ref("E5")), .number(2))
        XCTAssertEqual(model.value(at: ref("E6")), .text("=4"), "pasted text never becomes a formula")
        XCTAssertEqual(model.selection, CellRange("D5:E6"))
        XCTAssertEqual(model.copySelection(), "1\t2\n3\t=4")

        model.saveNow()
        XCTAssertEqual(saved?.sheets[0].input(ref("D5")), "1")
    }

    func testCopyKeepsFormulasAndFormats() {
        let model = EditorModel(workbook: .blank(name: "T")) { _ in }
        model.commit("$2.50", at: ref("A1"), isPro: false)
        model.commit("=A1*2", at: ref("B1"), isPro: false)
        model.select(CellRange("A1:B1")!)
        let text = model.copySelection()
        XCTAssertEqual(text, "$2.50\t5")
        model.select(ref("A3"))
        XCTAssertEqual(model.paste(text), 2)
        XCTAssertEqual(model.sheet.input(ref("B3")), "=A3*2")
        XCTAssertEqual(model.sheet.style(ref("A3")).format, .currency)
        model.undo()
        XCTAssertEqual(model.sheet.input(ref("B3")), "")
    }

    func testCopyBetweenWorkbooksKeepsFormulas() {
        let first = EditorModel(workbook: .blank(name: "One")) { _ in }
        first.commit("4", at: ref("A1"), isPro: false)
        first.commit("=A1*3", at: ref("B1"), isPro: false)
        first.select(CellRange("A1:B1")!)
        let text = first.copySelection()

        let second = EditorModel(workbook: .blank(name: "Two")) { _ in }
        second.select(ref("A2"))
        XCTAssertEqual(second.paste(text), 2)
        XCTAssertEqual(second.sheet.input(ref("B2")), "=A2*3", "The formula comes along, moved to the new row")
        XCTAssertEqual(second.display(at: ref("B2")), "12")
        second.commit("5", at: ref("A2"), isPro: false)
        XCTAssertEqual(second.display(at: ref("B2")), "15")
        XCTAssertEqual(first.sheet.input(ref("B2")), "", "The first workbook is untouched")
    }

    func testSavesOnlyAfterAChange() {
        var saves = 0
        let model = EditorModel(workbook: .blank(name: "T")) { _ in saves += 1 }
        model.saveNow()
        XCTAssertEqual(saves, 0)
        model.commit("1", at: ref("A1"), isPro: false)
        model.saveNow()
        XCTAssertEqual(saves, 1)
    }

    func testFailedSaveIsReportedAndKept() throws {
        let store = tempStore()
        var wb = Workbook.blank(name: "Budget")
        store.save(wb)
        let books = store.root.appendingPathComponent("Workbooks")
        try FileManager.default.removeItem(at: books)
        wb.sheets[0].setInput("5", at: ref("A1"))
        XCTAssertFalse(store.save(wb))
        XCTAssertTrue(store.showSaveError)
        XCTAssertEqual(store.load(wb.id)?.sheets[0].input(ref("A1")), "5", "the edit isn't lost")

        try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
        store.retrySave()
        XCTAssertEqual(WorkbookStore(directory: store.root).load(wb.id)?.sheets[0].input(ref("A1")), "5")
    }

    func testDamagedFileIsNeverReplaced() throws {
        let store = tempStore()
        let id = store.add(.blank(name: "Budget"))
        let file = store.root.appendingPathComponent("Workbooks").appendingPathComponent(id.uuidString + ".xlsheet")
        try Data("damaged".utf8).write(to: file)
        let model = EditorModel.open(id, in: store)
        XCTAssertTrue(model.isUnreadable)
        model.commit("1", at: ref("A1"), isPro: false)
        model.saveNow()
        XCTAssertEqual(try Data(contentsOf: file), Data("damaged".utf8))
    }

    func testSavedValuesAreMarkedWhenTheirInputChanges() {
        var first = Sheet(name: "Data")
        first.setInput("1", at: ref("A1"))
        first.cells[ref("B1")] = Cell(input: "=VLOOKUP(A1,D1:E9,2,FALSE)", cached: "42")
        var second = Sheet(name: "Report")
        second.cells[ref("A1")] = Cell(input: "=Data!A1", cached: "1")
        let model = EditorModel(workbook: Workbook(name: "T", sheets: [first, second])) { _ in }
        model.commit("x", at: ref("C5"), isPro: false)
        XCTAssertFalse(model.isStale(ref("B1")))
        model.commit("2", at: ref("A1"), isPro: false)
        XCTAssertTrue(model.isStale(ref("B1")))
        XCTAssertEqual(model.workbook.sheets[1].cells[ref("A1")]?.stale, true)
        XCTAssertEqual(model.value(at: ref("B1")), .number(42))
    }

    func testOtherSheetsFollowInsertsAndRenames() {
        var first = Sheet(name: "Data")
        first.setInput("1", at: ref("A5"))
        var second = Sheet(name: "Report")
        second.cells[ref("A1")] = Cell(input: "=Data!A5+A5", cached: "1")
        var wb = Workbook(name: "T", sheets: [first, second])
        wb.definedNames = [DefinedName(attributes: ["name": "Total"], text: "Data!$A$5", sheet: nil)]
        let model = EditorModel(workbook: wb) { _ in }
        model.insertRow(below: false)
        XCTAssertEqual(model.workbook.sheets[1].input(ref("A1")), "=Data!A6+A5")
        XCTAssertEqual(model.workbook.definedNames?.first?.text, "Data!$A$6")
        model.renameSheet(0, to: "My Data")
        XCTAssertEqual(model.workbook.sheets[1].input(ref("A1")), "='My Data'!A6+A5")
    }

    func testFindAndXLSXExport() throws {
        let model = EditorModel(workbook: Templates.budget()) { _ in }
        let hits = model.find("groceries")
        XCTAssertEqual(hits.map(\.ref), [ref("A5")])
        let back = try XLSXReader.read(model.xlsxData(), name: "Budget")
        XCTAssertEqual(back.sheets[0].input(ref("D11")), "=B11-C11")
        XCTAssertFalse(model.pdfData().isEmpty)
    }
}

/// Thumbnails on the home screen: what they show, what they cost, and the on-disk cache.
@MainActor
final class PreviewTests: XCTestCase {

    private func tempStore() -> WorkbookStore {
        WorkbookStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("xls-\(UUID().uuidString)"))
    }

    func testGridPreviewShowsCornerAsDisplayed() {
        let grid = GridPreview.make(sheet: Templates.budget().sheets[0])
        XCTAssertEqual(grid.rows.count, GridPreview.rowCount)
        XCTAssertEqual(grid.widths, [150, 92, 92, 92, 92])
        XCTAssertEqual(grid.rows[2][0].fillColor, "DBEAFE")
        XCTAssertTrue(grid.rows[2][0].bold)
        XCTAssertEqual(grid.rows[4][1].text, "$500.00")
        XCTAssertEqual(grid.rows[4][1].side, .right)
        XCTAssertEqual(grid.rows[4][3].text, "$37.65", "formulas show their result")
        XCTAssertEqual(grid.rows[1][0], PreviewCell())
    }

    func testChartPreviewSkipsTotalsAndFlags() {
        let budget = ChartPreview.make(sheet: Templates.budget().sheets[0])
        XCTAssertEqual(budget?.title, "Budget")
        XCTAssertEqual(budget?.values, [1500, 500, 220, 180, 150, 600, 150], "the total row is a formula")
        XCTAssertEqual(budget?.labels.first, "Rent")
        XCTAssertEqual(budget?.range, CellRange("A3:C10"))
        XCTAssertEqual(ChartPreview.make(sheet: Templates.invoice().sheets[0])?.title, "Unit price")
        XCTAssertNil(ChartPreview.make(sheet: Templates.todo().sheets[0]), "done flags are not a chart")
        XCTAssertNil(ChartPreview.make(sheet: Sheet(name: "Empty")))
    }

    func testPartialCalculatorLoadsOnlyWhatIsRead() {
        var s = Sheet(name: "S")
        Templates.fill(&s, [["=SUM(C1:C3)+B1", "=C1*2", "1"], ["", "", "2"], ["", "", "3"], ["=A1", "9", "9"]])
        let needed = PartialCalculator.precedents(of: [ref("A1")], in: s)
        XCTAssertEqual(needed, [ref("A1"), ref("B1"), ref("C1"), ref("C2"), ref("C3")])
        XCTAssertEqual(PartialCalculator.calculator(for: [ref("A1")], in: s).value(at: ref("A1")), .number(8))
    }

    func testPartialCalculatorFallsBackToFullCalculation() {
        var s = Sheet(name: "S")
        for r in 0..<1_000 {
            s.setInput("1", at: CellRef(row: r, col: 0))
            s.setInput("=SUM(A$1:A\(r + 1))", at: CellRef(row: r, col: 1))
        }
        s.setInput("=SUM(B1:B1000)", at: ref("C1"))
        XCTAssertNil(PartialCalculator.precedents(of: [ref("C1")], in: s), "too many lookups")
        XCTAssertEqual(PartialCalculator.calculator(for: [ref("C1")], in: s).value(at: ref("C1")), .number(500_500))
    }

    func testReopeningUsesCachedSummaryAndNoticesChanges() throws {
        let store = tempStore()
        let id = store.add(Templates.budget())
        let file = store.root.appendingPathComponent("Workbooks/\(id.uuidString).xlsheet")
        let info = try FileManager.default.attributesOfItem(atPath: file.path)
        let size = try XCTUnwrap(info[.size] as? NSNumber).intValue
        let date = try XCTUnwrap(info[.modificationDate] as? Date)

        // Unreadable workbook, same size and date: the card can only come from the cache.
        try Data(repeating: 32, count: size).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let cached = WorkbookStore(directory: store.root)
        XCTAssertEqual(cached.workbooks.first?.name, "Monthly Budget")
        XCTAssertEqual(cached.workbooks.first?.grid, store.workbooks.first?.grid)
        XCTAssertEqual(cached.workbooks.first?.chart, store.workbooks.first?.chart)

        // Another date means another file: the cache is not trusted, and this one doesn't load.
        try FileManager.default.setAttributes([.modificationDate: date.addingTimeInterval(60)], ofItemAtPath: file.path)
        XCTAssertTrue(WorkbookStore(directory: store.root).workbooks.isEmpty)
    }

    func testLibraryWithoutSummariesIsRebuilt() throws {
        let store = tempStore()
        store.add(Templates.expenses())
        try FileManager.default.removeItem(at: store.root.appendingPathComponent("Summaries"))
        XCTAssertEqual(WorkbookStore(directory: store.root).workbooks.first?.grid, store.workbooks.first?.grid)
    }
}
