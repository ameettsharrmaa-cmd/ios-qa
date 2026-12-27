import Foundation

/// The parts of an opened .docx that the editor doesn't show but must not lose when it saves:
/// page size, margins, headers and footers, and the text of footnotes, endnotes and review comments.
struct DocxPageSetup: Equatable {
    struct File: Equatable {
        let path: String
        let data: Data
    }

    struct Relationship: Equatable {
        let id: String
        let type: String
        let target: String
    }

    /// The closing <w:sectPr> of the document, as XML.
    var section: String
    /// Header and footer parts, their relationship files and pictures.
    var files: [File] = []
    var relationships: [Relationship] = []
    /// "footnote/2", "endnote/2", "comment/0": the notes and comments these files contain.
    var noteKeys: Set<String> = []
    /// Extra entries for [Content_Types].xml.
    var contentTypes = ""

    /// US Letter with one-inch margins: what new documents use.
    static let letterSection = "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/>"
        + "<w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/>"
        + "</w:sectPr>"

    /// A picture name the carried-over files don't use, so body pictures can't overwrite a header logo.
    var freeMediaName: String {
        for name in ["image", "picture", "bodypicture"] where !files.contains(where: { $0.path.hasPrefix("word/media/" + name) }) {
            return name
        }
        return "docxeditorpicture"
    }

    static func read(entries: [String: Data]) -> DocxPageSetup? {
        guard let data = entries["word/document.xml"], var xml = String(data: data, encoding: .utf8) else { return nil }
        // Tracked changes to the page setup hold a second, old section inside the real one.
        if xml.contains("<w:sectPrChange") { xml = strip(xml, "<w:sectPrChange[\\s\\S]*?</w:sectPrChange>") }
        var setup = DocxPageSetup(section: letterSection)
        // Only the section that closes the body: an earlier one belongs to a paragraph.
        if let end = xml.range(of: "</w:sectPr>", options: .backwards),
           let start = xml.range(of: "<w:sectPr", options: .backwards, range: xml.startIndex..<end.lowerBound),
           xml[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("</w:body>") {
            setup.section = String(xml[start.lowerBound..<end.upperBound])
        }
        // Drop anything in a namespace our document.xml doesn't declare (w14:, w15:, mc: …).
        setup.section = strip(setup.section, "<(?!/?(?:w|r):)[^>]*>")
        setup.section = strip(setup.section, "\\s(?!(?:w|r|xmlns):)[A-Za-z0-9]+:[A-Za-z0-9]+=\"[^\"]*\"")

        let relations = entries["word/_rels/document.xml.rels"].flatMap { XMLTree.parse($0) }?.all("Relationship") ?? []
        let overrides = entries["[Content_Types].xml"].flatMap { XMLTree.parse($0) }?.all("Override") ?? []
        var types: [String: String] = [:] // picture extension -> content type

        /// Takes over one part with its content type, its own relationships and the pictures it uses.
        func carry(_ path: String, fallbackType: String) {
            guard let part = entries[path], !setup.files.contains(where: { $0.path == path }) else { return }
            setup.files.append(File(path: path, data: part))
            let type = overrides.first { $0.attrs["PartName"]?.lowercased() == "/" + path.lowercased() }?.attrs["ContentType"] ?? fallbackType
            setup.contentTypes += "<Override PartName=\"/\(DocxWriter.escape(path))\" ContentType=\"\(DocxWriter.escape(type))\"/>"
            let folder = (path as NSString).deletingLastPathComponent
            let relsPath = folder + "/_rels/" + (path as NSString).lastPathComponent + ".rels"
            guard let rels = entries[relsPath] else { return }
            setup.files.append(File(path: relsPath, data: rels))
            for r in XMLTree.parse(rels)?.all("Relationship") ?? [] where r.attrs["TargetMode"] != "External" {
                guard let item = r.attrs["Target"] else { continue }
                let itemPath = DocxReader.resolve(base: folder, target: item)
                guard let bytes = entries[itemPath], !setup.files.contains(where: { $0.path == itemPath }) else { continue }
                setup.files.append(File(path: itemPath, data: bytes))
                let ext = (itemPath as NSString).pathExtension.lowercased()
                if !["png", "jpeg", "gif", "xml", "rels", ""].contains(ext) { types[ext] = pictureType(ext) }
            }
        }

        let wordType = "application/vnd.openxmlformats-officedocument.wordprocessingml."
        for reference in matches(setup.section, "<w:(?:header|footer)Reference[^>]*/>") {
            guard let id = matches(reference, "r:id=\"[^\"]*\"").first?.dropFirst(6).dropLast(),
                  let relation = relations.first(where: { $0.attrs["Id"] == String(id) }),
                  let target = relation.attrs["Target"], let type = relation.attrs["Type"],
                  entries[DocxReader.resolve(base: "word", target: target)] != nil else {
                setup.section = setup.section.replacingOccurrences(of: reference, with: "")
                continue
            }
            let path = DocxReader.resolve(base: "word", target: target)
            setup.relationships.append(Relationship(id: String(id), type: type, target: "/" + path))
            carry(path, fallbackType: wordType + (type.hasSuffix("/header") ? "header+xml" : "footer+xml"))
        }

        // Notes and comments, with the parts newer Word versions add for replies and authors.
        for relation in relations where relation.attrs["TargetMode"] != "External" {
            guard let id = relation.attrs["Id"], let type = relation.attrs["Type"], let target = relation.attrs["Target"],
                  let name = type.split(separator: "/").last.map(String.init),
                  ["footnotes", "endnotes", "comments", "commentsExtended", "commentsIds", "commentsExtensible", "people"].contains(name) else { continue }
            let path = DocxReader.resolve(base: "word", target: target)
            // The extra parts have their own content types: without one they can't be carried over.
            let known = overrides.contains { $0.attrs["PartName"]?.lowercased() == "/" + path.lowercased() }
            guard let data = entries[path], known || ["footnotes", "endnotes", "comments"].contains(name) else { continue }
            setup.relationships.append(Relationship(id: id, type: type, target: "/" + path))
            carry(path, fallbackType: wordType + name + "+xml")
            let kind = String(name.dropLast()) // footnote, endnote, comment
            guard ["footnotes", "endnotes", "comments"].contains(name) else { continue }
            for note in XMLTree.parse(data)?.all(kind) ?? [] {
                if let id = note.attrs["id"] { setup.noteKeys.insert(kind + "/" + id) }
            }
        }
        for (ext, type) in types.sorted(by: { $0.key < $1.key }) {
            setup.contentTypes = "<Default Extension=\"\(DocxWriter.escape(ext))\" ContentType=\"\(type)\"/>" + setup.contentTypes
        }
        // Never write a file Word would call damaged: fall back to the page size and margins alone.
        if !isValid(setup.section) {
            let basics = matches(setup.section, "<w:(?:pgSz|pgMar)[^>]*/>").joined()
            setup.section = "<w:sectPr>\(basics)</w:sectPr>"
            if basics.isEmpty || !isValid(setup.section) { setup.section = letterSection }
        }
        return setup
    }

    private static func pictureType(_ ext: String) -> String {
        switch ext.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "bmp": return "image/bmp"
        case "tif", "tiff": return "image/tiff"
        case "emf": return "image/x-emf"
        case "wmf": return "image/x-wmf"
        case "svg": return "image/svg+xml"
        default: return "application/octet-stream"
        }
    }

    private static func isValid(_ section: String) -> Bool {
        XMLTree.parse(Data("<x xmlns:w=\"w\" xmlns:r=\"r\">\(section)</x>".utf8)) != nil
    }

    private static func strip(_ text: String, _ pattern: String) -> String {
        text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
    }

    private static func matches(_ text: String, _ pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }
}
