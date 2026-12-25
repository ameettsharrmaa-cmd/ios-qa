import XCTest
@testable import SheetEditor

/// Files made by Excel itself, and CSV files as other programs write them: opened, calculated, saved back
/// and opened again. The files are added on CI only.
@MainActor
final class SampleFileTests: XCTestCase {
    private final class Token {}

    private func sample(_ file: String) throws -> URL {
        let name = file as NSString
        guard let url = Bundle(for: Token.self).url(forResource: name.deletingPathExtension, withExtension: name.pathExtension) else {
            throw XCTSkip("Sample files are only added on CI")
        }
        return url
    }

    private func ref(_ name: String) -> CellRef { CellRef(name)! }

    private func store() -> WorkbookStore {
        WorkbookStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("samples-\(UUID().uuidString)"))
    }

    func testExcelWorkbookOpensCalculatesAndSavesBack() throws {
        let wb = try XLSXReader.read(try Data(contentsOf: try sample("Workshop budget.xlsx")), name: "Workshop budget")
        XCTAssertEqual(wb.sheets.map(\.name), ["Budget", "Summary"])
        let budget = wb.sheets[0]
        let calc = Calculator(sheet: budget)
        XCTAssertEqual(budget.input(ref("A2")), "Oak shelf")
        XCTAssertEqual(budget.style(ref("A1")).bold, true)
        XCTAssertEqual(budget.input(ref("D2")), "=B2*C2")
        XCTAssertEqual(calc.value(at: ref("D2")), .number(25))
        XCTAssertEqual(budget.input(ref("D12")), "=SUM(D2:D11)")
        XCTAssertEqual(calc.value(at: ref("D12")), .number(1937.5))
        XCTAssertEqual(calc.value(at: ref("C13")), .number(26))
        XCTAssertEqual(budget.style(ref("D12")).format, .currency)
        XCTAssertEqual(wb.sheets[1].input(ref("B2")), "=Budget!D12")
        XCTAssertEqual(wb.sheets[1].style(ref("B5")).format, .percent)

        // Through the editor: the other sheet's formulas follow, an edit recalculates, undo restores.
        let model = EditorModel(workbook: wb) { _ in }
        XCTAssertEqual(model.display(at: ref("D12")), "$1,937.50")
        model.commit("10", at: ref("B2"), isPro: true)
        XCTAssertEqual(model.value(at: ref("D12")), .number(2037.5))
        model.undo()
        XCTAssertEqual(model.value(at: ref("D12")), .number(1937.5))

        // Saved as Excel and opened again: nothing moved.
        let back = try XLSXReader.read(XLSXWriter.write(wb), name: "Back")
        XCTAssertEqual(back.sheets.map(\.name), ["Budget", "Summary"])
        for (i, sheet) in wb.sheets.enumerated() {
            XCTAssertEqual(Set(back.sheets[i].cells.keys), Set(sheet.cells.keys), sheet.name)
            for (cell, value) in sheet.cells {
                XCTAssertEqual(back.sheets[i].input(cell), value.input, "\(sheet.name) \(cell.name)")
                XCTAssertEqual(back.sheets[i].style(cell).format, value.style.format, "\(sheet.name) \(cell.name) format")
            }
        }
        XCTAssertEqual(Calculator(sheet: back.sheets[0]).value(at: ref("D12")), .number(1937.5))

        // Saved as CSV: what is shown, row by row.
        let csv = CSV.export(budget, calc: calc)
        XCTAssertTrue(csv.hasPrefix("Item,Quantity,Unit price,Total\r\nOak shelf,2,$12.50,$25.00\r\n"), String(csv.prefix(120)))
        XCTAssertTrue(csv.contains("Grand total,,,\"$1,937.50\""), csv)
    }

    func testImportingEachKindOfFile() throws {
        let store = store()
        guard case .workbook(let xlsx) = try store.importFile(at: try sample("Workshop budget.xlsx"), isPro: true) else { return XCTFail("xlsx") }
        XCTAssertEqual(store.load(xlsx)?.sheets.count, 2)
        XCTAssertEqual(store.load(xlsx)?.name, "Workshop budget")

        guard case .workbook(let comma) = try store.importFile(at: try sample("Price list.csv"), isPro: true) else { return XCTFail("csv") }
        let prices = try XCTUnwrap(store.load(comma)?.sheets.first)
        XCTAssertEqual(prices.input(ref("A2")), "Oak shelf")
        XCTAssertEqual(Calculator(sheet: prices).value(at: ref("D2")), .number(25))
        XCTAssertEqual(prices.input(ref("A12")), "Delivery, local", "a comma inside quotes stays in one cell")

        guard case .workbook(let semi) = try store.importFile(at: try sample("Semicolon list.csv"), isPro: true) else { return XCTFail("semicolon csv") }
        let list = try XCTUnwrap(store.load(semi)?.sheets.first)
        XCTAssertEqual(list.input(ref("B2")), "Town 1", "semicolons separate the columns")
        XCTAssertEqual(list.input(ref("C1")), "Joined")

        // The old .xls format is kept as it is and shown, not converted.
        guard case .legacy = try store.importFile(at: try sample("Old budget.xls"), isPro: true) else { return XCTFail("xls") }
        XCTAssertEqual(store.legacyFiles.count, 1)

        // The same files are there after the app starts again.
        XCTAssertEqual(store.workbooks.count, 3)
    }
}
