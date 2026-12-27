import Foundation

/// Serializes a `DocxModel` into a minimal, valid .docx package:
/// [Content_Types].xml, _rels/.rels, docProps/core.xml, word/document.xml, word/styles.xml,
/// word/numbering.xml, word/_rels/document.xml.rels and word/media/*. ZIP "stored" method + CRC-32.
enum DocxWriter {
    static let mainNS = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"

    struct Media {
        let path: String   // relative to word/
        let rid: String
        let data: Data
    }

    /// Everything `document.xml` refers to, collected while it is written.
    struct Parts {
        var media: [Media] = []
        var links: [String] = []
        /// Numbered lists: numbering id and first number.
        var numbered: [(id: Int, start: Int)] = []
        /// File name of pictures in word/media, kept clear of any the header or footer brought along.
        var mediaName = "image"
        /// Start of the relationship ids of new pictures.
        var pictureId = "rIdImg"
        /// Notes and comments whose text is in the file. Anything else must not be referred to.
        var noteKeys: Set<String> = []
        /// Commented runs still to come, by comment id: the comment closes after the last one.
        var commentRuns: [String: Int] = [:]
        var openComments: Set<String> = []
        /// The numbered list being written: each run of numbered paragraphs is its own list.
        var currentNumbered: Int?
    }

    /// `setup`: page size, margins, headers and footers of the file being saved over, so they survive.
    static func write(_ model: DocxModel, setup: DocxPageSetup? = nil, date: Date = Date()) -> Data {
        var parts = Parts()
        if let setup {
            parts.mediaName = setup.freeMediaName
            parts.noteKeys = setup.noteKeys
            for paragraph in model.allParagraphs {
                for run in paragraph.runs where !run.text.isEmpty {
                    for id in run.comments where setup.noteKeys.contains("comment/" + id) {
                        parts.commentRuns[id, default: 0] += 1
                    }
                }
            }
        }
        let document = documentXML(model, setup: setup, parts: &parts)
        var zip = ZipWriter(date: date)
        zip.add("[Content_Types].xml", Data(contentTypes(setup).utf8))
        zip.add("_rels/.rels", Data(rootRelsXML.utf8))
        zip.add("docProps/core.xml", Data(coreXML(date: date).utf8))
        zip.add("word/document.xml", Data(document.utf8))
        zip.add("word/styles.xml", Data(stylesXML.utf8))
        zip.add("word/numbering.xml", Data(numberingXML(parts.numbered).utf8))
        zip.add("word/_rels/document.xml.rels", Data(documentRelsXML(parts, setup: setup).utf8))
        for m in parts.media { zip.add("word/" + m.path, m.data) }
        for f in setup?.files ?? [] { zip.add(f.path, f.data) }
        return zip.finish()
    }

    // MARK: document.xml

    static func documentXML(_ model: DocxModel, setup: DocxPageSetup?, parts: inout Parts) -> String {
        var x = header
        x += "<w:document xmlns:w=\"\(mainNS)\" xmlns:r=\"\(relNS)\""
        x += " xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\""
        x += " xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
        x += " xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><w:body>"

        var lastWasTable = false
        for block in model.blocks {
            switch block {
            case .paragraph(let p):
                x += listedParagraphXML(p, parts: &parts)
                lastWasTable = false
            case .table(let t):
                parts.currentNumbered = nil
                if !t.rows.isEmpty {
                    x += tableXML(t, parts: &parts)
                    parts.currentNumbered = nil
                    lastWasTable = true
                }
            }
        }
        if model.blocks.isEmpty || lastWasTable { x += "<w:p/>" } // Word wants a paragraph after a table
        x += setup?.section ?? DocxPageSetup.letterSection
        x += "</w:body></w:document>"
        return x
    }

    /// A paragraph with the numbering of the list it belongs to.
    static func listedParagraphXML(_ p: DocxParagraph, parts: inout Parts) -> String {
        var numId: Int?
        switch p.list {
        case .bullet:
            numId = 1 // the shared bullet list
            parts.currentNumbered = nil
        case .numbered:
            if parts.currentNumbered == nil {
                let id = parts.numbered.count + 2
                parts.currentNumbered = id
                parts.numbered.append((id: id, start: p.listStart ?? 1))
            }
            numId = parts.currentNumbered
        case .off:
            parts.currentNumbered = nil
        }
        return paragraphXML(p, numId: numId, parts: &parts)
    }

    static func paragraphXML(_ p: DocxParagraph, numId: Int?, parts: inout Parts) -> String {
        var ppr = ""
        if p.heading > 0 {
            ppr += "<w:pStyle w:val=\"Heading\(min(p.heading, 3))\"/>"
        } else if numId != nil {
            ppr += "<w:pStyle w:val=\"ListParagraph\"/>"
        }
        if let numId {
            ppr += "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"\(numId)\"/></w:numPr>"
        }
        switch p.alignment {
        case .left: break
        case .center: ppr += "<w:jc w:val=\"center\"/>"
        case .right: ppr += "<w:jc w:val=\"right\"/>"
        case .justify: ppr += "<w:jc w:val=\"both\"/>"
        }
        var s = "<w:p>"
        if !ppr.isEmpty { s += "<w:pPr>\(ppr)</w:pPr>" }
        for inline in p.inlines {
            switch inline {
            case .note(let note):
                s += noteXML(note, parts: &parts)
            case .run(let r):
                let comments = openComments(r, parts: &parts, into: &s)
                defer { closeComments(comments, parts: &parts, into: &s) }
                if let link = r.link, !link.isEmpty, !r.text.isEmpty {
                    parts.links.append(link)
                    s += "<w:hyperlink r:id=\"rIdLink\(parts.links.count)\" w:history=\"1\">\(runXML(r))</w:hyperlink>"
                } else {
                    s += runXML(r)
                }
            case .image(let img): s += imageXML(img, parts: &parts)
            }
        }
        s += "</w:p>"
        return s
    }

    static func noteXML(_ note: DocxNote, parts: inout Parts) -> String {
        guard parts.noteKeys.remove(note.key) != nil else { return "" } // unknown, or a copy of one already written
        return "<w:r><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr><w:\(note.kind.rawValue)Reference w:id=\"\(escape(note.id))\"/></w:r>"
    }

    /// Starts the comments whose first text this is. Returns the comments on the text, for `closeComments`.
    static func openComments(_ r: DocxRun, parts: inout Parts, into s: inout String) -> [String] {
        let comments = r.text.isEmpty ? [] : r.comments.filter { parts.commentRuns[$0] != nil }
        for id in comments where parts.openComments.insert(id).inserted {
            s += "<w:commentRangeStart w:id=\"\(escape(id))\"/>"
        }
        return comments
    }

    static func closeComments(_ comments: [String], parts: inout Parts, into s: inout String) {
        for id in comments {
            parts.commentRuns[id, default: 1] -= 1
            if parts.commentRuns[id] == 0 {
                parts.commentRuns[id] = nil
                s += "<w:commentRangeEnd w:id=\"\(escape(id))\"/><w:r><w:commentReference w:id=\"\(escape(id))\"/></w:r>"
            }
        }
    }

    static func runXML(_ r: DocxRun) -> String {
        guard !r.text.isEmpty else { return "" }
        // Child order follows CT_RPr: b, i, strike, color, sz, szCs, highlight, u, shd.
        var rpr = ""
        if r.bold { rpr += "<w:b/><w:bCs/>" }
        if r.italic { rpr += "<w:i/><w:iCs/>" }
        if r.strike { rpr += "<w:strike/>" }
        if let c = r.color { rpr += "<w:color w:val=\"\(c)\"/>" }
        if let size = r.size {
            let half = max(2, Int((size * 2).rounded()))
            rpr += "<w:sz w:val=\"\(half)\"/><w:szCs w:val=\"\(half)\"/>"
        }
        var shading: String?
        if let h = r.highlight {
            if let name = DocxMetrics.highlightName(forHex: h) {
                rpr += "<w:highlight w:val=\"\(name)\"/>"
            } else {
                shading = h
            }
        }
        if r.underline { rpr += "<w:u w:val=\"single\"/>" }
        if let shading { rpr += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(shading)\"/>" }

        var s = "<w:r>"
        if !rpr.isEmpty { s += "<w:rPr>\(rpr)</w:rPr>" }
        var breaks: [XNode] = []
        s += textXML(r.text, breaks: &breaks)
        s += "</w:r>"
        return s
    }

    /// The text of a run. `breaks`: the breaks of the original paragraph, used up in order (they may be page breaks).
    static func textXML(_ text: String, breaks: inout [XNode]) -> String {
        var s = ""
        var buffer = ""
        func flush() {
            if !buffer.isEmpty {
                s += "<w:t xml:space=\"preserve\">\(escape(buffer))</w:t>"
                buffer = ""
            }
        }
        for ch in text {
            if ch == "\t" {
                flush()
                s += "<w:tab/>"
            } else if ch == "\n" || ch == "\r" || ch == "\r\n" || ch == "\u{2028}" {
                flush()
                s += breaks.isEmpty ? "<w:br/>" : breaks.removeFirst().xml
            } else {
                buffer.append(ch)
            }
        }
        flush()
        return s
    }

    static func imageXML(_ img: DocxImage, parts: inout Parts) -> String {
        let index = parts.media.count + 1
        let ext = img.ext == "jpg" ? "jpeg" : img.ext
        let rid = "\(parts.pictureId)\(index)"
        parts.media.append(Media(path: "media/\(parts.mediaName)\(index).\(ext)", rid: rid, data: img.data))
        let w = img.width > 0 ? img.width : 300
        let h = img.height > 0 ? img.height : 200
        let cx = Int(w * 12_700)
        let cy = Int(h * 12_700)
        return "<w:r><w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\">"
            + "<wp:extent cx=\"\(cx)\" cy=\"\(cy)\"/><wp:docPr id=\"\(index)\" name=\"Picture \(index)\"/>"
            + "<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">"
            + "<pic:pic><pic:nvPicPr><pic:cNvPr id=\"\(index)\" name=\"image\(index).\(ext)\"/><pic:cNvPicPr/></pic:nvPicPr>"
            + "<pic:blipFill><a:blip r:embed=\"\(rid)\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>"
            + "<pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(cx)\" cy=\"\(cy)\"/></a:xfrm>"
            + "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>"
            + "</a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"
    }

    static func tableXML(_ t: DocxTable, parts: inout Parts) -> String {
        tableXML(t) { cell in
            parts.currentNumbered = nil
            return cell.paragraphs.map { listedParagraphXML($0, parts: &parts) }.joined()
        }
    }

    /// `content` writes the paragraphs of a cell.
    static func tableXML(_ t: DocxTable, content: (DocxCell) -> String) -> String {
        let cells = t.editable.cells
        let columns = max(1, cells.map { row in row.reduce(0) { $0 + max($1.span, 1) } }.max() ?? 1)
        let grid = t.columnWidths.count == columns ? t.columnWidths : Array(repeating: 9360 / columns, count: columns) // 6.5" of text
        var s = "<w:tbl><w:tblPr><w:tblW w:w=\"0\" w:type=\"auto\"/><w:tblBorders>"
        for edge in ["top", "left", "bottom", "right", "insideH", "insideV"] {
            s += "<w:\(edge) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/>"
        }
        s += "</w:tblBorders><w:tblLook w:val=\"04A0\"/></w:tblPr><w:tblGrid>"
        for width in grid { s += "<w:gridCol w:w=\"\(width)\"/>" }
        s += "</w:tblGrid>"
        for row in cells {
            s += "<w:tr>"
            // Short rows are filled up with empty cells.
            let missing = columns - row.reduce(0) { $0 + max($1.span, 1) }
            var column = 0
            for cell in row + Array(repeating: DocxCell(), count: missing) {
                let span = max(cell.span, 1)
                let width = cell.width ?? grid[min(column, columns)..<min(column + span, columns)].reduce(0, +)
                column += span
                // A cell without a width of its own keeps following the text, as in the file it came from.
                let fixed = cell.width != nil || t.columnWidths.isEmpty
                s += "<w:tc><w:tcPr><w:tcW w:w=\"\(fixed ? width : 0)\" w:type=\"\(fixed ? "dxa" : "auto")\"/>"
                if span > 1 { s += "<w:gridSpan w:val=\"\(span)\"/>" }
                if let merge = cell.merge { s += "<w:vMerge w:val=\"\(merge == "restart" ? "restart" : "continue")\"/>" }
                if let fill = cell.fill { s += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(fill)\"/>" }
                s += "</w:tcPr>"
                s += content(cell)
                if cell.paragraphs.isEmpty { s += "<w:p/>" }
                s += "</w:tc>"
            }
            s += "</w:tr>"
        }
        s += "</w:tbl>"
        return s
    }

    /// XML-escapes text and drops characters XML 1.0 can't carry (and U+FFFC attachment markers).
    static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                let v = scalar.value
                let allowed = v == 0x9 || v == 0xA || v == 0xD || (v >= 0x20 && v != 0xFFFC && v != 0xFFFE && v != 0xFFFF)
                if allowed { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }

    // MARK: Package parts

    static let contentTypesXML = DocxWriter.header + """
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
<Default Extension="xml" ContentType="application/xml"/>\
<Default Extension="png" ContentType="image/png"/>\
<Default Extension="jpeg" ContentType="image/jpeg"/>\
<Default Extension="gif" ContentType="image/gif"/>\
<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>\
<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>\
</Types>
"""

    /// The standard list plus an entry for each header, footer and picture type that was carried over.
    static func contentTypes(_ setup: DocxPageSetup?) -> String {
        guard let setup, !setup.contentTypes.isEmpty else { return contentTypesXML }
        return contentTypesXML.replacingOccurrences(of: "</Types>", with: setup.contentTypes + "</Types>")
    }

    static let rootRelsXML = DocxWriter.header + """
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>\
<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\
</Relationships>
"""

    static func documentRelsXML(_ parts: Parts, setup: DocxPageSetup?) -> String {
        var s = header + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        s += "<Relationship Id=\"rIdStyles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>"
        s += "<Relationship Id=\"rIdNumbering\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering\" Target=\"numbering.xml\"/>"
        for (i, link) in parts.links.enumerated() {
            s += "<Relationship Id=\"rIdLink\(i + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink\" Target=\"\(escape(link))\" TargetMode=\"External\"/>"
        }
        for r in setup?.relationships ?? [] {
            s += "<Relationship Id=\"\(escape(r.id))\" Type=\"\(escape(r.type))\" Target=\"\(escape(r.target))\"/>"
        }
        for m in parts.media {
            s += "<Relationship Id=\"\(m.rid)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"\(m.path)\"/>"
        }
        s += "</Relationships>"
        return s
    }

    static func coreXML(date: Date) -> String {
        let stamp = ISO8601DateFormatter().string(from: date)
        return header + "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\""
            + " xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\""
            + " xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">"
            + "<dc:creator>Docx Editor</dc:creator>"
            + "<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:created>"
            + "<dcterms:modified xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:modified>"
            + "</cp:coreProperties>"
    }

    /// Used by the notes and comments of files that came from Word.
    static let noteStyles: String = {
        var s = ""
        for (id, name) in [("FootnoteText", "footnote text"), ("EndnoteText", "endnote text"), ("CommentText", "annotation text")] {
            s += "<w:style w:type=\"paragraph\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/><w:basedOn w:val=\"Normal\"/>"
            s += "<w:pPr><w:spacing w:after=\"0\" w:line=\"240\" w:lineRule=\"auto\"/></w:pPr>"
            s += "<w:rPr><w:sz w:val=\"20\"/><w:szCs w:val=\"20\"/></w:rPr></w:style>"
        }
        for (id, name) in [("FootnoteReference", "footnote reference"), ("EndnoteReference", "endnote reference")] {
            s += "<w:style w:type=\"character\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr></w:style>"
        }
        s += "<w:style w:type=\"character\" w:styleId=\"CommentReference\"><w:name w:val=\"annotation reference\"/>"
        s += "<w:rPr><w:sz w:val=\"16\"/><w:szCs w:val=\"16\"/></w:rPr></w:style>"
        return s
    }()

    static let stylesXML: String = {
        let h = DocxMetrics.headingColorHex
        func heading(_ level: Int, before: Int) -> String {
            let half = Int(DocxMetrics.headingSize(level) * 2)
            return "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(level)\"><w:name w:val=\"heading \(level)\"/>"
                + "<w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:uiPriority w:val=\"9\"/><w:qFormat/>"
                + "<w:pPr><w:keepNext/><w:spacing w:before=\"\(before)\" w:after=\"120\"/><w:outlineLvl w:val=\"\(level - 1)\"/></w:pPr>"
                + "<w:rPr><w:b/><w:bCs/><w:color w:val=\"\(h)\"/><w:sz w:val=\"\(half)\"/><w:szCs w:val=\"\(half)\"/></w:rPr></w:style>"
        }
        let body = Int(DocxMetrics.bodySize * 2)
        return DocxWriter.header + "<w:styles xmlns:w=\"\(DocxWriter.mainNS)\">"
            + "<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Calibri\" w:hAnsi=\"Calibri\" w:eastAsia=\"Calibri\" w:cs=\"Calibri\"/>"
            + "<w:sz w:val=\"\(body)\"/><w:szCs w:val=\"\(body)\"/><w:lang w:val=\"en-US\"/></w:rPr></w:rPrDefault>"
            + "<w:pPrDefault><w:pPr><w:spacing w:after=\"120\" w:line=\"276\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults>"
            + "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>"
            + heading(1, before: 360) + heading(2, before: 240) + heading(3, before: 200)
            + "<w:style w:type=\"paragraph\" w:styleId=\"ListParagraph\"><w:name w:val=\"List Paragraph\"/>"
            + "<w:basedOn w:val=\"Normal\"/><w:uiPriority w:val=\"34\"/><w:qFormat/>"
            + "<w:pPr><w:ind w:left=\"720\"/><w:contextualSpacing/></w:pPr></w:style>"
            + noteStyles
            + "<w:style w:type=\"table\" w:default=\"1\" w:styleId=\"TableNormal\"><w:name w:val=\"Normal Table\"/>"
            + "<w:uiPriority w:val=\"99\"/><w:semiHidden/><w:unhideWhenUsed/>"
            + "<w:tblPr><w:tblInd w:w=\"0\" w:type=\"dxa\"/><w:tblCellMar><w:top w:w=\"0\" w:type=\"dxa\"/>"
            + "<w:left w:w=\"108\" w:type=\"dxa\"/><w:bottom w:w=\"0\" w:type=\"dxa\"/><w:right w:w=\"108\" w:type=\"dxa\"/>"
            + "</w:tblCellMar></w:tblPr></w:style>"
            + "</w:styles>"
    }()

    static func numberingXML(_ numbered: [(id: Int, start: Int)]) -> String {
        var s = header + "<w:numbering xmlns:w=\"\(mainNS)\">"
        s += "<w:abstractNum w:abstractNumId=\"0\"><w:multiLevelType w:val=\"singleLevel\"/>"
        s += "<w:lvl w:ilvl=\"0\"><w:start w:val=\"1\"/><w:numFmt w:val=\"bullet\"/><w:lvlText w:val=\"\u{2022}\"/>"
        s += "<w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"720\" w:hanging=\"360\"/></w:pPr></w:lvl></w:abstractNum>"
        s += "<w:abstractNum w:abstractNumId=\"1\"><w:multiLevelType w:val=\"singleLevel\"/>"
        s += "<w:lvl w:ilvl=\"0\"><w:start w:val=\"1\"/><w:numFmt w:val=\"decimal\"/><w:lvlText w:val=\"%1.\"/>"
        s += "<w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"720\" w:hanging=\"360\"/></w:pPr></w:lvl></w:abstractNum>"
        s += "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num>"
        for list in numbered {
            s += "<w:num w:numId=\"\(list.id)\"><w:abstractNumId w:val=\"1\"/>"
            s += "<w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"\(list.start)\"/></w:lvlOverride></w:num>"
        }
        s += "</w:numbering>"
        return s
    }
}
