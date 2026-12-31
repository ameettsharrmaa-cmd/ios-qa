import Foundation

/// DOCX editor with formatting (bold / italic / underline / strikethrough / highlight / alignment / size / colour /
/// heading / lists), plus insert / delete / duplicate paragraphs, links and tables, and save / save-as-copy.
///
/// Only paragraphs the user edited are touched on save; every other part of the file is written back as it was.
/// In an edited paragraph only what the user changed is written: a formatting that was changed goes to all its
/// runs, a changed word goes into the run it was in (`DocxTextEdit`). Mixed formatting and pictures stay.
final class DocxEditor {
    enum Align: Equatable { case left, center, right, justify }

    /// Run vertical alignment (superscript / subscript).
    enum VAlign: Equatable { case none, superscript, `subscript` }

    enum ListType: Equatable { case none, bullet, number }

    struct EditableParagraph: Identifiable, Equatable {
        let id: Int
        /// Index among the body paragraphs of the loaded file, or nil if newly inserted.
        var sourceIndex: Int?
        var text: String
        var bold = false
        var italic = false
        var underline = false
        var strikethrough = false
        var vertAlign: VAlign = .none
        /// Highlight colour name (yellow / green / cyan / magenta / lightGray) or "none".
        var highlight = "none"
        /// Font family, or "" for the document default.
        var fontFamily = ""
        var align: Align = .left
        var fontSize = 12
        var colorHex = "000000"
        var heading = 0
        var listType: ListType = .none
        /// If set, this paragraph is a hyperlink to this address.
        var linkUrl: String?
        /// If above 0, this item is a table placeholder of `tableRows` x `tableCols`.
        var tableRows = 0
        var tableCols = 0
        /// The pictures of the paragraph, shown under its text.
        var pictures: [DocxPicture] = []
        /// For a copy of a paragraph of the file: the index of that paragraph.
        var copyOf: Int?
        var originalText = ""

        var isTable: Bool { tableRows > 0 && tableCols > 0 }
    }

    enum SaveMode { case overwrite, copy }

    struct SaveResult {
        let bytes: Data
        let wroteToOriginal: Bool
    }

    struct Snapshot {
        let items: [EditableParagraph]
        let dirty: Set<Int>
        let nextNewId: Int
    }

    enum EditorError: LocalizedError {
        case notLoaded
        case noBody

        var errorDescription: String? {
            switch self {
            case .notLoaded: return "load() before save()"
            case .noBody: return "The Word file has no readable text part."
            }
        }
    }

    private(set) var sourceURL: URL?
    private var baseData: Data?
    private var items: [EditableParagraph] = []
    /// The paragraphs as they were loaded, by id: what the file itself says.
    private var loaded: [Int: EditableParagraph] = [:]
    private var dirty: Set<Int> = []
    private var nextNewId = -1
    /// The size of text that does not say its own, from the file's defaults.
    private(set) var defaultSize = 12

    // MARK: Load

    @discardableResult
    func load(url: URL) throws -> [EditableParagraph] {
        let data = try Data(contentsOf: url)
        return try load(data: data, url: url)
    }

    @discardableResult
    func load(data: Data, url: URL? = nil) throws -> [EditableParagraph] {
        let package = try OfficePackage(data: data)
        let main = Docx.mainPart(package)
        guard let root = package.tree(main), let body = root.child("body") else { throw EditorError.noBody }
        let numbering = package.tree(OfficePackage.resolve("numbering.xml", from: main))
        let pictures = DocxPictures(package, main: main)
        let defaults = package.tree(OfficePackage.resolve("styles.xml", from: main))?.child("docDefaults")
        let half: Int = Int(defaults?.child("rPrDefault")?.child("rPr")?.child("sz")?.attr("val") ?? "") ?? 24
        let standard: Int = half > 1 ? half / 2 : 12
        var list: [EditableParagraph] = []
        var index = 0
        for p in body.all("p") {
            var item = DocxEditor.read(p, index: index, numbering: numbering, defaultSize: standard)
            let found = pictures.pictures(in: p)
            item.pictures = found.before + found.after
            list.append(item)
            index += 1
        }
        defaultSize = standard
        sourceURL = url
        baseData = data
        dirty = []
        nextNewId = -1
        items = list
        loaded = [:]
        for item in list { loaded[item.id] = item }
        return list
    }

    private static func read(_ p: XNode, index: Int, numbering: XNode?, defaultSize: Int) -> EditableParagraph {
        let props = Docx.runs(of: p).first?.run.child("rPr")
        let text = Docx.text(of: p)
        var item = EditableParagraph(id: index, sourceIndex: index, text: text)
        item.originalText = text
        item.fontSize = defaultSize
        item.heading = Docx.headingLevel(style: Docx.styleID(of: p), deep: false)
        item.bold = Docx.isOn(props?.child("b"))
        item.italic = Docx.isOn(props?.child("i"))
        let underline: String = props?.child("u")?.attr("val") ?? "none"
        item.underline = props?.child("u") != nil && underline != "none"
        item.strikethrough = Docx.isOn(props?.child("strike"))
        switch props?.child("vertAlign")?.attr("val") ?? "" {
        case "superscript": item.vertAlign = .superscript
        case "subscript": item.vertAlign = .subscript
        default: item.vertAlign = .none
        }
        let highlight: String = props?.child("highlight")?.attr("val") ?? "none"
        item.highlight = highlight.isEmpty ? "none" : highlight
        item.fontFamily = props?.child("rFonts")?.attr("ascii") ?? ""
        switch p.child("pPr")?.child("jc")?.attr("val") ?? "" {
        case "center": item.align = .center
        case "right", "end": item.align = .right
        case "both", "distribute": item.align = .justify
        default: item.align = .left
        }
        if let half = Int(props?.child("sz")?.attr("val") ?? ""), half > 1 { item.fontSize = half / 2 }
        item.colorHex = props?.child("color")?.attr("val") ?? "000000"
        if let numID = Docx.numID(of: p) {
            let format: String = Docx.numFormat(numID: numID, level: Docx.numLevel(of: p), numbering: numbering) ?? ""
            item.listType = format.lowercased().contains("bullet") ? .bullet : .number
        }
        return item
    }

    // MARK: Edit

    func current() -> [EditableParagraph] { items }

    func update(_ p: EditableParagraph) {
        guard let i = items.firstIndex(where: { $0.id == p.id }) else { return }
        items[i] = p
        dirty.insert(p.id)
    }

    /// Inserts a blank new paragraph after `afterId` (or at the end if it is not found).
    @discardableResult
    func insertAfter(_ afterId: Int) -> EditableParagraph {
        var np = EditableParagraph(id: nextNewId, sourceIndex: nil, text: "")
        np.fontSize = defaultSize
        nextNewId -= 1
        if let i = items.firstIndex(where: { $0.id == afterId }) {
            items.insert(np, at: i + 1)
        } else {
            items.append(np)
        }
        return np
    }

    /// Inserts a picture as a paragraph of its own after `afterId`.
    @discardableResult
    func insertPicture(after afterId: Int, _ data: Data, ext: String, widthPt: Double, heightPt: Double) -> EditableParagraph {
        var np = insertAfter(afterId)
        np.pictures = [DocxPicture(name: "new\(np.id).\(ext)", data: data, widthPt: widthPt, heightPt: heightPt)]
        update(np)
        return np
    }

    /// Duplicates a paragraph, inserting the copy right after it.
    @discardableResult
    func duplicate(_ id: Int) -> EditableParagraph? {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        let src = items[i]
        var copy = EditableParagraph(id: nextNewId, sourceIndex: nil, text: src.text)
        nextNewId -= 1
        copy.bold = src.bold
        copy.italic = src.italic
        copy.underline = src.underline
        copy.strikethrough = src.strikethrough
        copy.vertAlign = src.vertAlign
        copy.highlight = src.highlight
        copy.fontFamily = src.fontFamily
        copy.align = src.align
        copy.fontSize = src.fontSize
        copy.colorHex = src.colorHex
        copy.heading = src.heading
        copy.listType = src.listType
        copy.linkUrl = src.linkUrl
        copy.tableRows = src.tableRows
        copy.tableCols = src.tableCols
        copy.pictures = src.pictures
        copy.copyOf = src.sourceIndex ?? src.copyOf
        items.insert(copy, at: i + 1)
        return copy
    }

    func delete(_ id: Int) {
        items.removeAll { $0.id == id }
    }

    func snapshot() -> Snapshot {
        Snapshot(items: items, dirty: dirty, nextNewId: nextNewId)
    }

    func restore(_ s: Snapshot) {
        items = s.items
        dirty = s.dirty
        nextNewId = s.nextNewId
    }

    // MARK: Save

    /// Builds the edited file from the bytes that were loaded. `.overwrite` also writes it over the source file.
    func save(mode: SaveMode) throws -> SaveResult {
        guard let data = baseData else { throw EditorError.notLoaded }
        var package = try OfficePackage(data: data)
        let main = Docx.mainPart(package)
        guard let root = package.tree(main), let body = root.child("body") else { throw EditorError.noBody }
        let prefix = body.prefix
        let original = body.all("p")
        // As they are in the file, for the copies the user made of them.
        var copySources: [Int: XNode] = [:]
        for item in items where item.sourceIndex == nil {
            if let index = item.copyOf, index < original.count { copySources[index] = original[index].deepCopy() }
        }
        var keptSource: Set<Int> = []
        for item in items { if let index = item.sourceIndex { keptSource.insert(index) } }

        // 0) Numbering definitions for bullet / numbered lists that are new in this file.
        let lists = try prepareNumbering(&package, main: main, prefix: prefix)

        // 1) In-place edits to touched existing paragraphs only.
        for item in items {
            guard let index = item.sourceIndex, dirty.contains(item.id), index < original.count else { continue }
            applyInPlace(original[index], item, before: loaded[item.id], prefix: prefix, lists: lists)
        }

        // 2) New paragraphs, links and tables at their positions.
        var resolved: [Int: XNode] = [:]
        for item in items {
            if let index = item.sourceIndex, index < original.count { resolved[item.id] = original[index] }
        }
        for (position, item) in items.enumerated() where item.sourceIndex == nil {
            var anchor: XNode?
            var back = position - 1
            while back >= 0 {
                if let node = resolved[items[back].id] { anchor = node; break }
                back -= 1
            }
            let node: XNode
            if item.isTable {
                node = DocxEditor.tableNode(rows: item.tableRows, cols: item.tableCols, prefix: prefix)
            } else if let index = item.copyOf, let source = copySources[index] {
                node = source.deepCopy()
                DocxEditor.makeCopy(node)
                applyInPlace(node, item, before: loaded[index], prefix: prefix, lists: lists)
            } else {
                node = try newParagraph(item, package: &package, main: main, root: root, prefix: prefix, lists: lists)
            }
            DocxEditor.insert(node, after: anchor, in: body, atStartWhenNoAnchor: true)
            resolved[item.id] = node
        }

        // 3) Removed existing paragraphs.
        for (index, p) in original.enumerated() where !keptSource.contains(index) {
            if p.child("pPr")?.child("sectPr") != nil {
                // The end of a section: page size and columns of the text before it are kept here.
                p.children.removeAll { $0.name != "pPr" }
            } else {
                body.remove(p)
            }
        }

        package.set(main, tree: root)
        let bytes = package.data()
        var wrote = false
        if mode == .overwrite, let url = sourceURL {
            do {
                try bytes.write(to: url, options: .atomic)
                wrote = true
            } catch {
                wrote = false
            }
        }
        return SaveResult(bytes: bytes, wroteToOriginal: wrote)
    }

    /// Puts `node` after `anchor` in the body, or at the start (before the section properties when the body is empty).
    static func insert(_ node: XNode, after anchor: XNode?, in body: XNode, atStartWhenNoAnchor: Bool) {
        if let anchor, let index = body.index(of: anchor) {
            body.children.insert(node, at: index + 1)
            return
        }
        if atStartWhenNoAnchor {
            body.children.insert(node, at: 0)
            return
        }
        appendToBody(node, body: body)
    }

    /// Appends at the end of the text, before the closing section properties.
    static func appendToBody(_ node: XNode, body: XNode) {
        if let last = body.children.last, last.name == "sectPr" {
            body.children.insert(node, at: body.children.count - 1)
        } else {
            body.children.append(node)
        }
    }

    // MARK: Paragraph and run properties

    private static let paragraphOrder: [String] = [
        "pStyle", "keepNext", "keepLines", "pageBreakBefore", "framePr", "widowControl", "numPr", "suppressLineNumbers",
        "pBdr", "shd", "tabs", "suppressAutoHyphens", "kinsoku", "wordWrap", "overflowPunct", "topLinePunct",
        "autoSpaceDE", "autoSpaceDN", "bidi", "adjustRightInd", "snapToGrid", "spacing", "ind", "contextualSpacing",
        "mirrorIndents", "suppressOverlap", "jc", "textDirection", "textAlignment", "textboxTightWrap", "outlineLvl",
        "divId", "cnfStyle", "rPr", "sectPr", "pPrChange",
    ]

    private static let runOrder: [String] = [
        "rStyle", "rFonts", "b", "bCs", "i", "iCs", "caps", "smallCaps", "strike", "dstrike", "outline", "shadow",
        "emboss", "imprint", "noProof", "snapToGrid", "vanish", "webHidden", "color", "spacing", "w", "kern",
        "position", "sz", "szCs", "highlight", "u", "effect", "bdr", "shd", "fitText", "vertAlign", "rtl", "cs", "em",
        "lang", "eastAsianLayout", "specVanish", "oMath",
    ]

    /// Replaces the child with this name, or inserts it where the schema wants it.
    static func setChild(_ parent: XNode, _ node: XNode, order: [String]) {
        if let index = parent.children.firstIndex(where: { $0.name == node.name }) {
            parent.children[index] = node
            return
        }
        let rank: Int = order.firstIndex(of: node.name) ?? order.count
        var at = parent.children.count
        for (i, child) in parent.children.enumerated() {
            let childRank: Int = order.firstIndex(of: child.name) ?? order.count
            if childRank > rank { at = i; break }
        }
        parent.children.insert(node, at: at)
    }

    private static func properties(of node: XNode, name: String, prefix: String) -> XNode {
        if let existing = node.child(name) { return existing }
        let made = XNode(prefix + name)
        node.children.insert(made, at: 0)
        return made
    }

    private static func alignValue(_ align: Align) -> String {
        switch align {
        case .left: return "left"
        case .center: return "center"
        case .right: return "right"
        case .justify: return "both"
        }
    }

    private func applyParagraphProps(_ p: XNode, _ item: EditableParagraph, before: EditableParagraph?, prefix: String, lists: ListIDs) {
        let isNew = before == nil
        if isNew || before?.align != item.align {
            if isNew && item.align == .left {
                // A new paragraph is left-aligned without saying so.
            } else {
                let pPr = DocxEditor.properties(of: p, name: "pPr", prefix: prefix)
                DocxEditor.setChild(pPr, XNode(prefix + "jc", [prefix + "val": DocxEditor.alignValue(item.align)]),
                                    order: DocxEditor.paragraphOrder)
            }
        }
        if (isNew && item.heading != 0) || (!isNew && before?.heading != item.heading) {
            let pPr = DocxEditor.properties(of: p, name: "pPr", prefix: prefix)
            if item.heading >= 1 && item.heading <= 3 {
                DocxEditor.setChild(pPr, XNode(prefix + "pStyle", [prefix + "val": "Heading\(item.heading)"]),
                                    order: DocxEditor.paragraphOrder)
            } else {
                pPr.removeAll("pStyle")
            }
        }
        if (isNew && item.listType != .none) || (!isNew && before?.listType != item.listType) {
            let pPr = DocxEditor.properties(of: p, name: "pPr", prefix: prefix)
            let numID: String? = item.listType == .bullet ? lists.bullet : (item.listType == .number ? lists.number : nil)
            if let numID {
                let numPr = XNode(prefix + "numPr", [:], [
                    XNode(prefix + "ilvl", [prefix + "val": "0"]),
                    XNode(prefix + "numId", [prefix + "val": numID]),
                ])
                DocxEditor.setChild(pPr, numPr, order: DocxEditor.paragraphOrder)
            } else {
                pPr.removeAll("numPr")
            }
        }
    }

    /// Writes the character formatting of `item` into a run. With `before` (the paragraph as loaded) only the
    /// properties the user changed are written, so that runs with different formatting stay different.
    private func applyRunProps(_ run: XNode, _ item: EditableParagraph, before: EditableParagraph?, prefix: String) {
        let rPr = DocxEditor.properties(of: run, name: "rPr", prefix: prefix)
        let order = DocxEditor.runOrder
        let val = prefix + "val"

        func onOff(_ name: String, _ on: Bool) {
            if on {
                DocxEditor.setChild(rPr, XNode(prefix + name), order: order)
            } else if rPr.child(name) != nil {
                DocxEditor.setChild(rPr, XNode(prefix + name, [val: "0"]), order: order)
            }
        }
        if before?.bold != item.bold { onOff("b", item.bold) }
        if before?.italic != item.italic { onOff("i", item.italic) }
        if before?.strikethrough != item.strikethrough { onOff("strike", item.strikethrough) }

        if before?.underline == item.underline {
            // Not changed.
        } else if item.underline {
            DocxEditor.setChild(rPr, XNode(prefix + "u", [val: "single"]), order: order)
        } else if rPr.child("u") != nil {
            DocxEditor.setChild(rPr, XNode(prefix + "u", [val: "none"]), order: order)
        }

        if before?.vertAlign != item.vertAlign {
            switch item.vertAlign {
            case .superscript: DocxEditor.setChild(rPr, XNode(prefix + "vertAlign", [val: "superscript"]), order: order)
            case .subscript: DocxEditor.setChild(rPr, XNode(prefix + "vertAlign", [val: "subscript"]), order: order)
            case .none: rPr.removeAll("vertAlign")
            }
        }

        let highlight = item.highlight.trimmingCharacters(in: .whitespaces)
        if before?.highlight == item.highlight {
            // Not changed.
        } else if highlight.isEmpty || highlight == "none" {
            rPr.removeAll("highlight")
        } else {
            DocxEditor.setChild(rPr, XNode(prefix + "highlight", [val: highlight]), order: order)
        }

        let family: String = item.fontFamily.trimmingCharacters(in: .whitespaces)
        if before?.fontFamily == item.fontFamily {
            // Not changed.
        } else if family.isEmpty {
            // Back to the font of the document.
            rPr.removeAll("rFonts")
        } else {
            let fonts = rPr.child("rFonts") ?? XNode(prefix + "rFonts")
            for name in ["ascii", "hAnsi", "cs"] { fonts.setAttr(prefix + name, family) }
            // A font of the theme would win over the chosen one.
            for name in ["asciiTheme", "hAnsiTheme", "cstheme"] { fonts.setAttr(prefix + name, nil) }
            DocxEditor.setChild(rPr, fonts, order: order)
        }

        let sizeChanged = before == nil || before?.fontSize != item.fontSize
        if item.fontSize > 0 && sizeChanged {
            DocxEditor.setChild(rPr, XNode(prefix + "sz", [val: String(item.fontSize * 2)]), order: order)
        }

        let colorChanged = before == nil || before?.colorHex != item.colorHex
        let color = item.colorHex.trimmingCharacters(in: .whitespaces)
        if !color.isEmpty && colorChanged {
            DocxEditor.setChild(rPr, XNode(prefix + "color", [val: color]), order: order)
        }

        if rPr.children.isEmpty { run.remove(rPr) }
    }

    /// The children that hold the text of a run: text, tabs and line breaks.
    static func textNodes(_ text: String, prefix: String) -> [XNode] {
        var out: [XNode] = []
        var buffer = ""
        func flush() {
            if buffer.isEmpty { return }
            out.append(XNode(prefix + "t", ["xml:space": "preserve"], [], text: buffer))
            buffer = ""
        }
        for ch in text {
            if ch == "\n" {
                flush()
                out.append(XNode(prefix + "br"))
            } else if ch == "\t" {
                flush()
                out.append(XNode(prefix + "tab"))
            } else if ch != "\r" {
                buffer.append(ch)
            }
        }
        flush()
        return out
    }

    private static let textChildNames: Set<String> = ["t", "tab", "br", "cr", "noBreakHyphen"]

    private static func setText(_ run: XNode, _ text: String, prefix: String) {
        run.children.removeAll { textChildNames.contains($0.name) }
        var at = 0
        if let props = run.child("rPr"), let index = run.index(of: props) { at = index + 1 }
        run.children.insert(contentsOf: textNodes(text, prefix: prefix), at: at)
    }

    /// `before` is the paragraph of the file, which `p` still is.
    private func applyInPlace(_ p: XNode, _ item: EditableParagraph, before: EditableParagraph?, prefix: String, lists: ListIDs) {
        applyParagraphProps(p, item, before: before, prefix: prefix, lists: lists)
        let oldText: String = before?.text ?? Docx.text(of: p)
        if item.text != oldText && !DocxTextEdit.apply(item.text, to: p, prefix: prefix) {
            // No text yet: a run of its own, after a picture if there is one.
            let run = XNode(prefix + "r")
            DocxEditor.setText(run, item.text, prefix: prefix)
            p.children.append(run)
        }
        for entry in Docx.runs(of: p) { applyRunProps(entry.run, item, before: before, prefix: prefix) }
    }

    /// Makes a copied paragraph fit to stand beside the first one: marks and numbers that must be there only once go.
    private static func makeCopy(_ p: XNode) {
        for name in ["paraId", "textId"] {
            for key in Array(p.qualifiedAttrs.keys) where XNode.localName(key) == name { p.qualifiedAttrs[key] = nil }
        }
        p.child("pPr")?.removeAll("sectPr")
        let single: Set<String> = [
            "bookmarkStart", "bookmarkEnd", "commentRangeStart", "commentRangeEnd", "commentReference",
            "footnoteReference", "endnoteReference", "permStart", "permEnd",
        ]
        removeAll(single, below: p)
        var number: Int = Int(Clock.nowMs() % 1_000_000_000)
        for properties in p.descendants("docPr") {
            number += 1
            properties.qualifiedAttrs["id"] = String(number)
        }
    }

    private static func removeAll(_ names: Set<String>, below node: XNode) {
        node.children.removeAll { names.contains($0.name) }
        for child in node.children { removeAll(names, below: child) }
    }

    private func newParagraph(_ item: EditableParagraph, package: inout OfficePackage, main: String, root: XNode,
                              prefix: String, lists: ListIDs) throws -> XNode {
        let p = XNode(prefix + "p")
        applyParagraphProps(p, item, before: nil, prefix: prefix, lists: lists)
        if !item.pictures.isEmpty {
            for picture in item.pictures {
                let ext: String = (picture.name as NSString).pathExtension
                let drawing = DocxBuilder.picture(picture.data, ext: ext, widthPt: picture.widthPt, heightPt: picture.heightPt,
                                                  package: &package, main: main, prefix: prefix)
                p.children.append(XNode(prefix + "r", [:], [drawing]))
            }
            if item.text.isEmpty { return p }
        }
        let run = XNode(prefix + "r")
        let link: String = (item.linkUrl ?? "").trimmingCharacters(in: .whitespaces)
        if !link.isEmpty {
            // A real Word hyperlink.
            let shown = item.text.trimmingCharacters(in: .whitespaces).isEmpty ? link : item.text
            DocxEditor.setText(run, shown, prefix: prefix)
            applyRunProps(run, item, before: nil, prefix: prefix)
            let id = package.addRelationship(to: main, type: Docx.relBase + "hyperlink", target: link, external: true)
            let hyperlink = XNode(prefix + "hyperlink", ["r:id": id, "xmlns:r": Docx.rNS], [run])
            p.children.append(hyperlink)
        } else {
            DocxEditor.setText(run, item.text, prefix: prefix)
            applyRunProps(run, item, before: nil, prefix: prefix)
            p.children.append(run)
        }
        return p
    }

    /// A rows x cols table with thin borders and empty cells.
    static func tableNode(rows: Int, cols: Int, prefix: String, cells: [[String]] = []) -> XNode {
        let r = min(max(rows, 1), 50)
        let c = min(max(cols, 1), 20)
        let val = prefix + "val"
        var borders: [XNode] = []
        for side in ["top", "left", "bottom", "right", "insideH", "insideV"] {
            borders.append(XNode(prefix + side, [val: "single", prefix + "sz": "4", prefix + "space": "0", prefix + "color": "auto"]))
        }
        let tblPr = XNode(prefix + "tblPr", [:], [
            XNode(prefix + "tblW", [prefix + "w": "0", prefix + "type": "auto"]),
            XNode(prefix + "tblBorders", [:], borders),
        ])
        let width: Int = 9000 / c
        var grid: [XNode] = []
        for _ in 0..<c { grid.append(XNode(prefix + "gridCol", [prefix + "w": String(width)])) }
        var children: [XNode] = [tblPr, XNode(prefix + "tblGrid", [:], grid)]
        for ri in 0..<r {
            var rowCells: [XNode] = []
            for ci in 0..<c {
                let tcPr = XNode(prefix + "tcPr", [:], [XNode(prefix + "tcW", [prefix + "w": String(width), prefix + "type": "dxa"])])
                let p = XNode(prefix + "p")
                if ri < cells.count, ci < cells[ri].count, !cells[ri][ci].isEmpty {
                    p.children.append(XNode(prefix + "r", [:], textNodes(cells[ri][ci], prefix: prefix)))
                }
                rowCells.append(XNode(prefix + "tc", [:], [tcPr, p]))
            }
            children.append(XNode(prefix + "tr", [:], rowCells))
        }
        return XNode(prefix + "tbl", [:], children)
    }

    // MARK: Lists

    struct ListIDs {
        var bullet: String?
        var number: String?
    }

    /// Creates the bullet / decimal numbering definitions, only when a new or changed paragraph needs them.
    private func prepareNumbering(_ package: inout OfficePackage, main: String, prefix: String) throws -> ListIDs {
        var needBullet = false
        var needNumber = false
        for item in items {
            // A copy already has the list of its paragraph.
            let before = loaded[item.copyOf ?? item.id]
            let isNew: Bool = item.sourceIndex == nil && item.copyOf == nil
            let changed = isNew || ((dirty.contains(item.id) || item.copyOf != nil) && before?.listType != item.listType)
            if !changed { continue }
            if item.listType == .bullet { needBullet = true }
            if item.listType == .number { needNumber = true }
        }
        var ids = ListIDs()
        if !needBullet && !needNumber { return ids }

        let path = OfficePackage.resolve("numbering.xml", from: main)
        let numbering: XNode
        if let existing = package.tree(path) {
            numbering = existing
        } else {
            numbering = XNode("w:numbering", ["xmlns:w": Docx.wNS])
            _ = package.addRelationship(to: main, type: Docx.relBase + "numbering", target: "numbering.xml")
            package.addOverrideContentType(part: path,
                                           type: "application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml")
        }
        let np = numbering.prefix
        var highestAbstract = 899
        for node in numbering.all("abstractNum") {
            if let n = Int(node.attr("abstractNumId") ?? "") { highestAbstract = max(highestAbstract, n) }
        }
        var highestNum = 0
        for node in numbering.all("num") {
            if let n = Int(node.attr("numId") ?? "") { highestNum = max(highestNum, n) }
        }

        func add(format: String, text: String) -> String {
            highestAbstract += 1
            highestNum += 1
            let level = XNode(np + "lvl", [np + "ilvl": "0"], [
                XNode(np + "start", [np + "val": "1"]),
                XNode(np + "numFmt", [np + "val": format]),
                XNode(np + "lvlText", [np + "val": text]),
                XNode(np + "lvlJc", [np + "val": "left"]),
                XNode(np + "pPr", [:], [XNode(np + "ind", [np + "left": "720", np + "hanging": "360"])]),
            ])
            let abstract = XNode(np + "abstractNum", [np + "abstractNumId": String(highestAbstract)], [
                XNode(np + "multiLevelType", [np + "val": "hybridMultilevel"]),
                level,
            ])
            var abstractAt = 0
            for (i, child) in numbering.children.enumerated() where child.name == "abstractNum" || child.name == "numPicBullet" {
                abstractAt = i + 1
            }
            numbering.children.insert(abstract, at: abstractAt)
            let num = XNode(np + "num", [np + "numId": String(highestNum)], [
                XNode(np + "abstractNumId", [np + "val": String(highestAbstract)]),
            ])
            var numAt = abstractAt + 1
            for (i, child) in numbering.children.enumerated() where child.name == "num" || child.name == "abstractNum" {
                numAt = i + 1
            }
            numbering.children.insert(num, at: numAt)
            return String(highestNum)
        }

        if needBullet { ids.bullet = add(format: "bullet", text: "•") }
        if needNumber { ids.number = add(format: "decimal", text: "%1.") }
        package.set(path, tree: numbering)
        return ids
    }
}
