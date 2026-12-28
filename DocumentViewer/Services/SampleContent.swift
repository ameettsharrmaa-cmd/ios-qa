import Foundation
import UIKit

/// Port of `core/util/SampleDocumentGenerator.kt`: four small files with the same names and text.
/// The Android app has this class but never calls it; here it runs with the launch argument `-sampleData`.
enum SampleDocumentGenerator {
    static let textFile = "Welcome to DocumentViewer!\n\n"
        + "This is a sample text document.\n"
        + "You can edit this content using the editor.\n"
        + "Format text with bold, italic, and underline.\n"
        + "Use undo/redo to manage your changes.\n"

    static let csvFile = "Name,Age,City,Department\n"
        + "John Doe,30,New York,Engineering\n"
        + "Jane Smith,25,San Francisco,Design\n"
        + "Bob Johnson,35,Chicago,Marketing\n"
        + "Alice Brown,28,Boston,Sales\n"

    static let htmlFile = "<!DOCTYPE html>\n"
        + "<html>\n"
        + "<head><title>Quarterly Report</title></head>\n"
        + "<body>\n"
        + "    <h1>Q4 2024 Financial Report</h1>\n"
        + "    <p>This is a sample HTML document.</p>\n"
        + "    <table border=\"1\">\n"
        + "        <tr><th>Quarter</th><th>Revenue</th><th>Growth</th></tr>\n"
        + "        <tr><td>Q1</td><td>$10,000</td><td>5%</td></tr>\n"
        + "        <tr><td>Q2</td><td>$15,000</td><td>50%</td></tr>\n"
        + "        <tr><td>Q3</td><td>$20,000</td><td>33%</td></tr>\n"
        + "        <tr><td>Q4</td><td>$25,000</td><td>25%</td></tr>\n"
        + "    </table>\n"
        + "</body>\n"
        + "</html>"

    static let readmeFile = "# DocumentViewer Sample\n\n"
        + "## Features\n"
        + "- View multiple document formats\n"
        + "- Edit documents\n"
        + "- Cloud sync\n"
        + "- Document conversion\n"

    /// Name, kind and text of the four files, in the order of the Android generator.
    static let files: [(name: String, type: DocFileType, text: String)] = [
        ("sample_text.txt", .txt, textFile),
        ("sample_data.csv", .unknown, csvFile),
        ("sample_report.html", .unknown, htmlFile),
        ("README.md", .txt, readmeFile),
    ]

    /// Writes the files that are not there yet and returns their rows (they are not added to the list).
    @MainActor
    static func generateSampleDocuments(in store: DocumentStore) -> [DocItem] {
        var samples: [DocItem] = []
        for file in files {
            let url = store.documentsDir.appendingPathComponent(file.name)
            if !FileManager.default.fileExists(atPath: url.path) {
                try? Data(file.text.utf8).write(to: url, options: .atomic)
            }
            samples.append(store.makeItem(fileName: file.name, type: file.type))
        }
        return samples
    }
}

/// Small Excel and PowerPoint files built in code, for the sample documents and the tests.
/// They hold only the parts this app reads (the PowerPoint file has no slide master, so PowerPoint itself may
/// refuse it).
enum SampleOfficeFiles {
    private static let xmlHead = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
    private static let relsType = "application/vnd.openxmlformats-package.relationships+xml"
    private static let officeRelation = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    static func xlsx(sheets: [(name: String, rows: [[String]])]) -> Data {
        var types = xmlHead + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
            + "<Default Extension=\"rels\" ContentType=\"\(relsType)\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
            + "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
        var workbook = xmlHead + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\(officeRelation)\"><sheets>"
        var relations = xmlHead + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        var zip = ZipWriter()
        var parts: [(String, String)] = []
        for (index, sheet) in sheets.enumerated() {
            let number = index + 1
            types += "<Override PartName=\"/xl/worksheets/sheet\(number).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            workbook += "<sheet name=\"\(XMLTree.escape(sheet.name))\" sheetId=\"\(number)\" r:id=\"rId\(number)\"/>"
            relations += "<Relationship Id=\"rId\(number)\" Type=\"\(officeRelation)/worksheet\" Target=\"worksheets/sheet\(number).xml\"/>"
            parts.append(("xl/worksheets/sheet\(number).xml", sheetXML(sheet.rows)))
        }
        types += "</Types>"
        workbook += "</sheets></workbook>"
        relations += "</Relationships>"
        let rootRelations = xmlHead + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + "<Relationship Id=\"rId1\" Type=\"\(officeRelation)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
        zip.add("[Content_Types].xml", Data(types.utf8))
        zip.add("_rels/.rels", Data(rootRelations.utf8))
        zip.add("xl/workbook.xml", Data(workbook.utf8))
        zip.add("xl/_rels/workbook.xml.rels", Data(relations.utf8))
        for part in parts { zip.add(part.0, Data(part.1.utf8)) }
        return zip.finish()
    }

    private static func sheetXML(_ rows: [[String]]) -> String {
        var xml = xmlHead + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
        for (rowIndex, row) in rows.enumerated() {
            xml += "<row r=\"\(rowIndex + 1)\">"
            for (columnIndex, cell) in row.enumerated() {
                let reference = columnName(columnIndex) + String(rowIndex + 1)
                if Double(cell) != nil {
                    xml += "<c r=\"\(reference)\"><v>\(cell)</v></c>"
                } else {
                    xml += "<c r=\"\(reference)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(XMLTree.escape(cell))</t></is></c>"
                }
            }
            xml += "</row>"
        }
        return xml + "</sheetData></worksheet>"
    }

    private static func columnName(_ index: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        if index < 26 { return String(letters[index]) }
        return String(letters[index / 26 - 1]) + String(letters[index % 26])
    }

    static func pptx(slides: [(title: String, lines: [String])]) -> Data {
        var types = xmlHead + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
            + "<Default Extension=\"rels\" ContentType=\"\(relsType)\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
            + "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>"
        var presentation = xmlHead + "<p:presentation xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\" xmlns:r=\"\(officeRelation)\"><p:sldIdLst>"
        var relations = xmlHead + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        var parts: [(String, String)] = []
        for (index, slide) in slides.enumerated() {
            let number = index + 1
            types += "<Override PartName=\"/ppt/slides/slide\(number).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>"
            presentation += "<p:sldId id=\"\(255 + number)\" r:id=\"rId\(number)\"/>"
            relations += "<Relationship Id=\"rId\(number)\" Type=\"\(officeRelation)/slide\" Target=\"slides/slide\(number).xml\"/>"
            parts.append(("ppt/slides/slide\(number).xml", slideXML(title: slide.title, lines: slide.lines)))
        }
        types += "</Types>"
        presentation += "</p:sldIdLst></p:presentation>"
        relations += "</Relationships>"
        let rootRelations = xmlHead + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + "<Relationship Id=\"rId1\" Type=\"\(officeRelation)/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>"
        var zip = ZipWriter()
        zip.add("[Content_Types].xml", Data(types.utf8))
        zip.add("_rels/.rels", Data(rootRelations.utf8))
        zip.add("ppt/presentation.xml", Data(presentation.utf8))
        zip.add("ppt/_rels/presentation.xml.rels", Data(relations.utf8))
        for part in parts { zip.add(part.0, Data(part.1.utf8)) }
        return zip.finish()
    }

    private static func slideXML(title: String, lines: [String]) -> String {
        var body = ""
        for line in lines {
            body += "<a:p><a:r><a:t>\(XMLTree.escape(line))</a:t></a:r></a:p>"
        }
        return xmlHead
            + "<p:sld xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\">"
            + "<p:cSld><p:spTree>"
            + "<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Title 1\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr/>"
            + "<p:txBody><a:bodyPr/><a:p><a:r><a:t>\(XMLTree.escape(title))</a:t></a:r></a:p></p:txBody></p:sp>"
            + "<p:sp><p:nvSpPr><p:cNvPr id=\"3\" name=\"Content Placeholder 2\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr/>"
            + "<p:txBody><a:bodyPr/>" + body + "</p:txBody></p:sp>"
            + "</p:spTree></p:cSld></p:sld>"
    }

    /// A PDF with one short text per page.
    static func pdf(pages: [String]) -> Data {
        let paperRect = CGRect(origin: .zero, size: ConversionEngine.paper)
        let box = paperRect.insetBy(dx: 54, dy: 54)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 14),
            .foregroundColor: UIColor.black,
        ]
        return UIGraphicsPDFRenderer(bounds: paperRect).pdfData { ctx in
            for page in pages {
                ctx.beginPage()
                (page as NSString).draw(in: box, withAttributes: attributes)
            }
        }
    }

    /// The drawn page that takes the place of a camera photo with `-sampleScan`.
    static func scanImage() -> UIImage {
        let size = CGSize(width: 600, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 34), .foregroundColor: UIColor.black]
            ("Workshop notice" as NSString).draw(at: CGPoint(x: 48, y: 60), withAttributes: title)
            UIColor(white: 0.25, alpha: 1).setFill()
            for line in 0..<12 {
                let width: CGFloat = line % 4 == 3 ? 320 : 500
                ctx.fill(CGRect(x: 48, y: 150 + CGFloat(line) * 44, width: width, height: 10))
            }
        }
    }
}

/// The invented documents loaded with `-sampleData`: the four generator files plus one Word, Excel,
/// PowerPoint and PDF file, so every viewer has something to show.
enum SampleContent {
    static let wordName = "Team notes.docx"
    static let sheetName = "Workshop budget.xlsx"
    static let slidesName = "Project plan.pptx"
    static let pdfName = "User guide.pdf"

    static let wordParagraphs: [DocxParagraph] = [
        DocxParagraph(text: "Team notes", isBold: true, fontSize: 20, alignment: "CENTER"),
        DocxParagraph(text: "The workshop opens at eight and closes at five."),
        DocxParagraph(text: "Bring the oak shelf drawings on Monday.", isItalic: true),
        DocxParagraph(text: "Deadline: the pine bench is due on Friday.", isUnderline: true),
        DocxParagraph(text: ""),
        DocxParagraph(text: "Thank you for keeping the benches clear.", alignment: "RIGHT"),
    ]

    static let sheets: [(name: String, rows: [[String]])] = [
        ("Budget", [
            ["Item", "Quantity", "Unit price", "Total"],
            ["Oak shelf", "2", "12.5", "25"],
            ["Pine bench", "3", "15.5", "46.5"],
            ["Maple tray", "4", "18.5", "74"],
        ]),
        ("Summary", [
            ["Label", "Value"],
            ["Items", "3"],
            ["Grand total", "145.5"],
        ]),
    ]

    static let slides: [(title: String, lines: [String])] = [
        ("Project plan", ["Finish the pine bench", "Check the timetable"]),
        ("Next steps", ["Order more oak", "Share notes with the market"]),
        ("Questions", ["Ask at the front desk"]),
    ]

    static let pdfPages = [
        "User guide, page one\n\nOpen a document from the list to read it.",
        "User guide, page two\n\nUse the pencil to edit a text or Word document.",
        "User guide, page three\n\nConvert a document to another format from the menu.",
    ]

    @MainActor
    static func fill(_ store: DocumentStore) {
        let folder = store.documentsDir
        let files = FileManager.default
        func write(_ name: String, _ data: Data) {
            let url = folder.appendingPathComponent(name)
            if !files.fileExists(atPath: url.path) { try? data.write(to: url, options: .atomic) }
        }
        write(wordName, DocxWriter.data(paragraphs: wordParagraphs))
        write(sheetName, SampleOfficeFiles.xlsx(sheets: sheets))
        write(slidesName, SampleOfficeFiles.pptx(slides: slides))
        write(pdfName, SampleOfficeFiles.pdf(pages: pdfPages))

        var items: [DocItem] = [
            store.makeItem(fileName: wordName),
            store.makeItem(fileName: sheetName),
            store.makeItem(fileName: slidesName),
            store.makeItem(fileName: pdfName),
        ]
        items.append(contentsOf: SampleDocumentGenerator.generateSampleDocuments(in: store))
        // One minute apart, so the RECENT order is always the same.
        let now = DocFormat.nowMillis()
        for (index, item) in items.enumerated() {
            var row = item
            row.lastModified = now - Int64(index) * 60_000
            store.insertDocument(row)
        }
    }
}
