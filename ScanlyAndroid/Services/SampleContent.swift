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
        page(title: "INVOICE #1042", lines: ["Sample Demo Corp", "123 Sample Street", "Total Due: $249.00", "Due Date: 2026-08-01"])
    }

    static func notesPage() -> Data {
        page(title: "MEETING NOTES", lines: ["Project kickoff", "- Scanner integration", "- QA with sample content"])
    }

    static func receiptPage() -> Data {
        page(title: "RECEIPT", lines: ["Coffee House", "2x Latte ......... 9.00", "1x Croissant ..... 4.50", "TOTAL ........... 13.50"])
    }

    /// What the document camera "scans" with `-sampleScan`.
    static func scanPages() -> [Data] { [invoicePage(), notesPage(), receiptPage()] }

    /// What the photo picker "returns" with `-sampleScan`.
    static func importPages() -> [Data] { [notesPage(), receiptPage()] }

    /// An invented two-page contract that looks like a scanned letter page.
    static func contractPages() -> [Data] {
        let first: [String] = [
            "This Agreement is made on 12 January 2027 between Maple Street Studio (the \"Client\") and Harbor Print Works (the \"Provider\").",
            "1.  Services. The Provider will design and print 500 brochures and 40 posters for the spring open house.",
            "2.  Schedule. A first proof is due on 26 January 2027. All printed items are delivered by 15 February 2027.",
            "3.  Price. The Client pays a fixed price of $1,850.00. Half is paid on signing and half on delivery.",
            "4.  Changes. Each design includes two rounds of changes. Further changes are agreed in writing before work starts.",
            "5.  Materials. The Client provides its logo and pictures and confirms that it may use them.",
        ]
        let second: [String] = [
            "6.  Delivery. The Provider delivers to the Client's studio during working hours and tells the Client one day ahead.",
            "7.  Defects. Items with printing faults are replaced free of charge within ten working days.",
            "8.  Privacy. Both sides keep each other's business information confidential.",
            "9.  Ending. Either side may end this Agreement with 14 days' written notice. Finished work is paid for.",
        ]
        return [letterPage(title: "SERVICE AGREEMENT", paragraphs: first, number: 1, signed: false),
                letterPage(title: "", paragraphs: second, number: 2, signed: true)]
    }

    private static func letterPage(title: String, paragraphs: [String], number: Int, signed: Bool) -> Data {
        let size = CGSize(width: 1240, height: 1705)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let body = UIFont(name: "TimesNewRomanPSMT", size: 34) ?? UIFont.systemFont(ofSize: 34)
        let bold = UIFont(name: "TimesNewRomanPS-BoldMT", size: 50) ?? UIFont.boldSystemFont(ofSize: 50)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 10
        let look: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: UIColor.black, .paragraphStyle: style]
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            var y: CGFloat = 130
            if !title.isEmpty {
                let heading = NSAttributedString(string: title, attributes: [.font: bold, .foregroundColor: UIColor.black])
                heading.draw(at: CGPoint(x: (size.width - heading.size().width) / 2, y: y))
                y += 130
            }
            for paragraph in paragraphs {
                let text = NSAttributedString(string: paragraph, attributes: look)
                let box = text.boundingRect(with: CGSize(width: 1000, height: 1000), options: [.usesLineFragmentOrigin], context: nil)
                text.draw(with: CGRect(x: 120, y: y, width: 1000, height: ceil(box.height)), options: [.usesLineFragmentOrigin], context: nil)
                y += ceil(box.height) + 40
            }
            if signed {
                UIColor.black.setFill()
                for (index, name) in ["Maple Street Studio", "Harbor Print Works"].enumerated() {
                    let x: CGFloat = 120 + CGFloat(index) * 540
                    ctx.fill(CGRect(x: x, y: 1270, width: 460, height: 2))
                    (name as NSString).draw(at: CGPoint(x: x, y: 1290), withAttributes: look)
                }
            }
            ("Page \(number) of 2" as NSString).draw(at: CGPoint(x: 545, y: 1590), withAttributes: look)
        }
        return ImageFilters.jpegData(image) ?? Data()
    }

    /// What the Files picker "returns" with `-sampleScan`: an invented PDF of two pages.
    static func pdfFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Sample contract.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 825)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for page in contractPages() {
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
