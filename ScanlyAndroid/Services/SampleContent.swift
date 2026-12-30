import UIKit

/// Invented pages for the tests and for `-sampleScan` (the simulator has no camera).
enum SampleContent {
    static let qrPayload = "https://example.com/scanly-sample"

    /// A white sheet with a bold title, a rule and a few lines, as JPEG bytes.
    static func page(title: String, lines: [String]) -> Data {
        let size = CGSize(width: 800, height: 1100)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let titleFont = UIFont.boldSystemFont(ofSize: 54)
            (title as NSString).draw(at: CGPoint(x: 68, y: 78),
                                     withAttributes: [.font: titleFont, .foregroundColor: UIColor.black])
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 60, y: 168, width: 680, height: 3))
            let bodyFont = UIFont.monospacedSystemFont(ofSize: 30, weight: .regular)
            for (index, line) in lines.enumerated() {
                let y: CGFloat = 222 + CGFloat(index) * 70
                (line as NSString).draw(at: CGPoint(x: 66, y: y),
                                        withAttributes: [.font: bodyFont, .foregroundColor: UIColor.black])
            }
        }
        return ImageFilters.jpegData(image) ?? Data()
    }

    static func invoicePage() -> Data {
        page(title: "INVOICE #1042", lines: ["Scanly Demo Corp", "123 Sample Street", "Total Due: $249.00", "Due Date: 2026-08-01"])
    }

    static func notesPage() -> Data {
        page(title: "MEETING NOTES", lines: ["Project Scanly kickoff", "- Scanner integration", "- QA with sample content"])
    }

    static func receiptPage() -> Data {
        page(title: "RECEIPT", lines: ["Coffee House", "2x Latte ......... 9.00", "1x Croissant ..... 4.50", "TOTAL ........... 13.50"])
    }

    /// What the document camera "scans" with `-sampleScan`.
    static func scanPages() -> [Data] { [invoicePage(), notesPage(), receiptPage()] }

    /// What the photo picker "returns" with `-sampleScan`.
    static func importPages() -> [Data] { [notesPage(), receiptPage()] }

    /// What the Files picker "returns" with `-sampleScan`: an invented PDF of two pages.
    static func pdfFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Sample contract.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 825)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for page in importPages() {
                context.beginPage()
                UIImage(data: page)?.draw(in: bounds)
            }
        }
        return (try? data.write(to: url, options: [.atomic])) == nil ? nil : url
    }

    /// Three documents for `-sampleData`, newest first: Invoice 1042 (favourite), Meeting notes, Cafe receipt.
    @MainActor
    static func fill(_ repo: DocRepository) {
        let now = ScanFormat.nowMillis()
        let day: Int64 = 86_400_000
        repo.createDoc(name: "Cafe receipt", images: [receiptPage()], createdAt: now - 2 * day)
        repo.createDoc(name: "Meeting notes", images: [notesPage(), receiptPage()], createdAt: now - day)
        let invoice = repo.createDoc(name: "Invoice 1042", images: [invoicePage()], createdAt: now)
        repo.setFavorite(docId: invoice, favorite: true)
    }
}
