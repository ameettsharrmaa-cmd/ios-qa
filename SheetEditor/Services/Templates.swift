import Foundation

struct SheetTemplate: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let make: () -> Workbook
}

extension SheetTemplate {
    /// Thumbnails of the templates' real contents, made once.
    private static let previews: [String: GridPreview] = {
        var out: [String: GridPreview] = [:]
        for template in Templates.all {
            if let sheet = template.make().sheets.first { out[template.id] = GridPreview.make(sheet: sheet) }
        }
        return out
    }()

    var preview: GridPreview { SheetTemplate.previews[id] ?? GridPreview.blank }
}

/// Ready-made workbooks with working formulas (Pro).
enum Templates {
    static let all: [SheetTemplate] = [
        SheetTemplate(id: "budget", title: "Monthly Budget", subtitle: "Plan vs. actual by category, with totals",
                      icon: "chart.pie", make: Templates.budget),
        SheetTemplate(id: "expenses", title: "Expense Tracker", subtitle: "Dated expenses with total, average and largest",
                      icon: "creditcard", make: Templates.expenses),
        SheetTemplate(id: "invoice", title: "Invoice", subtitle: "Line items, tax and amount due",
                      icon: "doc.text", make: Templates.invoice),
        SheetTemplate(id: "todo", title: "To-Do List", subtitle: "Tasks, due dates and progress",
                      icon: "checklist", make: Templates.todo),
        SheetTemplate(id: "loan", title: "Loan Calculator", subtitle: "Monthly payment and a 12-month schedule",
                      icon: "building.columns", make: Templates.loan),
    ]

    // MARK: Builders

    static func fill(_ sheet: inout Sheet, _ rows: [[String]], at origin: CellRef = CellRef(row: 0, col: 0)) {
        for (r, row) in rows.enumerated() {
            for (c, value) in row.enumerated() where !value.isEmpty {
                sheet.setInput(value, at: CellRef(row: origin.row + r, col: origin.col + c))
            }
        }
    }

    static func style(_ sheet: inout Sheet, _ range: String, _ change: (inout CellStyle) -> Void) {
        guard let r = CellRange(range) else { return }
        for ref in r.cells {
            var s = sheet.style(ref)
            change(&s)
            sheet.setStyle(s, at: ref)
        }
    }

    /// The dates below are written month first, whatever the region of the iPhone.
    private static func serial(_ date: String) -> String { CellFormatter.interpret(date, formats: .us).input }

    private static func header(_ sheet: inout Sheet, _ range: String) {
        style(&sheet, range) { $0.bold = true; $0.fillColor = "DBEAFE"; $0.textColor = "1E3A8A" }
    }

    private static func title(_ sheet: inout Sheet, _ cell: String) {
        style(&sheet, cell) { $0.bold = true; $0.textColor = "2563EB" }
    }

    // MARK: Templates

    static func budget() -> Workbook {
        var s = Sheet(name: "Budget")
        fill(&s, [
            ["Monthly Budget"],
            [],
            ["Category", "Budget", "Actual", "Difference"],
            ["Rent", "1500", "1500", "=B4-C4"],
            ["Groceries", "500", "462.35", "=B5-C5"],
            ["Utilities", "220", "198.40", "=B6-C6"],
            ["Transport", "180", "205", "=B7-C7"],
            ["Dining out", "150", "172.50", "=B8-C8"],
            ["Savings", "600", "600", "=B9-C9"],
            ["Other", "150", "96.20", "=B10-C10"],
            ["Total", "=SUM(B4:B10)", "=SUM(C4:C10)", "=B11-C11"],
            [],
            ["Income", "4200"],
            ["Left after spending", "=B13-C11"],
        ])
        title(&s, "A1")
        header(&s, "A3:D3")
        style(&s, "A11:D11") { $0.bold = true }
        style(&s, "A14:B14") { $0.bold = true }
        style(&s, "B4:D14") { $0.format = .currency }
        s.colWidths[0] = 150
        return Workbook(name: "Monthly Budget", sheets: [s])
    }

    static func expenses() -> Workbook {
        var s = Sheet(name: "Expenses")
        let dates = ["12/1/2026", "12/3/2026", "12/4/2026", "12/8/2026", "12/12/2026", "12/15/2026"]
        let serials = dates.map { serial($0) }
        fill(&s, [
            ["Date", "Description", "Category", "Amount"],
            [serials[0], "Coffee beans", "Groceries", "18.50"],
            [serials[1], "Train pass", "Transport", "96"],
            [serials[2], "Electric bill", "Utilities", "74.20"],
            [serials[3], "Dinner with friends", "Dining", "58.75"],
            [serials[4], "Phone plan", "Utilities", "45"],
            [serials[5], "Farmers market", "Groceries", "32.40"],
            [],
            ["", "", "Total", "=SUM(D2:D7)"],
            ["", "", "Average", "=AVERAGE(D2:D7)"],
            ["", "", "Largest", "=MAX(D2:D7)"],
            ["", "", "Entries", "=COUNT(D2:D7)"],
        ])
        header(&s, "A1:D1")
        style(&s, "A2:A7") { $0.format = .date }
        style(&s, "D2:D11") { $0.format = .currency }
        style(&s, "C9:D12") { $0.bold = true }
        s.colWidths[1] = 160
        return Workbook(name: "Expense Tracker", sheets: [s])
    }

    static func invoice() -> Workbook {
        var s = Sheet(name: "Invoice")
        fill(&s, [
            ["INVOICE"],
            ["Invoice #", "1001"],
            ["Date", serial("12/17/2026")],
            ["Bill to", "Harbor Coffee Co."],
            [],
            ["Description", "Qty", "Unit price", "Amount"],
            ["Logo design", "1", "450", "=B7*C7"],
            ["Website pages", "5", "120", "=B8*C8"],
            ["Product photos", "12", "15", "=B9*C9"],
            [],
            ["", "", "Subtotal", "=SUM(D7:D9)"],
            ["", "", "Tax rate", "0.08"],
            ["", "", "Tax", "=ROUND(D11*D12,2)"],
            ["", "", "Amount due", "=D11+D13"],
        ])
        style(&s, "A1") { $0.bold = true; $0.textColor = "2563EB" }
        style(&s, "B3") { $0.format = .date; $0.alignment = .left }
        style(&s, "B2") { $0.alignment = .left }
        header(&s, "A6:D6")
        style(&s, "C7:D11") { $0.format = .currency }
        style(&s, "D12") { $0.format = .percent }
        style(&s, "D13:D14") { $0.format = .currency }
        style(&s, "C14:D14") { $0.bold = true; $0.fillColor = "DBEAFE" }
        s.colWidths[0] = 140
        return Workbook(name: "Invoice", sheets: [s])
    }

    static func todo() -> Workbook {
        var s = Sheet(name: "Tasks")
        let tasks: [(String, String, String)] = [
            ("Book flights", "12/20/2026", "1"),
            ("Renew passport", "12/22/2026", "0"),
            ("Pay rent", "1/1/2027", "0"),
            ("Call the dentist", "12/18/2026", "1"),
            ("Back up phone", "12/28/2026", "0"),
        ]
        var rows: [[String]] = [["Task", "Due", "Done (1 = yes)", "Status"]]
        for (i, t) in tasks.enumerated() {
            rows.append([t.0, serial(t.1), t.2, "=IF(C\(i + 2)=1,\"Done\",\"Open\")"])
        }
        rows.append([])
        rows.append(["Completed", "", "=SUM(C2:C6)"])
        rows.append(["Progress", "", "=SUM(C2:C6)/COUNT(C2:C6)"])
        fill(&s, rows)
        header(&s, "A1:D1")
        style(&s, "B2:B6") { $0.format = .date }
        style(&s, "C2:C6") { $0.alignment = .center }
        style(&s, "A8:C9") { $0.bold = true }
        style(&s, "C9") { $0.format = .percent }
        s.colWidths[0] = 150
        s.colWidths[2] = 110
        return Workbook(name: "To-Do List", sheets: [s])
    }

    static func loan() -> Workbook {
        var s = Sheet(name: "Loan")
        var rows: [[String]] = [
            ["Loan amount", "25000"],
            ["Annual rate", "0.065"],
            ["Years", "5"],
            ["Monthly payment", "=ROUND(B1*(B2/12)/(1-(1+B2/12)^(-B3*12)),2)"],
            ["Total paid", "=B4*B3*12"],
            ["Total interest", "=B5-B1"],
            [],
            ["Month", "Payment", "Interest", "Principal", "Balance"],
            ["0", "", "", "", "=B1"],
        ]
        for m in 1...12 {
            let r = 9 + m      // 1-based row number of this month
            rows.append(["=A\(r - 1)+1", "=$B$4", "=ROUND(E\(r - 1)*$B$2/12,2)", "=B\(r)-C\(r)", "=E\(r - 1)-D\(r)"])
        }
        fill(&s, rows)
        style(&s, "A1:A6") { $0.bold = true }
        style(&s, "B1") { $0.format = .currency }
        style(&s, "B2") { $0.format = .percent }
        style(&s, "B4:B6") { $0.format = .currency; $0.bold = true }
        header(&s, "A8:E8")
        style(&s, "B9:E21") { $0.format = .currency }
        style(&s, "A9:A21") { $0.alignment = .center }
        s.colWidths[0] = 130
        return Workbook(name: "Loan Calculator", sheets: [s])
    }
}
