import Foundation

enum PptxError: LocalizedError {
    case noSlides

    var errorDescription: String? { "The presentation has no slides that can be read." }
}

/// Knowledge shared by the .pptx reader and editor.
enum Pptx {
    static let mime = "application/vnd.openxmlformats-officedocument.presentationml.presentation"

    static func presentationPart(_ package: OfficePackage) -> String {
        if let root = package.tree("_rels/.rels") {
            for rel in root.all("Relationship") {
                let type: String = rel.attr("Type") ?? ""
                if type.hasSuffix("/officeDocument"), let target = rel.attr("Target") {
                    return OfficePackage.resolve(target, from: "")
                }
            }
        }
        return "ppt/presentation.xml"
    }

    /// The slide parts in the order of the show.
    static func slidePaths(_ package: OfficePackage) -> [String] {
        let part = presentationPart(package)
        var out: [String] = []
        if let root = package.tree(part) {
            let rels = package.relationships(of: part)
            for slide in root.child("sldIdLst")?.all("sldId") ?? [] {
                if let id = slide.attr("id", qualifiedPrefix: "r"), let path = rels[id], package.has(path) { out.append(path) }
            }
        }
        if !out.isEmpty { return out }
        // No readable list: fall back to the slide files by number.
        let found = package.order.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
        return found.sorted { number(in: $0) < number(in: $1) }
    }

    /// Height / width of the slides; 3 : 4 when the file does not say.
    static func slideAspect(_ data: Data) -> CGFloat {
        guard let package = try? OfficePackage(data: data) else { return 0.75 }
        guard let size = package.tree(presentationPart(package))?.child("sldSz") else { return 0.75 }
        let width: Double = Double(size.attr("cx") ?? "") ?? 0
        let height: Double = Double(size.attr("cy") ?? "") ?? 0
        return width > 0 && height > 0 ? CGFloat(height / width) : 0.75
    }

    private static func number(in path: String) -> Int {
        Int(path.filter { $0.isNumber }) ?? 0
    }

    /// The text shapes of a slide: the shapes directly in its shape tree.
    static func textShapes(_ slide: XNode) -> [XNode] {
        slide.child("cSld")?.child("spTree")?.all("sp") ?? []
    }

    static func text(ofParagraph p: XNode) -> String {
        var s = ""
        for child in p.children {
            switch child.name {
            case "r", "fld": s += child.child("t")?.text ?? ""
            case "br": s += "\n"
            default: break
            }
        }
        return s
    }

    static func text(ofShape shape: XNode) -> String {
        guard let body = shape.child("txBody") else { return "" }
        return body.all("p").map { text(ofParagraph: $0) }.joined(separator: "\n")
    }
}

extension XNode {
    /// The attribute with this exact prefix ("r:id"), needed where an element has both "id" and "r:id".
    func attr(_ local: String, qualifiedPrefix: String) -> String? {
        if let value = qualifiedAttrs[qualifiedPrefix + ":" + local] { return value }
        for (key, value) in qualifiedAttrs where key.contains(":") && XNode.localName(key) == local { return value }
        return nil
    }
}

/// Reads the text of each slide (title + body). Not a picture of the slide: the slide show does that.
enum PptxReader {
    static func read(_ data: Data) throws -> SlidesContent {
        let package = try OfficePackage(data: data)
        let paths = Pptx.slidePaths(package)
        var slides: [SlideContent] = []
        for (index, path) in paths.enumerated() {
            guard let root = package.tree(path) else { continue }
            var title = ""
            var body: [String] = []
            // The first non-empty text shape is the title (title placeholders come first in nearly all decks).
            for shape in Pptx.textShapes(root) {
                let text = Pptx.text(ofShape: shape).trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                if title.isEmpty { title = text } else { body.append(text) }
            }
            slides.append(SlideContent(index: index, title: title.isEmpty ? "Slide \(index + 1)" : title, body: body))
        }
        if paths.isEmpty { throw PptxError.noSlides }
        return SlidesContent(slides: slides)
    }

    static func plainText(_ content: SlidesContent) -> String {
        content.slides.map { slide -> String in
            (slide.title + "\n" + slide.body.joined(separator: "\n")).trimmingCharacters(in: .whitespacesAndNewlines)
        }.joined(separator: "\n\n")
    }
}

/// Light PPTX text editor: edits the text of existing text shapes in place.
/// Only shapes the user edited are touched. The new text goes into the first run of the first paragraph
/// (keeping that run's formatting); the other runs are emptied.
final class PptxEditor {
    struct EditableText: Identifiable, Equatable {
        /// "slideKey:shapeIndex"
        let id: String
        /// The key of the slide: its place when the file was opened, or a new number for an added slide.
        /// It stays the same when slides are moved.
        let slide: Int
        /// Index among the text shapes of that slide.
        let shape: Int
        var text: String
        var originalText = ""
    }

    struct SaveResult {
        let bytes: Data
        let wroteToOriginal: Bool
    }

    enum EditorError: LocalizedError {
        case notLoaded
        var errorDescription: String? { "load() before save()" }
    }

    private(set) var sourceURL: URL?
    /// The file with the added, deleted and moved slides, but without the typed texts.
    private var package: OfficePackage?
    /// The slides in their order: a key that never changes, and the part that holds the slide.
    private var slides: [(key: Int, path: String)] = []
    private var nextKey = 0
    /// False for a file without a readable list of slides: its texts can be edited, its slides not moved.
    private(set) var canArrange = false
    private var items: [EditableText] = []
    private var dirty: Set<String> = []

    var slideKeys: [Int] { slides.map { $0.key } }

    @discardableResult
    func load(url: URL) throws -> [EditableText] {
        try load(data: Data(contentsOf: url), url: url)
    }

    @discardableResult
    func load(data: Data, url: URL? = nil) throws -> [EditableText] {
        let opened = try OfficePackage(data: data)
        var list: [EditableText] = []
        var found: [(key: Int, path: String)] = []
        for (si, path) in Pptx.slidePaths(opened).enumerated() {
            found.append((key: si, path: path))
            list.append(contentsOf: PptxEditor.texts(of: path, key: si, in: opened))
        }
        sourceURL = url
        package = opened
        slides = found
        nextKey = found.count
        canArrange = PptxArranger.canArrange(opened)
        dirty = []
        items = list
        return list
    }

    private static func texts(of path: String, key: Int, in package: OfficePackage) -> [EditableText] {
        guard let root = package.tree(path) else { return [] }
        var list: [EditableText] = []
        for (index, shape) in Pptx.textShapes(root).enumerated() {
            let text = Pptx.text(ofShape: shape)
            list.append(EditableText(id: "\(key):\(index)", slide: key, shape: index, text: text, originalText: text))
        }
        return list
    }

    func current() -> [EditableText] { items }

    // MARK: Whole slides

    private func position(of key: Int) -> Int? {
        slides.firstIndex { $0.key == key }
    }

    /// Adds an empty slide after the last one. Returns its key.
    @discardableResult
    func addSlide() -> Int? {
        guard canArrange, var changed = package, !slides.isEmpty else { return nil }
        guard let path = PptxArranger.add(&changed, after: slides.count - 1) else { return nil }
        package = changed
        let key = nextKey
        nextKey += 1
        slides.append((key: key, path: path))
        items.append(contentsOf: PptxEditor.texts(of: path, key: key, in: changed))
        return key
    }

    /// Puts a copy of a slide after it, with the texts as they are typed now. Returns the key of the copy.
    @discardableResult
    func duplicateSlide(_ key: Int) -> Int? {
        guard canArrange, var changed = package, let at = position(of: key) else { return nil }
        guard let path = PptxArranger.duplicate(&changed, at: at) else { return nil }
        package = changed
        let newKey = nextKey
        nextKey += 1
        slides.insert((key: newKey, path: path), at: at + 1)
        var copies = PptxEditor.texts(of: path, key: newKey, in: changed)
        for i in copies.indices {
            guard let source = items.first(where: { $0.slide == key && $0.shape == copies[i].shape }) else { continue }
            copies[i].text = source.text
            if copies[i].text != copies[i].originalText { dirty.insert(copies[i].id) }
        }
        items.append(contentsOf: copies)
        sortItems()
        return newKey
    }

    /// Deletes a slide. The last slide of a presentation stays.
    @discardableResult
    func deleteSlide(_ key: Int) -> Bool {
        guard canArrange, var changed = package, let at = position(of: key) else { return false }
        guard PptxArranger.delete(&changed, at: at) else { return false }
        package = changed
        slides.remove(at: at)
        for item in items where item.slide == key { dirty.remove(item.id) }
        items.removeAll { $0.slide == key }
        return true
    }

    /// Moves a slide one place up or down.
    @discardableResult
    func moveSlide(_ key: Int, up: Bool) -> Bool {
        guard canArrange, var changed = package, let at = position(of: key) else { return false }
        let first: Int = up ? at - 1 : at
        guard first >= 0, first + 1 < slides.count, PptxArranger.swapWithNext(&changed, at: first) else { return false }
        package = changed
        slides.swapAt(first, first + 1)
        sortItems()
        return true
    }

    /// The texts in the order of the slides.
    private func sortItems() {
        var sorted: [EditableText] = []
        for slide in slides {
            sorted.append(contentsOf: items.filter { $0.slide == slide.key })
        }
        items = sorted
    }

    func update(_ item: EditableText) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i] = item
        if item.text != item.originalText { dirty.insert(item.id) } else { dirty.remove(item.id) }
    }

    func save(asCopy: Bool) throws -> SaveResult {
        guard var output = package else { throw EditorError.notLoaded }
        var bySlide: [Int: [EditableText]] = [:]
        for item in items where dirty.contains(item.id) { bySlide[item.slide, default: []].append(item) }
        for slide in slides {
            guard let edits = bySlide[slide.key], let root = output.tree(slide.path) else { continue }
            let shapes = Pptx.textShapes(root)
            for edit in edits where edit.shape >= 0 && edit.shape < shapes.count {
                PptxEditor.applyInPlace(shapes[edit.shape], edit.text)
            }
            output.set(slide.path, tree: root)
        }
        let bytes = output.data()
        var wrote = false
        if !asCopy, let url = sourceURL {
            do {
                try bytes.write(to: url, options: .atomic)
                wrote = true
            } catch {
                wrote = false
            }
        }
        return SaveResult(bytes: bytes, wroteToOriginal: wrote)
    }

    private static func applyInPlace(_ shape: XNode, _ newText: String) {
        let body: XNode
        if let existing = shape.child("txBody") {
            body = existing
        } else {
            body = XNode(shape.prefix + "txBody", [:], [XNode("a:bodyPr", ["xmlns:a": PptxBuilder.aNS]),
                                                        XNode("a:lstStyle", ["xmlns:a": PptxBuilder.aNS])])
            shape.children.append(body)
        }
        let paragraphs = body.all("p")
        guard let first = paragraphs.first else {
            let run = XNode("a:r", [:], [XNode("a:t", [:], [], text: newText)])
            body.children.append(XNode("a:p", ["xmlns:a": PptxBuilder.aNS], [run]))
            return
        }
        let ap = first.prefix
        let runs = first.all("r")
        if runs.isEmpty {
            let run = XNode(ap + "r", [:], [XNode(ap + "t", [:], [], text: newText)])
            // An empty box keeps its size and colour in the end-of-paragraph properties.
            if let end = first.child("endParaRPr") {
                run.children.insert(XNode(ap + "rPr", end.qualifiedAttrs, end.children.map { $0.deepCopy() }), at: 0)
            }
            // Runs come before the end-of-paragraph properties.
            if let end = first.child("endParaRPr"), let index = first.index(of: end) {
                first.children.insert(run, at: index)
            } else {
                first.children.append(run)
            }
        } else {
            setText(runs[0], newText, prefix: ap)
            for run in runs.dropFirst() { setText(run, "", prefix: ap) }
            for p in paragraphs.dropFirst() {
                for run in p.all("r") { setText(run, "", prefix: ap) }
            }
        }
    }

    private static func setText(_ run: XNode, _ text: String, prefix: String) {
        if let t = run.child("t") {
            t.text = text
        } else {
            run.children.append(XNode(prefix + "t", [:], [], text: text))
        }
    }
}

/// Writes small, complete .pptx files: the sample deck and the test files.
enum PptxBuilder {
    static let aNS = "http://schemas.openxmlformats.org/drawingml/2006/main"
    static let pNS = "http://schemas.openxmlformats.org/presentationml/2006/main"
    static let rNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    private static let spaces = "xmlns:a=\"\(aNS)\" xmlns:r=\"\(rNS)\" xmlns:p=\"\(pNS)\""
    private static let relBase = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    private static let typeBase = "application/vnd.openxmlformats-officedocument.presentationml."

    private static func rels(_ items: [(id: String, type: String, target: String)]) -> Data {
        var s = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        for item in items {
            s += "<Relationship Id=\"\(item.id)\" Type=\"\(item.type)\" Target=\"\(item.target)\"/>"
        }
        s += "</Relationships>"
        return Data(s.utf8)
    }

    private static let groupProps = [
        "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>",
        "<p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>",
    ].joined()

    /// Titles have the theme's second text colour, other texts the first.
    private static func shape(id: Int, name: String, placeholder: String, y: Int, height: Int, lines: [String], size: Int,
                              x: Int = 457200, width: Int = 8229600) -> String {
        let color: String = placeholder == "title" ? "tx2" : "tx1"
        let fill = "<a:solidFill><a:schemeClr val=\"\(color)\"/></a:solidFill>"
        var paragraphs = ""
        for line in lines {
            paragraphs += "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"\(size)\" dirty=\"0\">\(fill)</a:rPr>"
            paragraphs += "<a:t>\(XMLText.escape(line))</a:t></a:r></a:p>"
        }
        if lines.isEmpty { paragraphs = "<a:p><a:endParaRPr lang=\"en-US\" sz=\"\(size)\">\(fill)</a:endParaRPr></a:p>" }
        let index: String = placeholder == "body" ? " idx=\"1\"" : ""
        return [
            "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr>",
            "<p:nvPr><p:ph type=\"\(placeholder)\"\(index)/></p:nvPr></p:nvSpPr>",
            "<p:spPr><a:xfrm><a:off x=\"\(x)\" y=\"\(y)\"/><a:ext cx=\"\(width)\" cy=\"\(height)\"/></a:xfrm>",
            "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr>",
            "<p:txBody><a:bodyPr/><a:lstStyle/>\(paragraphs)</p:txBody></p:sp>",
        ].joined()
    }

    /// The shape of an empty slide that takes its place and look from the layout.
    private static func inheritedShape(id: Int, name: String, placeholder: [String: String]) -> String {
        var attributes = ""
        for key in placeholder.keys.sorted() {
            attributes += " \(key)=\"\(XMLText.escapeAttribute(placeholder[key] ?? ""))\""
        }
        return [
            "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr>",
            "<p:nvPr><p:ph\(attributes)/></p:nvPr></p:nvSpPr><p:spPr/>",
            "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang=\"en-US\"/></a:p></p:txBody></p:sp>",
        ].joined()
    }

    /// A slide with an empty title and an empty text box. `title` and `body` are the placeholders of its layout;
    /// without them the boxes get their own place, size and colour.
    static func emptySlide(title: [String: String]?, body: [String: String]?, width: Int, height: Int) -> Data {
        var shapes = ""
        if let title, let body {
            shapes = inheritedShape(id: 2, name: "Title", placeholder: title) + inheritedShape(id: 3, name: "Content", placeholder: body)
        } else {
            let left: Int = width / 20
            let wide: Int = width - 2 * left
            shapes += shape(id: 2, name: "Title", placeholder: "title", y: height / 15, height: height / 6, lines: [], size: 3600,
                            x: left, width: wide)
            shapes += shape(id: 3, name: "Content", placeholder: "body", y: height * 4 / 15, height: height * 19 / 30, lines: [], size: 2400,
                            x: left, width: wide)
        }
        let xml: String = [
            head + "<p:sld \(spaces)><p:cSld><p:spTree>\(groupProps)",
            shapes,
            "</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>",
        ].joined()
        return Data(xml.utf8)
    }

    /// Text and background colours are the theme's own, so that slides added later match.
    private static func themeXML(_ colors: DeckTheme) -> String {
        let parts: [String] = [
        head + "<a:theme xmlns:a=\"\(aNS)\" name=\"Plain\"><a:themeElements>",
        "<a:clrScheme name=\"Plain\"><a:dk1><a:srgbClr val=\"\(colors.textColor)\"/></a:dk1><a:lt1><a:srgbClr val=\"\(colors.background)\"/></a:lt1>",
        "<a:dk2><a:srgbClr val=\"\(colors.titleColor)\"/></a:dk2><a:lt2><a:srgbClr val=\"F5F5F4\"/></a:lt2>",
        "<a:accent1><a:srgbClr val=\"1A56DB\"/></a:accent1><a:accent2><a:srgbClr val=\"D85A30\"/></a:accent2>",
        "<a:accent3><a:srgbClr val=\"1D9E75\"/></a:accent3><a:accent4><a:srgbClr val=\"D83933\"/></a:accent4>",
        "<a:accent5><a:srgbClr val=\"534AB7\"/></a:accent5><a:accent6><a:srgbClr val=\"BA7517\"/></a:accent6>",
        "<a:hlink><a:srgbClr val=\"1A56DB\"/></a:hlink><a:folHlink><a:srgbClr val=\"12409E\"/></a:folHlink></a:clrScheme>",
        "<a:fontScheme name=\"Plain\"><a:majorFont><a:latin typeface=\"Arial\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:majorFont>",
        "<a:minorFont><a:latin typeface=\"Arial\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:minorFont></a:fontScheme>",
        "<a:fmtScheme name=\"Plain\"><a:fillStyleLst><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>",
        "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:fillStyleLst>",
        "<a:lnStyleLst><a:ln w=\"9525\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln>",
        "<a:ln w=\"19050\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln>",
        "<a:ln w=\"28575\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln></a:lnStyleLst>",
        "<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle>",
        "<a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>",
        "<a:bgFillStyleLst><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>",
        "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>",
        ]
        return parts.joined()
    }

    private static let colorMap = [
        "bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" ",
        "accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"",
    ].joined()

    /// A deck with one title and some lines of body text per slide.
    static func build(slides: [(title: String, body: [String])], theme: DeckTheme = .plain) -> Data {
        var package = OfficePackage()
        var types = [
            head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">",
            "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
            "<Default Extension=\"xml\" ContentType=\"application/xml\"/>",
            "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"\(typeBase)presentation.main+xml\"/>",
            "<Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"\(typeBase)slideMaster+xml\"/>",
            "<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"\(typeBase)slideLayout+xml\"/>",
            "<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>",
        ].joined()
        for index in 0..<slides.count {
            types += "<Override PartName=\"/ppt/slides/slide\(index + 1).xml\" ContentType=\"\(typeBase)slide+xml\"/>"
        }
        types += "</Types>"
        package.set("[Content_Types].xml", Data(types.utf8))
        package.set("_rels/.rels", rels([(id: "rId1", type: relBase + "officeDocument", target: "ppt/presentation.xml")]))

        var slideIDs = ""
        var presentationRels: [(id: String, type: String, target: String)] = [
            (id: "rId1", type: relBase + "slideMaster", target: "slideMasters/slideMaster1.xml"),
            (id: "rId2", type: relBase + "theme", target: "theme/theme1.xml"),
        ]
        for index in 0..<slides.count {
            let relID = "rId\(index + 3)"
            slideIDs += "<p:sldId id=\"\(256 + index)\" r:id=\"\(relID)\"/>"
            presentationRels.append((id: relID, type: relBase + "slide", target: "slides/slide\(index + 1).xml"))
        }
        let presentation = [
            head + "<p:presentation \(spaces)>",
            "<p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst>",
            "<p:sldIdLst>\(slideIDs)</p:sldIdLst>",
            "<p:sldSz cx=\"9144000\" cy=\"6858000\" type=\"screen4x3\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>",
        ].joined()
        package.set("ppt/presentation.xml", Data(presentation.utf8))
        package.set("ppt/_rels/presentation.xml.rels", rels(presentationRels))

        let master = [
            head + "<p:sldMaster \(spaces)><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"\(theme.background)\"/></a:solidFill>",
            "<a:effectLst/></p:bgPr></p:bg><p:spTree>\(groupProps)</p:spTree></p:cSld>",
            "<p:clrMap \(colorMap)/>",
            "<p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst></p:sldMaster>",
        ].joined()
        package.set("ppt/slideMasters/slideMaster1.xml", Data(master.utf8))
        package.set("ppt/slideMasters/_rels/slideMaster1.xml.rels", rels([
            (id: "rId1", type: relBase + "slideLayout", target: "../slideLayouts/slideLayout1.xml"),
            (id: "rId2", type: relBase + "theme", target: "../theme/theme1.xml"),
        ]))
        let layout = [
            head + "<p:sldLayout \(spaces) type=\"obj\"><p:cSld name=\"Title and Content\"><p:spTree>\(groupProps)</p:spTree></p:cSld>",
            "<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>",
        ].joined()
        package.set("ppt/slideLayouts/slideLayout1.xml", Data(layout.utf8))
        package.set("ppt/slideLayouts/_rels/slideLayout1.xml.rels", rels([
            (id: "rId1", type: relBase + "slideMaster", target: "../slideMasters/slideMaster1.xml"),
        ]))
        package.set("ppt/theme/theme1.xml", Data(themeXML(theme).utf8))

        for (index, slide) in slides.enumerated() {
            let xml = [
                head + "<p:sld \(spaces)><p:cSld><p:spTree>\(groupProps)",
                shape(id: 2, name: "Title", placeholder: "title", y: 457200, height: 1143000, lines: [slide.title], size: 3600),
                shape(id: 3, name: "Content", placeholder: "body", y: 1828800, height: 4343400, lines: slide.body, size: 2400),
                "</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>",
            ].joined()
            package.set("ppt/slides/slide\(index + 1).xml", Data(xml.utf8))
            package.set("ppt/slides/_rels/slide\(index + 1).xml.rels", rels([
                (id: "rId1", type: relBase + "slideLayout", target: "../slideLayouts/slideLayout1.xml"),
            ]))
        }
        return package.data()
    }
}

/// Writes small .xlsx files the way Excel does (shared strings, a styles part): the sample workbooks and the test files.
enum XlsxBuilder {
    enum Cell {
        case text(String)
        case number(Double)
        /// A formula without "=", with the result Excel would have saved.
        case formula(String, cached: Double)
        case empty
    }

    private static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    private static let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let relBase = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    private static let typeBase = "application/vnd.openxmlformats-officedocument.spreadsheetml."

    private static let styles: String = [
        head,
        "<styleSheet xmlns=\"\(main)\">",
        "<fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts>",
        "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>",
        "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>",
        "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>",
        "<cellXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/></cellXfs>",
        "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>",
        "</styleSheet>",
    ].joined()

    static func build(sheets: [(name: String, rows: [[Cell]])]) -> Data {
        var strings: [String] = []
        var stringIndex: [String: Int] = [:]
        var sheetXML: [String] = []
        var types: String = [
            head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">",
            "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
            "<Default Extension=\"xml\" ContentType=\"application/xml\"/>",
            "<Override PartName=\"/xl/workbook.xml\" ContentType=\"\(typeBase)sheet.main+xml\"/>",
            "<Override PartName=\"/xl/styles.xml\" ContentType=\"\(typeBase)styles+xml\"/>",
            "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"\(typeBase)sharedStrings+xml\"/>",
        ].joined()
        var sheetList = ""
        var rels = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        for (index, sheet) in sheets.enumerated() {
            let n = index + 1
            types += "<Override PartName=\"/xl/worksheets/sheet\(n).xml\" ContentType=\"\(typeBase)worksheet+xml\"/>"
            sheetList += "<sheet name=\"\(XMLText.escapeAttribute(sheet.name))\" sheetId=\"\(n)\" r:id=\"rId\(n)\"/>"
            rels += "<Relationship Id=\"rId\(n)\" Type=\"\(relBase)worksheet\" Target=\"worksheets/sheet\(n).xml\"/>"

            var rows = ""
            for (r, row) in sheet.rows.enumerated() {
                var cells = ""
                for (c, cell) in row.enumerated() {
                    let ref = Xlsx.colName(c) + String(r + 1)
                    switch cell {
                    case .text(let text):
                        var at = strings.count
                        if let known = stringIndex[text] {
                            at = known
                        } else {
                            stringIndex[text] = at
                            strings.append(text)
                        }
                        cells += "<c r=\"\(ref)\" t=\"s\"><v>\(at)</v></c>"
                    case .number(let value):
                        cells += "<c r=\"\(ref)\"><v>\(CellNumberFormat.general(value))</v></c>"
                    case .formula(let formula, let cached):
                        cells += "<c r=\"\(ref)\"><f>\(XMLText.escape(formula))</f><v>\(CellNumberFormat.general(cached))</v></c>"
                    case .empty:
                        break
                    }
                }
                if !cells.isEmpty { rows += "<row r=\"\(r + 1)\">\(cells)</row>" }
            }
            sheetXML.append(head + "<worksheet xmlns=\"\(main)\"><sheetData>\(rows)</sheetData></worksheet>")
        }
        let stylesID = sheets.count + 1
        let stringsID = sheets.count + 2
        rels += "<Relationship Id=\"rId\(stylesID)\" Type=\"\(relBase)styles\" Target=\"styles.xml\"/>"
        rels += "<Relationship Id=\"rId\(stringsID)\" Type=\"\(relBase)sharedStrings\" Target=\"sharedStrings.xml\"/>"
        types += "</Types>"
        rels += "</Relationships>"
        var shared = head + "<sst xmlns=\"\(main)\" count=\"\(strings.count)\" uniqueCount=\"\(strings.count)\">"
        for text in strings { shared += "<si><t xml:space=\"preserve\">\(XMLText.escape(text))</t></si>" }
        shared += "</sst>"
        let rootRels: String = [
            head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
            "<Relationship Id=\"rId1\" Type=\"\(relBase)officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
        ].joined()
        let workbook: String = [
            head + "<workbook xmlns=\"\(main)\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">",
            "<sheets>\(sheetList)</sheets></workbook>",
        ].joined()
        // The parts in the order Excel writes them.
        var package = OfficePackage()
        package.set("[Content_Types].xml", Data(types.utf8))
        package.set("_rels/.rels", Data(rootRels.utf8))
        package.set("xl/workbook.xml", Data(workbook.utf8))
        package.set("xl/_rels/workbook.xml.rels", Data(rels.utf8))
        for (index, xml) in sheetXML.enumerated() {
            package.set("xl/worksheets/sheet\(index + 1).xml", Data(xml.utf8))
        }
        package.set("xl/styles.xml", Data(styles.utf8))
        package.set("xl/sharedStrings.xml", Data(shared.utf8))
        return package.data()
    }
}
