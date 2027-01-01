import PDFKit
import UIKit

/// A fillable field (PDFKit widget annotation) found in a document.
struct FormField: Identifiable {
    let id: Int
    let annotation: PDFAnnotation
    let pageIndex: Int
    let name: String
    let isCheckbox: Bool

    /// "client_name" → "Client name".
    var displayName: String {
        let spaced = name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: " ")
            .trimmingCharacters(in: .whitespaces)
        guard let first = spaced.first else { return "Field \(id + 1)" }
        return first.uppercased() + String(spaced.dropFirst())
    }
}

enum FormFields {
    /// Text fields and checkboxes, in page order.
    static func all(in doc: PDFDocument) -> [FormField] {
        var out: [FormField] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            for a in page.annotations where a.type == "Widget" {
                let checkbox = a.widgetFieldType == .button && a.widgetControlType == .checkBoxControl
                guard a.widgetFieldType == .text || checkbox else { continue }
                out.append(FormField(id: out.count, annotation: a, pageIndex: i,
                                     name: a.fieldName ?? "", isCheckbox: checkbox))
            }
        }
        return out
    }

    /// What is filled in, to tell whether anything changed. Every kind of field counts: radio buttons and
    /// lists aren't in the Fill Form sheet, but they can be changed on the page.
    static func values(in doc: PDFDocument) -> [String] {
        (0..<doc.pageCount).flatMap { i -> [String] in
            (doc.page(at: i)?.annotations ?? []).filter { $0.type == "Widget" }.map { a in
                "\(a.buttonWidgetState.rawValue) \(a.widgetStringValue ?? "")"
            }
        }
    }

    static func addTextField(named name: String, to page: PDFPage, in rect: CGRect) {
        let field = PDFAnnotation(bounds: rect, forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = name
        field.font = UIFont(name: "Helvetica", size: 12) // a font every PDF reader has; the iPhone's own becomes Times
        field.fontColor = .black
        field.backgroundColor = UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 0.08)
        field.widgetStringValue = ""
        page.addAnnotation(field)
    }

    static func addCheckbox(named name: String, to page: PDFPage, in rect: CGRect) {
        let box = PDFAnnotation(bounds: rect, forType: .widget, withProperties: nil)
        box.widgetFieldType = .button
        box.widgetControlType = .checkBoxControl
        box.fieldName = name
        box.backgroundColor = UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 0.08)
        box.buttonWidgetState = .offState
        page.addAnnotation(box)
    }
}
