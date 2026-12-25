import Foundation

enum DocxError: Error, Equatable {
    case notADocx
    case missingPart(String)
    case badXML(String)
}

/// Reads a .docx (ZIP + WordprocessingML) into a `DocxModel`.
/// Understands paragraphs, runs (b/i/u/strike/sz/color/highlight), headings via pStyle,
/// alignment, lists (approximated as bullet or numbered), inline images and simple tables.
enum DocxReader {
    static func read(_ data: Data) throws -> DocxModel {
        try read(entries: try unzip(data))
    }

    static func unzip(_ data: Data) throws -> [String: Data] {
        do { return try ZipReader.entries(data) } catch { throw DocxError.notADocx }
    }

    static func read(entries: [String: Data]) throws -> DocxModel {

        var docPath = "word/document.xml"
        if let rels = entries["_rels/.rels"].flatMap({ XMLTree.parse($0) }) {
            for r in rels.all("Relationship") where (r.attrs["Type"] ?? "").hasSuffix("/officeDocument") {
                if let target = r.attrs["Target"] { docPath = resolve(base: "", target: target) }
            }
        }
        guard let docData = entries[docPath] else { throw DocxError.missingPart(docPath) }
        guard let root = XMLTree.parse(docData), let body = root.child("body") else { throw DocxError.badXML(docPath) }

        let dir = (docPath as NSString).deletingLastPathComponent
        let relsPath = join(dir, "_rels/" + (docPath as NSString).lastPathComponent + ".rels")
        var targets: [String: String] = [:]
        var links: [String: String] = [:]
        var stylesPath = join(dir, "styles.xml")
        var numberingPath = join(dir, "numbering.xml")
        if let rels = entries[relsPath].flatMap({ XMLTree.parse($0) }) {
            for r in rels.all("Relationship") {
                guard let id = r.attrs["Id"], let target = r.attrs["Target"] else { continue }
                let type = r.attrs["Type"] ?? ""
                if r.attrs["TargetMode"] == "External" {
                    if type.hasSuffix("/hyperlink") { links[id] = target }
                    continue
                }
                let path = resolve(base: dir, target: target)
                targets[id] = path
                if type.hasSuffix("/styles") { stylesPath = path }
                if type.hasSuffix("/numbering") { numberingPath = path }
            }
        }

        let source = DocxSource(entries: entries, documentPath: docPath, relationsPath: relsPath, root: root)
        let context = ReadContext(
            source: source,
            entries: entries,
            targets: targets,
            links: links,
            styles: StyleTable(entries[stylesPath].flatMap { XMLTree.parse($0) }),
            numbering: numberingLists(entries[numberingPath].flatMap { XMLTree.parse($0) })
        )
        var blocks: [DocxBlock] = []
        context.readBlocks(body.children, into: &blocks)
        source?.trailing = context.marks.between.filter { $0.name.hasPrefix("bookmark") }
        if case .paragraph(let last)? = blocks.last, last.inlines.isEmpty, last.list == .off { source?.emptyEnd = last.origin.value }
        // Word requires a paragraph after a table that ends the body (and always writes one).
        // That mandatory empty paragraph isn't content: drop it so table-final documents round-trip.
        if blocks.count >= 2, case .table = blocks[blocks.count - 2],
           case .paragraph(let last) = blocks[blocks.count - 1], last == DocxParagraph() {
            blocks.removeLast()
        }
        if blocks.isEmpty { blocks = [.paragraph(DocxParagraph())] }
        return DocxModel(blocks: blocks, source: Carried(source))
    }

    /// Resolves a relationship target against the folder of the part that owns it.
    static func resolve(base: String, target: String) -> String {
        var parts: [String] = target.hasPrefix("/") ? [] : base.split(separator: "/").map(String.init)
        for comp in target.split(separator: "/") {
            if comp == ".." {
                if !parts.isEmpty { parts.removeLast() }
            } else if comp != "." {
                parts.append(String(comp))
            }
        }
        return parts.joined(separator: "/")
    }

    private static func join(_ dir: String, _ name: String) -> String {
        dir.isEmpty ? name : dir + "/" + name
    }

    private static func numberingLists(_ root: XNode?) -> [String: NumberingList] {
        guard let root else { return [:] }
        var abstract: [String: NumberingList] = [:]
        for a in root.all("abstractNum") {
            guard let id = a.attrs["abstractNumId"] else { continue }
            let levels = a.all("lvl")
            let level = levels.first { $0.attrs["ilvl"] == "0" } ?? levels.first
            let format = level?.child("numFmt")?.attrs["val"] ?? "bullet"
            let kind: DocxListKind
            switch format {
            case "bullet": kind = .bullet
            case "none": kind = .off
            default: kind = .numbered
            }
            let start = level?.child("start")?.attrs["val"].flatMap { Int($0) } ?? 1
            abstract[id] = NumberingList(kind: kind, abstractId: id, start: start, restarts: false)
        }
        var result: [String: NumberingList] = [:]
        for n in root.all("num") {
            guard let id = n.attrs["numId"], let a = n.child("abstractNumId")?.attrs["val"] else { continue }
            var list = abstract[a] ?? NumberingList(kind: .bullet, abstractId: a, start: 1, restarts: false)
            let override = n.all("lvlOverride").first { $0.attrs["ilvl"] == "0" }?.child("startOverride")
            if let start = override?.attrs["val"].flatMap({ Int($0) }) {
                list.start = start
                list.restarts = true
            }
            result[id] = list
        }
        return result
    }
}

private struct NumberingList {
    var kind: DocxListKind
    var abstractId: String
    /// First number of the list.
    var start: Int
    /// The list restarts at `start` instead of carrying on from an earlier list of the same definition.
    var restarts: Bool
}

/// Counts numbered items while the body is read, the way Word does, so an item that comes after other
/// text keeps its number ("1. Marie Curie", a paragraph about her, "2. Leonardo da Vinci").
private final class ListCounter {
    private var counts: [String: Int] = [:]
    private var seen: Set<String> = []

    func next(numId: String, level: String, list: NumberingList) -> Int {
        let key = list.abstractId + "/" + level
        let first = seen.insert(numId + "/" + level).inserted
        let value: Int
        if level != "0" {
            value = (counts[key] ?? 0) + 1
        } else if first && list.restarts {
            value = list.start
        } else {
            value = counts[key].map { $0 + 1 } ?? list.start
        }
        counts[key] = value
        return value
    }
}

/// "on/off" properties: <w:b/> = on, <w:b w:val="0"/> = off, absent = nil.
private func onOff(_ node: XNode?) -> Bool? {
    guard let node else { return nil }
    let v = (node.attrs["val"] ?? "").lowercased()
    return !(v == "0" || v == "false" || v == "off" || v == "none")
}

private func validHex(_ value: String) -> String? {
    let s = value.uppercased()
    guard s.count == 6, s.allSatisfy({ $0.isHexDigit }) else { return nil }
    return s
}

private struct StyleTable {
    struct Style {
        var name: String
        var basedOn: String? = nil
        var size: Double? = nil
        var bold: Bool? = nil
        var italic: Bool? = nil
    }

    var styles: [String: Style] = [:]
    var defaultSize: Double = 11
    var defaultParagraphStyle: String?

    init(_ root: XNode?) {
        guard let root else { return }
        if let sz = root.child("docDefaults")?.child("rPrDefault")?.child("rPr")?.child("sz")?.attrs["val"],
           let v = Double(sz) {
            defaultSize = v / 2
        }
        for s in root.all("style") {
            guard let id = s.attrs["styleId"] else { continue }
            let rpr = s.child("rPr")
            var style = Style(name: s.child("name")?.attrs["val"] ?? id, basedOn: s.child("basedOn")?.attrs["val"])
            if let sz = rpr?.child("sz")?.attrs["val"], let v = Double(sz) { style.size = v / 2 }
            style.bold = onOff(rpr?.child("b"))
            style.italic = onOff(rpr?.child("i"))
            styles[id] = style
            let isDefault = s.attrs["default"] == "1" || s.attrs["default"] == "true"
            if s.attrs["type"] == "paragraph" && isDefault { defaultParagraphStyle = id }
        }
    }

    /// Walks the basedOn chain looking for "heading N" / "Title".
    func headingLevel(_ id: String?) -> Int {
        var current = id
        var depth = 0
        while let cid = current, depth < 8 {
            let name = (styles[cid]?.name ?? cid).lowercased().replacingOccurrences(of: " ", with: "")
            if name == "title" { return 1 }
            if name == "subtitle" { return 2 }
            if name.hasPrefix("heading"), let level = Int(name.dropFirst(7)), level >= 1 { return min(level, 3) }
            current = styles[cid]?.basedOn
            depth += 1
        }
        return 0
    }

    func listKind(_ id: String?) -> DocxListKind? {
        guard let id else { return nil }
        let name = (styles[id]?.name ?? id).lowercased()
        if name.hasPrefix("list bullet") || name.hasPrefix("listbullet") { return .bullet }
        if name.hasPrefix("list number") || name.hasPrefix("listnumber") { return .numbered }
        return nil
    }

    /// Font size of a paragraph style (following basedOn), falling back to the document default.
    func paragraphSize(_ id: String?) -> Double {
        var current = id ?? defaultParagraphStyle
        var depth = 0
        while let cid = current, depth < 8 {
            if let size = styles[cid]?.size { return size }
            current = styles[cid]?.basedOn
            depth += 1
        }
        if let def = defaultParagraphStyle, let size = styles[def]?.size { return size }
        return defaultSize
    }

    /// Bold/italic implied by a character style such as "Strong" or "Emphasis".
    func characterFlags(_ id: String?) -> (bold: Bool, italic: Bool)? {
        guard let id else { return nil }
        let style = styles[id]
        let name = (style?.name ?? id).lowercased()
        let bold = style?.bold ?? name.contains("strong")
        let italic = style?.italic ?? name.contains("emphasis")
        return bold || italic ? (bold, italic) : nil
    }
}

/// Which comments are open at this point of the document, and how many notes were seen so far.
private final class ReadMarks {
    var open: [String] = []
    /// Comments already attached to some text.
    var placed: Set<String> = []
    /// Comments without any text before them: they go to the next text.
    var waiting: [String] = []
    var notes: [DocxNote.Kind: Int] = [:]

    // For putting unchanged parts back when saving.
    var nextId = 0
    /// Bookmarks and comment marks since the last block.
    var between: [XNode] = []
    var formats: [String: RunFormat] = [:]
    var fieldDepth = 0
    var fieldCount = 0
    /// Comments that start or end between the rows or cells of the table being read.
    var tableComments: Set<String> = []
}

private struct ReadContext {
    let source: DocxSource?
    let entries: [String: Data]
    let targets: [String: String]
    let links: [String: String]
    let styles: StyleTable
    let numbering: [String: NumberingList]
    let counter = ListCounter()
    let marks = ReadMarks()

    func readBlocks(_ nodes: [XNode], into blocks: inout [DocxBlock]) {
        for n in nodes {
            switch n.name {
            case "p":
                var para = paragraph(n)
                if case .paragraph(let previous)? = blocks.last, previous.list == .numbered {
                    para.listStart = nil // follows on from the item above
                }
                remember(&para, node: n)
                blocks.append(.paragraph(para))
            case "tbl":
                let leading = marks.between
                marks.between = []
                var t = table(n)
                if let source {
                    let origin = TableOrigin(source: source, node: n, leading: leading, rows: Self.rowNodes(n.children))
                    origin.untouched = t
                    t.origin.value = origin
                }
                if !t.rows.isEmpty { blocks.append(.table(t)) }
            case "sdt":
                if let content = n.child("sdtContent") { readBlocks(content.children, into: &blocks) }
            case "customXml":
                readBlocks(n.children, into: &blocks)
            case "commentRangeStart", "commentRangeEnd":
                commentRange(n)
                marks.between.append(n)
            case "bookmarkStart", "bookmarkEnd":
                marks.between.append(n)
            default:
                break
            }
        }
    }

    /// Keeps the paragraph's own XML with it, and notes which paragraphs share a comment or a field.
    private func remember(_ para: inout DocxParagraph, node: XNode) {
        guard let source else { return }
        marks.nextId += 1
        let id = marks.nextId
        let leading = marks.between
        marks.between = []
        para.origin.value = ParagraphOrigin(source: source, id: id, node: node, leading: leading, read: para)

        var groups = Set(para.runs.flatMap(\.comments).map { "comment/" + $0 })
        if marks.fieldDepth > 0 { groups.insert("field/\(marks.fieldCount)") }
        for n in leading + [node] {
            n.visit { n in
                switch n.name {
                case "commentRangeStart", "commentRangeEnd", "commentReference":
                    if let id = n.attrs["id"] { groups.insert("comment/" + id) }
                case "fldChar":
                    if n.attrs["fldCharType"] == "begin" {
                        if marks.fieldDepth == 0 { marks.fieldCount += 1 }
                        marks.fieldDepth += 1
                        groups.insert("field/\(marks.fieldCount)")
                    } else if n.attrs["fldCharType"] == "end" {
                        marks.fieldDepth = max(0, marks.fieldDepth - 1)
                    }
                default:
                    break
                }
            }
        }
        for key in groups { source.groups[key, default: []].insert(id) }
    }

    /// The rows and cells of a table, in the order the reader finds them.
    private static func rowNodes(_ nodes: [XNode]) -> [(node: XNode, cells: [XNode])] {
        nodes.flatMap { n -> [(node: XNode, cells: [XNode])] in
            switch n.name {
            case "tr": return [(n, cellNodes(n.children))]
            case "sdt": return rowNodes(n.child("sdtContent")?.children ?? [])
            case "customXml": return rowNodes(n.children)
            default: return []
            }
        }
    }

    private static func cellNodes(_ nodes: [XNode]) -> [XNode] {
        nodes.flatMap { n -> [XNode] in
            switch n.name {
            case "tc": return [n]
            case "sdt": return cellNodes(n.child("sdtContent")?.children ?? [])
            case "customXml": return cellNodes(n.children)
            default: return []
            }
        }
    }

    /// The formatting of a run. Runs with the same formatting share one, so the text isn't cut up more than needed.
    private func format(_ properties: XNode?, read: DocxRun) -> RunFormat? {
        guard let source else { return nil }
        let kept = properties?.children.filter { $0.name != "rPrChange" } ?? []
        // Language and spelling marks say nothing about the look.
        let key = kept.filter { $0.name != "lang" && $0.name != "noProof" }.map(\.xml).joined()
            + "|\(read.size ?? 0)|\(read.color ?? "")|\(read.bold)\(read.italic)|\(read.link ?? "")"
        if let known = marks.formats[key] { return known }
        let format = RunFormat(source: source, properties: kept, read: read)
        marks.formats[key] = format
        return format
    }

    func paragraph(_ p: XNode) -> DocxParagraph {
        var para = DocxParagraph()
        var styleId: String?
        var noList = false // switched off here, whatever the style says
        if let ppr = p.child("pPr") {
            noList = ppr.child("numPr")?.child("numId")?.attrs["val"] == "0"
            styleId = ppr.child("pStyle")?.attrs["val"]
            switch ppr.child("jc")?.attrs["val"] ?? "" {
            case "center": para.alignment = .center
            case "right", "end": para.alignment = .right
            case "both", "distribute": para.alignment = .justify
            default: break
            }
            if let numId = ppr.child("numPr")?.child("numId")?.attrs["val"], numId != "0" {
                para.list = numbering[numId]?.kind ?? .bullet
                if let list = numbering[numId], list.kind == .numbered {
                    let level = ppr.child("numPr")?.child("ilvl")?.attrs["val"] ?? "0"
                    let number = counter.next(numId: numId, level: level, list: list)
                    if number > 1 && number <= 999 { para.listStart = number }
                }
            }
        }
        para.heading = styles.headingLevel(styleId)
        if para.list == .off, !noList, let kind = styles.listKind(styleId) { para.list = kind }
        if para.heading > 0 { para.list = .off }
        if para.list != .numbered { para.listStart = nil }
        let defaultSize: Double? = para.heading > 0 ? nil : styles.paragraphSize(styleId)
        collect(p.children, into: &para, defaultSize: defaultSize)
        return para
    }

    private func commentRange(_ n: XNode) {
        guard let id = n.attrs["id"] else { return }
        if n.name == "commentRangeEnd" {
            marks.open.removeAll { $0 == id }
        } else if !marks.open.contains(id) {
            marks.open.append(id)
        }
    }

    /// A comment on a picture, or on no text at all, stays with the nearest text.
    private func placeComment(_ id: String, in para: inout DocxParagraph) {
        guard marks.placed.insert(id).inserted else { return }
        if let i = para.inlines.lastIndex(where: { $0.textRun != nil }), var r = para.inlines[i].textRun {
            r.comments.append(id)
            para.inlines[i] = .run(r)
        } else {
            marks.waiting.append(id)
        }
    }

    private func collect(_ nodes: [XNode], into para: inout DocxParagraph, defaultSize: Double?, link: String? = nil) {
        for n in nodes {
            switch n.name {
            case "r":
                run(n, into: &para, defaultSize: defaultSize, link: link)
            case "hyperlink":
                let address = n.attrs["id"].flatMap { links[$0] }
                collect(n.children, into: &para, defaultSize: defaultSize, link: address ?? link)
            case "ins", "smartTag", "customXml", "fldSimple", "moveTo", "dir", "bdo":
                collect(n.children, into: &para, defaultSize: defaultSize, link: link)
            case "commentRangeStart", "commentRangeEnd":
                commentRange(n)
            case "sdt":
                if let content = n.child("sdtContent") {
                    collect(content.children, into: &para, defaultSize: defaultSize, link: link)
                }
            default:
                break // pPr, del, bookmarks, proofing marks…
            }
        }
    }

    private func run(_ r: XNode, into para: inout DocxParagraph, defaultSize: Double?, link: String?) {
        var props = DocxRun(text: "")
        if let link {
            // Word's Hyperlink look. The run's own colour or underline setting, read below, wins.
            props.link = link
            props.color = DocxMetrics.linkColorHex
            props.underline = true
        }
        if let rpr = r.child("rPr") {
            if let flags = styles.characterFlags(rpr.child("rStyle")?.attrs["val"]) {
                props.bold = flags.bold
                props.italic = flags.italic
            }
            if let v = onOff(rpr.child("b")) { props.bold = v }
            if let v = onOff(rpr.child("i")) { props.italic = v }
            if let v = onOff(rpr.child("strike")) { props.strike = v }
            if let u = rpr.child("u") {
                let v = (u.attrs["val"] ?? "single").lowercased()
                props.underline = !(v == "none" || v == "0" || v == "false")
            }
            if let sz = rpr.child("sz")?.attrs["val"], let halfPoints = Double(sz) { props.size = halfPoints / 2 }
            if let c = rpr.child("color")?.attrs["val"], let hex = validHex(c), hex != "000000" { props.color = hex }
            if let h = rpr.child("highlight")?.attrs["val"] {
                props.highlight = DocxMetrics.highlightHex(forName: h)
            } else if let fill = rpr.child("shd")?.attrs["fill"], let hex = validHex(fill) {
                props.highlight = hex
            }
        }
        if props.size == nil { props.size = defaultSize }
        if para.heading > 0 {
            props.bold = false // the heading style supplies the weight
            if let s = props.size, abs(s - DocxMetrics.headingSize(para.heading)) < 0.01 { props.size = nil }
            if props.color == DocxMetrics.headingColorHex { props.color = nil }
        } else if let s = props.size, abs(s - DocxMetrics.bodySize) < 0.01 {
            props.size = nil
        }

        props.format.value = format(r.child("rPr"), read: props)

        var pending: [DocxInline] = []
        var text = ""
        var commentIds: [String] = []
        for c in r.children {
            switch c.name {
            case "t":
                text += c.text
            case "tab", "ptab":
                text += "\t"
            case "br", "cr":
                text += "\u{2028}"
            case "noBreakHyphen":
                text += "-"
            case "footnoteReference", "endnoteReference":
                guard let id = c.attrs["id"] else { break }
                let kind: DocxNote.Kind = c.name == "footnoteReference" ? .footnote : .endnote
                if !text.isEmpty {
                    var t = props
                    t.text = text
                    pending.append(.run(t))
                    text = ""
                }
                let number = (marks.notes[kind] ?? 0) + 1
                marks.notes[kind] = number
                pending.append(.note(DocxNote(kind: kind, id: id, number: number)))
            case "commentReference":
                if let id = c.attrs["id"] { commentIds.append(id) }
            case "drawing", "pict", "object", "AlternateContent":
                if var img = image(in: c) {
                    img.origin.value = source.map { ImageOrigin(source: $0, node: c) }
                    if !text.isEmpty {
                        var t = props
                        t.text = text
                        pending.append(.run(t))
                        text = ""
                    }
                    pending.append(.image(img))
                }
            default:
                break
            }
        }
        if !text.isEmpty {
            var t = props
            t.text = text
            pending.append(.run(t))
        }
        for inline in pending {
            if case .run(var t) = inline {
                t.comments = marks.waiting + marks.open
                marks.placed.formUnion(t.comments)
                marks.waiting = []
                append(.run(t), to: &para)
            } else {
                append(inline, to: &para)
            }
        }
        for id in commentIds { placeComment(id, in: &para) }
    }

    private func append(_ inline: DocxInline, to para: inout DocxParagraph) {
        if case .run(let r) = inline, case .run(var last)? = para.inlines.last, last.sameStyle(as: r) {
            last.text += r.text
            para.inlines[para.inlines.count - 1] = .run(last)
        } else {
            para.inlines.append(inline)
        }
    }

    private func image(in node: XNode) -> DocxImage? {
        var id: String?
        if let blip = node.first("blip") {
            id = blip.attrs["embed"]
        } else if let imageData = node.first("imagedata") {
            id = imageData.attrs["id"]
        }
        guard let id, let path = targets[id], let data = entries[path] else { return nil }
        let ext: String
        switch (path as NSString).pathExtension.lowercased() {
        case "png": ext = "png"
        case "jpg", "jpeg": ext = "jpeg"
        case "gif": ext = "gif"
        default: return nil // EMF/WMF and friends can't be shown on iOS
        }
        var width = 0.0
        var height = 0.0
        if let extent = node.first("extent"),
           let cx = Double(extent.attrs["cx"] ?? ""), let cy = Double(extent.attrs["cy"] ?? "") {
            width = cx / 12_700  // EMU -> points
            height = cy / 12_700
        }
        return DocxImage(data: data, ext: ext, width: width, height: height)
    }

    private func table(_ t: XNode) -> DocxTable {
        var rows: [[DocxCell]] = []
        let outer = marks.tableComments, first = marks.nextId + 1
        marks.tableComments = []
        readRows(t.children, into: &rows)
        if marks.nextId >= first {
            for id in marks.tableComments { source?.groups["comment/" + id, default: []].formUnion(first...marks.nextId) }
        }
        marks.tableComments = outer
        guard rows.contains(where: { !$0.isEmpty }) else { return DocxTable(rows: []) }
        let widths = t.child("tblGrid")?.all("gridCol").compactMap { $0.attrs["w"].flatMap { Int($0) } } ?? []
        return DocxTable(cells: rows, columnWidths: widths.allSatisfy { $0 > 0 } ? widths : [])
    }

    private func readRows(_ nodes: [XNode], into rows: inout [[DocxCell]]) {
        for n in nodes {
            switch n.name {
            case "tr":
                var row: [DocxCell] = []
                readCells(n.children, into: &row)
                rows.append(row)
            case "sdt":
                if let content = n.child("sdtContent") { readRows(content.children, into: &rows) }
            case "customXml":
                readRows(n.children, into: &rows)
            case "commentRangeStart", "commentRangeEnd":
                commentRange(n)
                if let id = n.attrs["id"] { marks.tableComments.insert(id) }
            default:
                break
            }
        }
    }

    private func readCells(_ nodes: [XNode], into row: inout [DocxCell]) {
        for n in nodes {
            switch n.name {
            case "tc":
                var cell = DocxCell()
                let properties = n.child("tcPr")
                if let span = properties?.child("gridSpan")?.attrs["val"].flatMap({ Int($0) }) { cell.span = min(max(span, 1), 63) }
                if let width = properties?.child("tcW"), width.attrs["type"] ?? "dxa" == "dxa",
                   let twips = width.attrs["w"].flatMap({ Int($0) }), twips > 0 { cell.width = twips }
                cell.fill = properties?.child("shd")?.attrs["fill"].flatMap { validHex($0) }
                if let merge = properties?.child("vMerge") { cell.merge = merge.attrs["val"] ?? "continue" }
                marks.between = []
                readCellParagraphs(n.children, into: &cell.paragraphs)
                for mark in marks.between where mark.name.hasPrefix("comment") {
                    if let id = mark.attrs["id"] { marks.tableComments.insert(id) }
                }
                marks.between = []
                if cell.paragraphs.isEmpty { cell.paragraphs = [DocxParagraph()] }
                row.append(cell)
            case "sdt":
                if let content = n.child("sdtContent") { readCells(content.children, into: &row) }
            case "customXml":
                readCells(n.children, into: &row)
            case "commentRangeStart", "commentRangeEnd":
                commentRange(n)
                if let id = n.attrs["id"] { marks.tableComments.insert(id) }
            default:
                break
            }
        }
    }

    /// The paragraphs of a cell. A table inside the cell becomes ordinary paragraphs.
    private func readCellParagraphs(_ nodes: [XNode], into paragraphs: inout [DocxParagraph]) {
        var blocks: [DocxBlock] = []
        readBlocks(nodes, into: &blocks)
        for block in blocks {
            switch block {
            case .paragraph(let p): paragraphs.append(p)
            case .table(let t): paragraphs += t.cells.flatMap { row in row.flatMap(\.paragraphs) }
            }
        }
        // Word always writes an empty paragraph after a table inside a cell.
        if blocks.count > 1, case .table = blocks[blocks.count - 2], paragraphs.last == DocxParagraph() { paragraphs.removeLast() }
    }
}
