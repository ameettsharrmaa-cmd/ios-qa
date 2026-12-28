import PDFKit
import UIKit

/// Demo PDFs drawn in code for `-sampleData` (first-run QA and screenshots).
/// The text is real PDF text, so it can be selected and highlighted.
enum SampleDocuments {
    struct Sample {
        let name: String
        let data: Data
    }

    static func all() -> [Sample] { [contract(), invoice(), notes()] }

    private static let ink = UIColor(white: 0.15, alpha: 1)
    private static let muted = UIColor(white: 0.42, alpha: 1)
    private static let brand = UIColor(red: 0.863, green: 0.149, blue: 0.149, alpha: 1)

    private static func draw(_ text: String, at point: CGPoint, size: CGFloat, bold: Bool = false, color: UIColor = ink) {
        let font = bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
        (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
    }

    private static func line(from a: CGPoint, to b: CGPoint, color: UIColor = muted, width: CGFloat = 0.8) {
        let path = UIBezierPath()
        path.move(to: a)
        path.addLine(to: b)
        path.lineWidth = width
        color.setStroke()
        path.stroke()
    }

    private static func header(_ title: String, subtitle: String, in ctx: UIGraphicsPDFRendererContext) {
        brand.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: PDFOps.letter.width, height: 8))
        draw(title, at: CGPoint(x: 56, y: 48), size: 24, bold: true)
        draw(subtitle, at: CGPoint(x: 56, y: 82), size: 11, color: muted)
        line(from: CGPoint(x: 56, y: 108), to: CGPoint(x: 556, y: 108), color: UIColor(white: 0.85, alpha: 1))
    }

    /// Converts a UIKit (top-left) rect on a Letter page to PDF page coordinates (bottom-left).
    private static func pageRect(x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: x, y: PDFOps.letter.height - top - height, width: width, height: height)
    }

    /// A printed form without fillable fields, for `-formSample` (QA of filling printed blanks).
    static func printedForm() -> Sample {
        let rows = ["Full name: ______________________________", "Email: ______________________________",
                    "Phone: ____________________   Date of birth: ______________",
                    "Street address: ______________________________",
                    "City: ________________   State: ________   ZIP: __________",
                    "Emergency contact: ______________________________", "Membership type: Standard",
                    "Date: ______________"]
        let data = UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
            ctx.beginPage()
            header("Membership Form", subtitle: "Please fill in every line", in: ctx)
            for (i, text) in rows.enumerated() { draw(text, at: CGPoint(x: 56, y: 140 + CGFloat(i) * 38), size: 13) }
        }
        return Sample(name: "Membership Form", data: data)
    }

    static func contract() -> Sample {
        let paragraphs = [
            "This Service Agreement is made between Northwind Studio (\"Provider\")",
            "and the client named below (\"Client\").",
            "",
            "1. Services. Provider will design and build a five-page marketing website,",
            "   including two rounds of revisions on the approved design.",
            "2. Timeline. Work starts on signing and is delivered within six weeks.",
            "3. Fees. The total fee is $4,800, paid 50% on signing and 50% on delivery.",
            "4. Ownership. Client owns the final website files once paid in full.",
            "5. Termination. Either party may end this agreement with 14 days' notice.",
        ]
        let base = UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
            ctx.beginPage()
            header("SERVICE AGREEMENT", subtitle: "Agreement No. SA-2026-118", in: ctx)
            for (i, text) in paragraphs.enumerated() {
                draw(text, at: CGPoint(x: 56, y: 132 + CGFloat(i) * 22), size: 12)
            }
            draw("Client details", at: CGPoint(x: 56, y: 360), size: 14, bold: true)
            draw("Client name", at: CGPoint(x: 56, y: 396), size: 11, color: muted)
            line(from: CGPoint(x: 160, y: 412), to: CGPoint(x: 480, y: 412))
            draw("Start date", at: CGPoint(x: 56, y: 436), size: 11, color: muted)
            line(from: CGPoint(x: 160, y: 452), to: CGPoint(x: 330, y: 452))
            draw("I have read and agree to these terms", at: CGPoint(x: 82, y: 478), size: 11)

            ctx.beginPage()
            header("SIGNATURES", subtitle: "Service Agreement SA-2026-118", in: ctx)
            draw("Signed by the Client", at: CGPoint(x: 56, y: 150), size: 12, bold: true)
            line(from: CGPoint(x: 56, y: 240), to: CGPoint(x: 300, y: 240))
            draw("Client signature", at: CGPoint(x: 56, y: 246), size: 10, color: muted)
            draw("Signed by the Provider", at: CGPoint(x: 56, y: 300), size: 12, bold: true)
            line(from: CGPoint(x: 56, y: 390), to: CGPoint(x: 300, y: 390))
            draw("Northwind Studio", at: CGPoint(x: 56, y: 396), size: 10, color: muted)
        }
        guard let doc = PDFDocument(data: base), let page = doc.page(at: 0) else {
            return Sample(name: "Service Agreement", data: base)
        }
        FormFields.addTextField(named: "client_name", to: page, in: pageRect(x: 162, top: 392, width: 316, height: 20))
        FormFields.addTextField(named: "start_date", to: page, in: pageRect(x: 162, top: 432, width: 166, height: 20))
        FormFields.addCheckbox(named: "agree_terms", to: page, in: pageRect(x: 58, top: 477, width: 15, height: 15))
        return Sample(name: "Service Agreement", data: doc.dataRepresentation() ?? base)
    }

    static func invoice() -> Sample {
        let rows: [(String, String, String)] = [
            ("Brand identity workshop", "1", "$900.00"),
            ("Logo design and files", "1", "$1,250.00"),
            ("Business card layout", "2", "$240.00"),
            ("Stationery templates", "1", "$310.00"),
        ]
        let data = UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
            ctx.beginPage()
            header("INVOICE INV-2207", subtitle: "Issued Dec 1, 2026 · Due Dec 31, 2026", in: ctx)
            draw("Bill to", at: CGPoint(x: 56, y: 130), size: 11, color: muted)
            draw("Harbor & Pine Bakery", at: CGPoint(x: 56, y: 146), size: 13, bold: true)
            draw("88 Market Street, Portland, OR", at: CGPoint(x: 56, y: 166), size: 11)
            draw("From", at: CGPoint(x: 340, y: 130), size: 11, color: muted)
            draw("Northwind Studio", at: CGPoint(x: 340, y: 146), size: 13, bold: true)

            UIColor(white: 0.95, alpha: 1).setFill()
            ctx.fill(CGRect(x: 56, y: 210, width: 500, height: 26))
            draw("Description", at: CGPoint(x: 66, y: 216), size: 11, bold: true)
            draw("Qty", at: CGPoint(x: 380, y: 216), size: 11, bold: true)
            draw("Amount", at: CGPoint(x: 470, y: 216), size: 11, bold: true)
            for (i, row) in rows.enumerated() {
                let y = 248 + CGFloat(i) * 28
                draw(row.0, at: CGPoint(x: 66, y: y), size: 12)
                draw(row.1, at: CGPoint(x: 384, y: y), size: 12)
                draw(row.2, at: CGPoint(x: 470, y: y), size: 12)
                line(from: CGPoint(x: 56, y: y + 22), to: CGPoint(x: 556, y: y + 22), color: UIColor(white: 0.9, alpha: 1))
            }
            draw("Subtotal", at: CGPoint(x: 380, y: 374), size: 12, color: muted)
            draw("$2,700.00", at: CGPoint(x: 470, y: 374), size: 12)
            draw("Tax (8%)", at: CGPoint(x: 380, y: 396), size: 12, color: muted)
            draw("$216.00", at: CGPoint(x: 470, y: 396), size: 12)
            draw("Total due", at: CGPoint(x: 380, y: 426), size: 14, bold: true)
            draw("$2,916.00", at: CGPoint(x: 470, y: 426), size: 14, bold: true, color: brand)
            draw("Payment by bank transfer within 30 days. Thank you for your business.",
                 at: CGPoint(x: 56, y: 500), size: 11, color: muted)
        }
        return Sample(name: "Invoice INV-2207", data: data)
    }

    static func notes() -> Sample {
        let lines = [
            "Attendees: Maya, Theo, Priya, Sam",
            "",
            "Decisions",
            "• Launch the spring menu on March 3 in all three stores.",
            "• Keep the loyalty card at ten stamps for a free drink.",
            "• Move the weekly stock order from Monday to Thursday.",
            "",
            "Action items",
            "• Priya: confirm the new supplier prices by Friday.",
            "• Theo: update the menu boards and the website.",
            "• Sam: schedule staff training for the new recipes.",
            "",
            "Next meeting: Tuesday at 9:30 in the back office.",
        ]
        let data = UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
            ctx.beginPage()
            header("Team Meeting Notes", subtitle: "Weekly planning · Monday", in: ctx)
            for (i, text) in lines.enumerated() {
                let isHeading = text == "Decisions" || text == "Action items"
                draw(text, at: CGPoint(x: 56, y: 134 + CGFloat(i) * 24), size: isHeading ? 14 : 12, bold: isHeading)
            }
        }
        return Sample(name: "Meeting Notes", data: data)
    }
}
