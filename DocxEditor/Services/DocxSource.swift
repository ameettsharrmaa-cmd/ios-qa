import Foundation

// Saving over a Word file must not redesign it. The reader remembers the XML every paragraph, run and table came
// from; `DocxSource.write` puts back that XML for everything the user didn't touch and changes only the rest.

/// Something carried along with a value that plays no part in comparing it.
struct Carried<Value>: Equatable {
    var value: Value?
    init(_ value: Value? = nil) { self.value = value }
    static func == (a: Carried, b: Carried) -> Bool { true }
}

/// The formatting of a run in the file, and how the app understood it.
final class RunFormat {
    /// weak: the source keeps its formats and paragraphs, not the other way round.
    weak var source: DocxSource?
    /// What the editor's text carries in place of this object: copying text archives its attributes.
    let key: String
    let properties: [XNode]
    let read: DocxRun
    init(source: DocxSource, properties: [XNode], read: DocxRun) {
        self.source = source
        self.properties = properties
        self.read = read
        key = "\(source.token)/f\(source.formats.count)"
        source.formats.append(self)
    }
}

final class ParagraphOrigin {
    weak var source: DocxSource?
    let key: String
    let id: Int
    let node: XNode
    /// Bookmarks and comment marks standing between the previous block and this one.
    let leading: [XNode]
    /// As the reader understood it.
    let read: DocxParagraph
    /// As it looks after a trip through the editor without any change. nil = always write it anew.
    /// Without its origin, which would keep itself alive.
    var untouched: DocxParagraph? {
        didSet { untouched?.origin.value = nil }
    }

    init(source: DocxSource, id: Int, node: XNode, leading: [XNode], read: DocxParagraph) {
        self.source = source
        self.id = id
        self.node = node
        self.leading = leading
        self.read = read
        untouched = read
        key = "\(source.token)/p\(id)"
        source.origins[id] = self
    }

    /// "1. " typed as ordinary text: the editor takes it for a list, the file doesn't.
    var hasTypedMarker: Bool { read.list == .off && (untouched?.list ?? .off) != .off }
}

final class TableOrigin: NSObject {
    let source: DocxSource
    let node: XNode
    let leading: [XNode]
    let rows: [(node: XNode, cells: [XNode])]
    var untouched: DocxTable? {
        didSet { untouched?.origin.value = nil }
    }

    init(source: DocxSource, node: XNode, leading: [XNode], rows: [(node: XNode, cells: [XNode])]) {
        self.source = source
        self.node = node
        self.leading = leading
        self.rows = rows
    }
}

final class ImageOrigin: NSObject {
    let source: DocxSource
    let node: XNode
    init(source: DocxSource, node: XNode) {
        self.source = source
        self.node = node
    }
}

/// The file a document was read from.
final class DocxSource {
    let entries: [String: Data]
    let documentPath: String
    let relationsPath: String
    let root: XNode
    /// Paragraphs that belong together: a comment or field that starts in one and ends in another.
    var groups: [String: Set<Int>] = [:]
    /// Bookmark ends and the like after the last block.
    var trailing: [XNode] = []
    private(set) lazy var noteKeys: Set<String> = DocxPageSetup.read(entries: entries)?.noteKeys ?? []
    fileprivate var formats: [RunFormat] = []
    fileprivate var origins: [Int: ParagraphOrigin] = [:]
    /// The empty paragraph at the end of the file. The editor's text has no character that could carry its origin.
    var emptyEnd: ParagraphOrigin?

    let token = UUID().uuidString
    private struct Weak { weak var source: DocxSource? }
    private static var open: [String: Weak] = [:]
    private static let lock = NSLock() // the library reads summaries in the background

    private static func find(_ key: Any?) -> (source: DocxSource, id: Substring)? {
        guard let key = key as? String, let slash = key.firstIndex(of: "/") else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return open[String(key[..<slash])]?.source.map { ($0, key[key.index(after: slash)...]) }
    }

    /// The format and origin the editor's text refers to. nil = none, or its document is closed.
    static func format(_ key: Any?) -> RunFormat? {
        guard let (source, id) = find(key), id.hasPrefix("f"), let i = Int(id.dropFirst()), source.formats.indices.contains(i) else { return nil }
        return source.formats[i]
    }

    static func origin(_ key: Any?) -> ParagraphOrigin? {
        guard let (source, id) = find(key), id.hasPrefix("p"), let i = Int(id.dropFirst()) else { return nil }
        return source.origins[i]
    }

    deinit {
        Self.lock.lock()
        Self.open[token] = nil
        Self.lock.unlock()
    }

    /// nil = an unusual file (other prefixes, strict format): it is written the simple way instead.
    init?(entries: [String: Data], documentPath: String, relationsPath: String, root: XNode) {
        guard root.qualifiedName == "w:document", root.qualifiedAttrs["xmlns:w"] == DocxWriter.mainNS,
              root.qualifiedAttrs["xmlns:r"] ?? DocxWriter.relNS == DocxWriter.relNS,
              root.child("body")?.qualifiedName == "w:body" else { return nil }
        self.entries = entries
        self.documentPath = documentPath
        self.relationsPath = relationsPath
        self.root = root
        Self.lock.lock()
        Self.open[token] = Weak(source: self)
        Self.lock.unlock()
    }

    /// Tells the paragraphs how they look when nothing was changed. `model` went through the editor's text once.
    static func remember(_ model: DocxModel) {
        var seen: Set<Int> = []
        for paragraph in model.allParagraphs {
            guard let origin = paragraph.origin.value else { continue }
            origin.untouched = seen.insert(origin.id).inserted ? paragraph : nil
        }
        for table in model.tables { table.origin.value?.untouched = table }
    }

    /// The file `model` came from, if any.
    static func of(_ model: DocxModel) -> DocxSource? {
        if let source = model.source.value { return source }
        for block in model.blocks {
            switch block {
            case .paragraph(let p): if let source = p.origin.value?.source { return source }
            case .table(let t): if let source = t.origin.value?.source { return source }
            }
        }
        return nil
    }

    func write(_ model: DocxModel, date: Date = Date()) -> Data {
        let model = withEmptyEnd(model)
        var writer = SourceWriter(source: self, model: model)
        return writer.write(model, date: date)
    }

    /// Puts the empty paragraph at the end of the file back, also the one Word wants after a last table.
    private func withEmptyEnd(_ model: DocxModel) -> DocxModel {
        guard let end = emptyEnd, let last = model.blocks.last,
              !model.allParagraphs.contains(where: { $0.origin.value === end }) else { return model }
        var paragraph = end.untouched ?? end.read
        paragraph.origin.value = end
        var model = model
        // Text typed below the end: the empty paragraph is now in the middle, right under the last block of the file.
        let lastOwned = model.blocks.lastIndex { block in
            switch block {
            case .paragraph(let p): return p.origin.value != nil
            case .table(let t): return t.origin.value != nil
            }
        }
        if let lastOwned, lastOwned + 1 < model.blocks.count - 1,
           case .paragraph(let p) = model.blocks[lastOwned + 1], p.origin.value == nil, p.inlines.isEmpty, p.list == .off {
            model.blocks[lastOwned + 1] = .paragraph(paragraph)
            return model
        }
        switch last {
        case .table: model.blocks.append(.paragraph(paragraph))
        case .paragraph(let p):
            guard p.origin.value == nil, p.inlines.isEmpty, p.list == .off else { return model }
            model.blocks[model.blocks.count - 1] = .paragraph(paragraph)
        }
        return model
    }
}

private struct SourceWriter {
    let source: DocxSource
    var parts = DocxWriter.Parts()
    /// Paragraphs that go back exactly as they were.
    var clean: Set<Int> = []
    var written: Set<Int> = []
    /// The paragraph above, whose formatting a new paragraph takes over.
    var previous: ParagraphOrigin?
    let relations: XNode
    let numbering: XNode?
    let numberingPath: String
    var newRelations: [XNode] = []
    var newLists: [(id: Int, bullet: Bool, start: Int)] = []
    var openList: (id: Int, kind: DocxListKind)?
    let firstNewList: Int
    var headingIds: [Int: String]
    let stylesPath: String
    /// nil = the file has none.
    let styles: XNode?
    var newStyles: [XNode] = []
    var linkId = "rIdAppLink"

    init(source: DocxSource, model: DocxModel) {
        self.source = source
        let relations = source.entries[source.relationsPath].flatMap { XMLTree.parse($0) }
            ?? XNode("Relationships", ["xmlns": "http://schemas.openxmlformats.org/package/2006/relationships"])
        self.relations = relations
        let folder = (source.documentPath as NSString).deletingLastPathComponent
        func part(_ type: String) -> String? {
            relations.children.first { ($0.attrs["Type"] ?? "").hasSuffix("/" + type) }?.attrs["Target"]
                .map { DocxReader.resolve(base: folder, target: $0) }
        }
        let numberingPath = part("numbering") ?? (folder.isEmpty ? "numbering.xml" : folder + "/numbering.xml")
        self.numberingPath = numberingPath
        let numbering = source.entries[numberingPath].flatMap { XMLTree.parse($0) }
        self.numbering = numbering
        firstNewList = (numbering?.all("num").compactMap { $0.attrs["numId"].flatMap { Int($0) } }.max() ?? 0) + 1
        var ids: [Int: String] = [:]
        stylesPath = part("styles") ?? (folder.isEmpty ? "styles.xml" : folder + "/styles.xml")
        let styles = source.entries[stylesPath].flatMap { XMLTree.parse($0) }
        self.styles = styles
        for style in styles?.all("style") ?? [] {
            let name = (style.child("name")?.attrs["val"] ?? "").lowercased()
            for level in 1...3 where name == "heading \(level)" { ids[level] = style.attrs["styleId"] }
        }
        headingIds = ids

        while source.entries.keys.contains(where: { $0.contains("media/" + parts.mediaName) }) { parts.mediaName += "n" }
        // Pictures and links added in an earlier session are in the file already.
        let taken = relations.children.compactMap { $0.attrs["Id"] }
        while taken.contains(where: { $0.hasPrefix(parts.pictureId) }) { parts.pictureId += "n" }
        while taken.contains(where: { $0.hasPrefix(linkId) }) { linkId += "n" }

        // What is unchanged…
        var count: [Int: Int] = [:]
        let paragraphs = model.allParagraphs
        for p in paragraphs { if let o = p.origin.value, o.source === source { count[o.id, default: 0] += 1 } }
        for p in paragraphs {
            guard let o = p.origin.value, o.source === source, count[o.id] == 1, p == o.untouched else { continue }
            if o.hasTypedMarker, p.marker.value != o.untouched?.marker.value { continue }
            clean.insert(o.id)
        }
        // …and not tied to something that did change.
        var again = true
        while again {
            again = false
            for members in source.groups.values where !members.isSubset(of: clean) && !members.isDisjoint(with: clean) {
                clean.subtract(members)
                again = true
            }
        }
        parts.noteKeys = source.noteKeys
        for p in paragraphs {
            if isClean(p) {
                for case .note(let note) in p.inlines { parts.noteKeys.remove(note.key) }
            } else {
                for run in p.runs where !run.text.isEmpty {
                    for id in run.comments where source.noteKeys.contains("comment/" + id) { parts.commentRuns[id, default: 0] += 1 }
                }
            }
        }
    }

    private func isClean(_ p: DocxParagraph) -> Bool {
        guard let origin = p.origin.value, origin.source === source else { return false }
        return clean.contains(origin.id)
    }

    // MARK: Package

    mutating func write(_ model: DocxModel, date: Date) -> Data {
        var body = ""
        var lastWasTable = false
        var sections: Set<Int> = []
        for (i, block) in model.blocks.enumerated() {
            switch block {
            case .paragraph(let p):
                // A section ends with the last piece of the paragraph that ended it.
                var endsSection = false
                if let id = p.origin.value?.id, !sections.contains(id) {
                    var next: DocxParagraph?
                    if i + 1 < model.blocks.count, case .paragraph(let q) = model.blocks[i + 1] { next = q }
                    endsSection = next?.origin.value !== p.origin.value
                    if endsSection { sections.insert(id) }
                }
                body += paragraph(p, endsSection: endsSection)
                lastWasTable = false
            case .table(let t) where !t.rows.isEmpty:
                body += table(t)
                lastWasTable = true
            case .table: break
            }
        }
        if model.blocks.isEmpty || lastWasTable { body += "<w:p/>" } // Word wants a paragraph after a table
        for node in source.trailing { body += node.xml }
        if let section = source.root.child("body")?.children.last(where: { $0.name == "sectPr" }) { body += section.xml }

        let root = source.root.copy()
        for (prefix, address) in [("r", DocxWriter.relNS),
                                  ("wp", "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"),
                                  ("a", "http://schemas.openxmlformats.org/drawingml/2006/main"),
                                  ("pic", "http://schemas.openxmlformats.org/drawingml/2006/picture")]
        where root.qualifiedAttrs["xmlns:" + prefix] == nil { root.qualifiedAttrs["xmlns:" + prefix] = address }
        var document = DocxWriter.header + root.openTag
        for child in root.children where child.name != "body" { document += child.xml }
        document += "<w:body>" + Self.withoutHalfBookmarks(body) + "</w:body></w:document>"

        var files = source.entries
        files[source.documentPath] = Data(document.utf8)
        addMediaAndLists(to: &files)
        var zip = ZipWriter(date: date)
        // Word expects the content types first.
        for path in files.keys.sorted(by: { ($0 != "[Content_Types].xml" ? 1 : 0, $0) < ($1 != "[Content_Types].xml" ? 1 : 0, $1) })
        where !path.hasSuffix("/") {
            let packs = path.hasSuffix(".xml") || path.hasSuffix(".rels")
            zip.add(path, files[path] ?? Data(), method: packs ? .deflated : .stored)
        }
        return zip.finish()
    }

    private mutating func addMediaAndLists(to files: inout [String: Data]) {
        let folder = (source.documentPath as NSString).deletingLastPathComponent
        let base = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
        guard let types = files["[Content_Types].xml"].flatMap({ XMLTree.parse($0) }) else { return }
        for m in parts.media {
            files[folder.isEmpty ? m.path : folder + "/" + m.path] = m.data
            newRelations.append(relations.sibling("Relationship", ["Id": m.rid, "Type": base + "image", "Target": m.path]))
            let ext = (m.path as NSString).pathExtension
            if !types.all("Default").contains(where: { $0.attrs["Extension"]?.lowercased() == ext }) {
                types.children.insert(types.sibling("Default", ["Extension": ext, "ContentType": "image/" + ext]), at: 0)
            }
        }
        if !newLists.isEmpty {
            let root = numbering?.copy() ?? XNode("w:numbering", ["xmlns:w": DocxWriter.mainNS])
            let abstracts = root.all("abstractNum")
            let next = (abstracts.compactMap { $0.attrs["abstractNumId"].flatMap { Int($0) } }.max() ?? -1) + 1
            let simple = XMLTree.parse(Data(DocxWriter.numberingXML([]).utf8))
            var added: [XNode] = []
            for (i, definition) in (simple?.all("abstractNum") ?? []).enumerated() {
                definition.qualifiedAttrs["w:abstractNumId"] = String(next + i)
                added.append(definition)
            }
            // Definitions come before the lists that use them.
            let place = root.children.lastIndex { $0.name == "abstractNum" }.map { $0 + 1 }
                ?? root.children.firstIndex { $0.name == "num" } ?? root.children.count
            root.children.insert(contentsOf: added, at: place)
            let lists = newLists.map { list -> XNode in
                let num = XNode("w:num", ["w:numId": String(list.id)])
                num.children.append(XNode("w:abstractNumId", ["w:val": String(next + (list.bullet ? 0 : 1))]))
                if !list.bullet {
                    let override = XNode("w:lvlOverride", ["w:ilvl": "0"])
                    override.children = [XNode("w:startOverride", ["w:val": String(list.start)])]
                    num.children.append(override)
                }
                return num
            }
            let end = root.children.lastIndex { $0.name == "num" || $0.name == "abstractNum" }.map { $0 + 1 } ?? root.children.count
            root.children.insert(contentsOf: lists, at: end)
            files[numberingPath] = Data((DocxWriter.header + root.xml).utf8)
            if numbering == nil {
                newRelations.append(relations.sibling("Relationship", ["Id": "rIdAppNumbering", "Type": base + "numbering", "Target": "numbering.xml"]))
                types.children.append(types.sibling("Override", [
                    "PartName": "/" + numberingPath,
                    "ContentType": "application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"]))
            }
        }
        if !newStyles.isEmpty {
            let root = styles?.copy() ?? XNode("w:styles", ["xmlns:w": DocxWriter.mainNS])
            root.children += newStyles
            files[stylesPath] = Data((DocxWriter.header + root.xml).utf8)
            if styles == nil {
                newRelations.append(relations.sibling("Relationship", ["Id": "rIdAppStyles", "Type": base + "styles", "Target": "styles.xml"]))
                types.children.append(types.sibling("Override", [
                    "PartName": "/" + stylesPath,
                    "ContentType": "application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"]))
            }
        }
        files["[Content_Types].xml"] = Data((DocxWriter.header + types.xml).utf8)
        if !newRelations.isEmpty {
            let all = relations.copy()
            all.children += newRelations
            files[source.relationsPath] = Data((DocxWriter.header + all.xml).utf8)
        }
    }

    /// Deleting a paragraph can leave one end of a bookmark behind: that goes too.
    private static func withoutHalfBookmarks(_ xml: String) -> String {
        func marks(_ name: String) -> [(range: Range<String.Index>, id: Substring)] {
            var found: [(range: Range<String.Index>, id: Substring)] = []
            var from = xml.startIndex
            while let start = xml.range(of: "<w:" + name + " ", range: from..<xml.endIndex),
                  let end = xml.range(of: "/>", range: start.upperBound..<xml.endIndex) {
                let tag = xml[start.lowerBound..<end.upperBound]
                from = end.upperBound
                guard let id = tag.range(of: "w:id=\""), let quote = tag[id.upperBound...].firstIndex(of: "\"") else { continue }
                found.append((start.lowerBound..<end.upperBound, tag[id.upperBound..<quote]))
            }
            return found
        }
        let starts = marks("bookmarkStart"), ends = marks("bookmarkEnd")
        let startIds = Set(starts.map(\.id)), endIds = Set(ends.map(\.id))
        guard startIds != endIds else { return xml }
        let halves = (starts.filter { !endIds.contains($0.id) } + ends.filter { !startIds.contains($0.id) }).map(\.range)
        var out = ""
        var at = xml.startIndex
        for half in halves.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            out += xml[at..<half.lowerBound]
            at = half.upperBound
        }
        return out + xml[at...]
    }

    // MARK: Paragraphs

    /// The file's style for a heading. A file that never had one gets the app's.
    private mutating func headingStyle(_ level: Int) -> String? {
        let level = min(level, 3)
        if let id = headingIds[level] { return id }
        guard styles == nil || styles?.qualifiedName == "w:styles",
              let style = XMLTree.parse(Data(DocxWriter.stylesXML.utf8))?.all("style")
                  .first(where: { $0.attrs["styleId"] == "Heading\(level)" }) else { return nil }
        let taken = Set(styles?.all("style").compactMap { $0.attrs["styleId"] } ?? [])
        var id = "Heading\(level)"
        while taken.contains(id) { id += "App" }
        style.qualifiedAttrs["w:styleId"] = id
        let body = styles?.all("style").first { $0.attrs["type"] == "paragraph" && ["1", "true", "on"].contains($0.attrs["default"] ?? "") }?.attrs["styleId"]
        style.children = style.children.compactMap { node in
            guard node.name == "basedOn" || node.name == "next" else { return node }
            return body.map { XNode(node.qualifiedName, ["w:val": $0]) }
        }
        newStyles.append(style)
        headingIds[level] = id
        return id
    }

    private mutating func paragraph(_ p: DocxParagraph, endsSection: Bool = false) -> String {
        let own = p.origin.value.flatMap { $0.source === source ? $0 : nil }
        if let own, clean.contains(own.id) {
            previous = own
            openList = nil
            written.insert(own.id)
            return own.leading.map(\.xml).joined() + own.node.xml
        }
        // The second half of a split paragraph is formatted like the first, but isn't it.
        let first = own.map { written.insert($0.id).inserted } ?? false
        let model = own ?? previous
        if own != nil { previous = own }

        var out = ""
        var ends = ""
        if first, let own {
            for node in own.leading + own.node.children where node.name.hasPrefix("bookmark") {
                if node.name == "bookmarkStart" { out += node.xml } else { ends += node.xml }
            }
        }
        let shape = model?.untouched ?? model?.read ?? DocxParagraph()
        let restyled = p.heading != shape.heading
        out = "<w:p>" + paragraphProperties(p, model: model, shape: shape, endsSection: own != nil && endsSection, restyled: restyled) + out
        out += runs(p, own: own, model: model, restyled: restyled)
        return out + ends + "</w:p>"
    }

    private mutating func paragraphProperties(_ p: DocxParagraph, model: ParagraphOrigin?, shape: DocxParagraph,
                                              endsSection: Bool, restyled: Bool) -> String {
        var list = model?.node.child("pPr")?.children.filter { $0.name != "pPrChange" && (endsSection || $0.name != "sectPr") } ?? []
        func set(_ name: String, _ node: XNode?) {
            list.removeAll { $0.name == name }
            if let node { list.append(node) }
        }
        if restyled {
            set("outlineLvl", nil)
            set("rPr", nil)
            set("pStyle", p.heading > 0 ? headingStyle(p.heading).map { XNode("w:pStyle", ["w:val": $0]) } : nil)
        }
        if p.alignment != shape.alignment {
            let value = p.alignment == .justify ? "both" : p.alignment.rawValue
            set("jc", XNode("w:jc", ["w:val": value]))
        }
        if p.list == shape.list {
            openList = nil
        } else {
            set("ind", nil)
            let id: Int
            switch p.list {
            case .off:
                openList = nil
                id = 0 // "no list", also when the style would make it one
            case .bullet, .numbered:
                if let open = openList, open.kind == p.list {
                    id = open.id
                } else {
                    id = firstNewList + newLists.count
                    newLists.append((id: id, bullet: p.list == .bullet, start: p.listStart ?? 1))
                    openList = (id, p.list)
                }
            }
            let number = XNode("w:numPr", [:])
            number.children = [XNode("w:ilvl", ["w:val": "0"]), XNode("w:numId", ["w:val": String(id)])]
            set("numPr", number)
        }
        return list.isEmpty ? "" : "<w:pPr>" + Self.sorted(list, Self.paragraphOrder).map(\.xml).joined() + "</w:pPr>"
    }

    private mutating func runs(_ p: DocxParagraph, own: ParagraphOrigin?, model: ParagraphOrigin?, restyled: Bool) -> String {
        let source = source
        func known(_ run: DocxRun) -> RunFormat? { run.format.value.flatMap { $0.source === source ? $0 : nil } }
        // Text without a format of its own looks like the text before it.
        var format = p.runs.compactMap(known).first ?? model?.read.runs.compactMap(known).first
        var inlines = p.inlines
        if let own, own.hasTypedMarker, p.list == own.untouched?.list, let marker = p.marker.value {
            var run = p.runs.first ?? DocxRun(text: "")
            run.text = marker
            run.comments = []
            inlines.insert(.run(run), at: 0)
        }
        // Page and column breaks look like line breaks in the editor.
        var breaks: [XNode] = []
        if let own { own.node.visit { if $0.name == "br" || $0.name == "cr" { breaks.append($0) } } }
        let lines = p.text.unicodeScalars.filter { $0 == "\u{2028}" || $0 == "\n" }.count
        if breaks.count != lines { breaks = [] }

        var s = ""
        for inline in inlines {
            switch inline {
            case .image(let image):
                if let origin = image.origin.value, origin.source === source {
                    s += "<w:r>" + origin.node.xml + "</w:r>"
                } else {
                    s += DocxWriter.imageXML(image, parts: &parts)
                }
            case .note(let note):
                s += DocxWriter.noteXML(note, parts: &parts)
            case .run(let run):
                guard !run.text.isEmpty else { continue }
                format = known(run) ?? format
                let comments = DocxWriter.openComments(run, parts: &parts, into: &s)
                let properties = runProperties(run, format: format, heading: p.heading, restyled: restyled)
                let content = "<w:r>" + (properties.isEmpty ? "" : "<w:rPr>" + properties + "</w:rPr>")
                    + DocxWriter.textXML(run.text, breaks: &breaks) + "</w:r>"
                if let link = run.link, !link.isEmpty {
                    s += "<w:hyperlink r:id=\"\(DocxWriter.escape(relation(for: link)))\" w:history=\"1\">\(content)</w:hyperlink>"
                } else {
                    s += content
                }
                DocxWriter.closeComments(comments, parts: &parts, into: &s)
            }
        }
        return s
    }

    /// The run's own properties, with only what the user changed replaced.
    private func runProperties(_ run: DocxRun, format: RunFormat?, heading: Int, restyled: Bool) -> String {
        var list = format?.properties ?? []
        var was = format?.read ?? DocxRun(text: "")
        func set(_ names: [String], _ value: String?) {
            list.removeAll { names.contains($0.name) }
            if let value { list += names.map { XNode("w:" + $0, ["w:val": value]) } }
        }
        if restyled {
            // The new paragraph style decides, apart from what was set by hand since.
            for names in [["b", "bCs"], ["sz", "szCs"], ["color"], ["rFonts"]] { set(names, nil) }
            was.bold = false
            was.size = nil
            was.color = nil
        }
        if was.link != nil && run.link == nil { set(["rStyle"], nil) }
        if run.bold != was.bold { set(["b", "bCs"], run.bold ? "1" : "0") }
        if run.italic != was.italic { set(["i", "iCs"], run.italic ? "1" : "0") }
        if run.strike != was.strike { set(["strike"], run.strike ? "1" : "0") }
        if run.underline != was.underline { set(["u"], run.underline ? "single" : "none") }
        if run.color != was.color { set(["color"], run.color ?? "auto") }
        let standard = heading > 0 ? DocxMetrics.headingSize(heading) : DocxMetrics.bodySize
        // The editor works in half points, so a tiny difference is only rounding.
        if abs((run.size ?? standard) - (was.size ?? standard)) > 0.3 {
            set(["sz", "szCs"], String(max(2, Int(((run.size ?? standard) * 2).rounded()))))
        }
        if run.highlight != was.highlight {
            set(["highlight"], nil)
            set(["shd"], nil)
            if let color = run.highlight {
                if let name = DocxMetrics.highlightName(forHex: color) {
                    set(["highlight"], name)
                } else {
                    list.append(XNode("w:shd", ["w:val": "clear", "w:color": "auto", "w:fill": color]))
                }
            }
        }
        return Self.sorted(list, Self.runOrder).map(\.xml).joined()
    }

    private mutating func relation(for link: String) -> String {
        for r in relations.children + newRelations where r.qualifiedAttrs["Target"] == link && r.qualifiedAttrs["TargetMode"] == "External" {
            if let id = r.qualifiedAttrs["Id"], (r.qualifiedAttrs["Type"] ?? "").hasSuffix("/hyperlink") { return id }
        }
        let id = "\(linkId)\(newRelations.count + 1)"
        newRelations.append(relations.sibling("Relationship", [
            "Id": id, "Type": DocxWriter.relNS + "/hyperlink", "Target": link, "TargetMode": "External"]))
        return id
    }

    // MARK: Tables

    private mutating func table(_ t: DocxTable) -> String {
        openList = nil
        defer { openList = nil }
        guard let origin = t.origin.value, origin.source === source, let untouched = origin.untouched,
              t.cells.count >= origin.rows.count else {
            var copy = self // the closure can't change self directly
            let xml = DocxWriter.tableXML(t) { cell in
                copy.openList = nil
                return cell.paragraphs.map { copy.paragraph($0) }.joined()
            }
            self = copy
            return xml
        }
        let same = t == untouched && t.cells.allSatisfy { $0.allSatisfy { $0.paragraphs.allSatisfy { isClean($0) } } }
        if same { return origin.leading.map(\.xml).joined() + origin.node.xml }

        var s = origin.leading.filter { $0.name.hasPrefix("bookmark") }.map(\.xml).joined() + "<w:tbl>"
        for node in origin.node.children where node.name == "tblPr" || node.name == "tblGrid" { s += node.xml }
        for (r, row) in t.cells.enumerated() {
            let isNew = r >= origin.rows.count
            guard let from = isNew ? origin.rows.last : origin.rows[r] else { continue }
            s += "<w:tr>"
            for node in from.node.children where node.name == "tblPrEx" || (node.name == "trPr" && !isNew) { s += node.xml }
            for (c, cell) in row.enumerated() {
                let node = c < from.cells.count ? from.cells[c] : nil
                if !isNew, let node, r < untouched.cells.count, c < untouched.cells[r].count, untouched.cells[r][c] == cell,
                   !cell.paragraphs.isEmpty, cell.paragraphs.allSatisfy({ isClean($0) }) {
                    s += node.xml
                    continue
                }
                s += "<w:tc>"
                if let properties = node?.child("tcPr")?.copy() {
                    if isNew { properties.children.removeAll { $0.name == "vMerge" } }
                    s += properties.xml
                }
                openList = nil
                // A new cell is formatted like the one above it.
                if isNew { previous = r > 0 && c < t.cells[r - 1].count ? t.cells[r - 1][c].paragraphs.last?.origin.value ?? previous : previous }
                for p in cell.paragraphs { s += paragraph(p) }
                if cell.paragraphs.isEmpty { s += "<w:p/>" }
                s += "</w:tc>"
            }
            s += "</w:tr>"
        }
        return s + "</w:tbl>"
    }

    // MARK: Order

    /// Word insists on the order of properties.
    private static func sorted(_ nodes: [XNode], _ order: [String]) -> [XNode] {
        nodes.enumerated().sorted { a, b in
            (order.firstIndex(of: a.element.name) ?? order.count, a.offset) < (order.firstIndex(of: b.element.name) ?? order.count, b.offset)
        }.map(\.element)
    }

    private static let paragraphOrder = [
        "pStyle", "keepNext", "keepLines", "pageBreakBefore", "framePr", "widowControl", "numPr", "suppressLineNumbers", "pBdr", "shd",
        "tabs", "suppressAutoHyphens", "kinsoku", "wordWrap", "overflowPunct", "topLinePunct", "autoSpaceDE", "autoSpaceDN", "bidi",
        "adjustRightInd", "snapToGrid", "spacing", "ind", "contextualSpacing", "mirrorIndents", "suppressOverlap", "jc", "textDirection",
        "textAlignment", "textboxTightWrap", "outlineLvl", "divId", "cnfStyle", "rPr", "sectPr"]
    private static let runOrder = [
        "rStyle", "rFonts", "b", "bCs", "i", "iCs", "caps", "smallCaps", "strike", "dstrike", "outline", "shadow", "emboss", "imprint",
        "noProof", "snapToGrid", "vanish", "webHidden", "color", "spacing", "w", "kern", "position", "sz", "szCs", "highlight", "u",
        "effect", "bdr", "shd", "fitText", "vertAlign", "rtl", "cs", "em", "lang", "eastAsianLayout", "specVanish", "oMath"]
}
