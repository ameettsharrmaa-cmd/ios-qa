import Foundation
import UIKit

/// Writes new Word files (scan to Word, PDF to Word, sample files) and adds pictures to existing ones.
enum DocxBuilder {
    enum Item {
        case paragraph(String, bold: Bool, italic: Bool, heading: Int)
        case image(Data, ext: String, widthPt: Double, heightPt: Double)
        case table([[String]])
        case pageBreak
    }

    static func text(_ text: String) -> Item {
        .paragraph(text, bold: false, italic: false, heading: 0)
    }

    static let contentTypes = [
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n",
        "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">",
        "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
        "<Default Extension=\"xml\" ContentType=\"application/xml\"/>",
        "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>",
        "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>",
        "</Types>",
    ].joined()

    static let rootRels = [
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n",
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
        "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>",
        "</Relationships>",
    ].joined()

    static let documentRels = [
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n",
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
        "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>",
        "</Relationships>",
    ].joined()

    static var stylesXML: String {
        func heading(_ level: Int, _ size: Int) -> String {
            let parts: [String] = [
                "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(level)\"><w:name w:val=\"heading \(level)\"/>",
                "<w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/>",
                "<w:pPr><w:keepNext/><w:spacing w:before=\"240\" w:after=\"120\"/><w:outlineLvl w:val=\"\(level - 1)\"/></w:pPr>",
                "<w:rPr><w:b/><w:sz w:val=\"\(size)\"/></w:rPr></w:style>",
            ]
            return parts.joined()
        }
        return [
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n",
            "<w:styles xmlns:w=\"\(Docx.wNS)\">",
            "<w:docDefaults><w:rPrDefault><w:rPr><w:sz w:val=\"24\"/></w:rPr></w:rPrDefault>",
            "<w:pPrDefault><w:pPr><w:spacing w:after=\"120\"/></w:pPr></w:pPrDefault></w:docDefaults>",
            "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>",
            heading(1, 48) + heading(2, 36) + heading(3, 32),
            "</w:styles>",
        ].joined()
    }

    /// A complete .docx with these items.
    static func build(_ items: [Item]) -> Data {
        var package = OfficePackage()
        package.set("[Content_Types].xml", Data(contentTypes.utf8))
        package.set("_rels/.rels", Data(rootRels.utf8))
        let section = XNode("w:sectPr", [:], [
            XNode("w:pgSz", ["w:w": "12240", "w:h": "15840"]),
            XNode("w:pgMar", ["w:top": "1440", "w:right": "1440", "w:bottom": "1440", "w:left": "1440",
                              "w:header": "720", "w:footer": "720", "w:gutter": "0"]),
        ])
        let body = XNode("w:body", [:], [section])
        let root = XNode("w:document", ["xmlns:w": Docx.wNS, "xmlns:r": Docx.rNS], [body])
        package.set("word/document.xml", tree: root)
        package.set("word/styles.xml", Data(stylesXML.utf8))
        package.set("word/_rels/document.xml.rels", Data(documentRels.utf8))

        for item in items {
            switch item {
            case .paragraph(let text, let bold, let italic, let heading):
                DocxEditor.appendToBody(paragraph(text, bold: bold, italic: italic, heading: heading), body: body)
            case .image(let data, let ext, let widthPt, let heightPt):
                let run = XNode("w:r", [:], [picture(data, ext: ext, widthPt: widthPt, heightPt: heightPt, package: &package,
                                                    main: "word/document.xml")])
                DocxEditor.appendToBody(XNode("w:p", [:], [run]), body: body)
            case .table(let rows):
                let cols: Int = rows.map { $0.count }.max() ?? 1
                DocxEditor.appendToBody(DocxEditor.tableNode(rows: rows.count, cols: cols, prefix: "w:", cells: rows), body: body)
            case .pageBreak:
                let run = XNode("w:r", [:], [XNode("w:br", ["w:type": "page"])])
                DocxEditor.appendToBody(XNode("w:p", [:], [run]), body: body)
            }
        }
        if body.children.count == 1 { body.children.insert(XNode("w:p"), at: 0) }
        package.set("word/document.xml", tree: root)
        return package.data()
    }

    static func paragraph(_ text: String, bold: Bool, italic: Bool, heading: Int, prefix: String = "w:") -> XNode {
        let p = XNode(prefix + "p")
        if heading >= 1 && heading <= 3 {
            p.children.append(XNode(prefix + "pPr", [:], [XNode(prefix + "pStyle", [prefix + "val": "Heading\(heading)"])]))
        }
        let run = XNode(prefix + "r")
        var props: [XNode] = []
        if bold { props.append(XNode(prefix + "b")) }
        if italic { props.append(XNode(prefix + "i")) }
        if !props.isEmpty { run.children.append(XNode(prefix + "rPr", [:], props)) }
        run.children.append(contentsOf: DocxEditor.textNodes(text, prefix: prefix))
        p.children.append(run)
        return p
    }

    /// Stores a picture in the package and returns the `w:drawing` that shows it inline.
    static func picture(_ data: Data, ext: String, widthPt: Double, heightPt: Double, package: inout OfficePackage,
                        main: String, prefix: String = "w:", name: String = "picture") -> XNode {
        let folder = (main as NSString).deletingLastPathComponent
        var number = 1
        while package.has("\(folder)/media/\(name)\(number).\(ext)") { number += 1 }
        let fileName = "\(name)\(number).\(ext)"
        package.set("\(folder)/media/\(fileName)", data)
        let type: String = ext.lowercased() == "png" ? "image/png" : "image/jpeg"
        package.addDefaultContentType(extension: ext, type: type)
        let relID = package.addRelationship(to: main, type: Docx.relBase + "image", target: "media/\(fileName)")

        let cx = String(Int(widthPt * 12700))
        let cy = String(Int(heightPt * 12700))
        let drawingID = String(1000 + number)
        let aNS = "http://schemas.openxmlformats.org/drawingml/2006/main"
        let picNS = "http://schemas.openxmlformats.org/drawingml/2006/picture"
        let wpNS = "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"

        let blip = XNode("a:blip", ["r:embed": relID, "xmlns:r": Docx.rNS])
        let blipFill = XNode("pic:blipFill", [:], [blip, XNode("a:stretch", [:], [XNode("a:fillRect")])])
        let nonVisual = XNode("pic:nvPicPr", [:], [XNode("pic:cNvPr", ["id": drawingID, "name": fileName]), XNode("pic:cNvPicPr")])
        let transform = XNode("a:xfrm", [:], [XNode("a:off", ["x": "0", "y": "0"]), XNode("a:ext", ["cx": cx, "cy": cy])])
        let shape = XNode("pic:spPr", [:], [transform, XNode("a:prstGeom", ["prst": "rect"], [XNode("a:avLst")])])
        let pic = XNode("pic:pic", ["xmlns:pic": picNS], [nonVisual, blipFill, shape])
        let graphic = XNode("a:graphic", ["xmlns:a": aNS], [XNode("a:graphicData", ["uri": picNS], [pic])])
        let inline = XNode("wp:inline", ["xmlns:wp": wpNS, "distT": "0", "distB": "0", "distL": "0", "distR": "0"], [
            XNode("wp:extent", ["cx": cx, "cy": cy]),
            XNode("wp:docPr", ["id": drawingID, "name": fileName]),
            graphic,
        ])
        return XNode(prefix + "drawing", [:], [inline])
    }

    /// Number of pictures stored in a Word file.
    static func pictureCount(_ data: Data) -> Int {
        guard let package = try? OfficePackage(data: data) else { return 0 }
        return package.order.filter { $0.contains("/media/") }.count
    }
}

/// Stamps a signature (a transparent PNG) into a DOCX as an inline picture. A Word file has no fixed page
/// positions, so the signature is appended as a new right-aligned paragraph at the end.
enum DocxSignatureStamper {
    static func stamp(docx: Data, png: Data, label: String = "Signed:", widthPoints: Double = 160) throws -> Data {
        var package = try OfficePackage(data: docx)
        let main = Docx.mainPart(package)
        guard let root = package.tree(main), let body = root.child("body") else { throw DocxReadError.noBody }
        let prefix = body.prefix

        // Aspect ratio from the picture so the signature is not distorted.
        var ratio = 0.4
        if let image = UIImage(data: png), image.size.width > 0 {
            ratio = Double(image.size.height / image.size.width)
        }
        let heightPoints: Double = min(max(widthPoints * ratio, 24), 280)

        let p = XNode(prefix + "p", [:], [
            XNode(prefix + "pPr", [:], [XNode(prefix + "jc", [prefix + "val": "right"])]),
        ])
        let run = XNode(prefix + "r")
        if !label.trimmingCharacters(in: .whitespaces).isEmpty {
            run.children.append(XNode(prefix + "t", ["xml:space": "preserve"], [], text: label))
            run.children.append(XNode(prefix + "br"))
        }
        run.children.append(DocxBuilder.picture(png, ext: "png", widthPt: widthPoints, heightPt: heightPoints,
                                                package: &package, main: main, prefix: prefix, name: "signature"))
        p.children.append(run)
        DocxEditor.appendToBody(p, body: body)
        package.set(main, tree: root)
        return package.data()
    }
}
