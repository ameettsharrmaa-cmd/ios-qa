import Foundation

/// A tiny DOM built with Foundation's XMLParser. Names keep their prefix ("w:p") so an element can be written
/// back unchanged; `name` is the same without the prefix ("p").
final class XNode {
    let qualifiedName: String
    let name: String
    var qualifiedAttrs: [String: String]
    var children: [XNode] = []
    var text = ""

    init(_ qualifiedName: String, _ attrs: [String: String] = [:], _ children: [XNode] = [], text: String = "") {
        self.qualifiedName = qualifiedName
        self.name = XNode.localName(qualifiedName)
        self.qualifiedAttrs = attrs
        self.children = children
        self.text = text
    }

    static func localName(_ qualified: String) -> String {
        guard let i = qualified.lastIndex(of: ":") else { return qualified }
        return String(qualified[qualified.index(after: i)...])
    }

    /// The prefix with its colon ("w:"), or "" when the name has none.
    var prefix: String {
        guard let i = qualifiedName.lastIndex(of: ":") else { return "" }
        return String(qualifiedName[...i])
    }

    /// Value of the attribute with this name, whatever its prefix ("w:val" and "val" both answer to "val").
    func attr(_ local: String) -> String? {
        if let exact = qualifiedAttrs[local] { return exact }
        for (key, value) in qualifiedAttrs where XNode.localName(key) == local { return value }
        return nil
    }

    func setAttr(_ qualified: String, _ value: String?) {
        let local = XNode.localName(qualified)
        for key in Array(qualifiedAttrs.keys) where XNode.localName(key) == local && key != qualified {
            qualifiedAttrs[key] = nil
        }
        qualifiedAttrs[qualified] = value
    }

    func child(_ name: String) -> XNode? {
        children.first { $0.name == name }
    }

    func all(_ name: String) -> [XNode] {
        children.filter { $0.name == name }
    }

    /// Depth-first search for the first descendant with this name.
    func first(_ name: String) -> XNode? {
        for c in children {
            if c.name == name { return c }
            if let found = c.first(name) { return found }
        }
        return nil
    }

    /// Every descendant with this name, in document order.
    func descendants(_ name: String) -> [XNode] {
        var out: [XNode] = []
        collect(name, into: &out)
        return out
    }

    private func collect(_ name: String, into out: inout [XNode]) {
        for c in children {
            if c.name == name { out.append(c) }
            c.collect(name, into: &out)
        }
    }

    func index(of node: XNode) -> Int? {
        children.firstIndex { $0 === node }
    }

    func remove(_ node: XNode) {
        children.removeAll { $0 === node }
    }

    func removeAll(_ name: String) {
        children.removeAll { $0.name == name }
    }

    func deepCopy() -> XNode {
        let node = XNode(qualifiedName, qualifiedAttrs, children.map { $0.deepCopy() }, text: text)
        return node
    }

    var xml: String {
        var s = ""
        append(to: &s)
        return s
    }

    /// The element as a complete XML file.
    var document: Data {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        return Data((head + xml).utf8)
    }

    private func append(to s: inout String) {
        s += "<" + qualifiedName
        for key in qualifiedAttrs.keys.sorted() {
            let value: String = qualifiedAttrs[key] ?? ""
            s += " " + key + "=\"" + XMLText.escapeAttribute(value) + "\""
        }
        if children.isEmpty && text.isEmpty {
            s += "/>"
            return
        }
        s += ">"
        if children.isEmpty {
            s += XMLText.escape(text)
        } else {
            for child in children { child.append(to: &s) }
        }
        s += "</" + qualifiedName + ">"
    }
}

enum XMLText {
    /// Escapes element text and drops characters XML 1.0 forbids.
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\t", "\n", "\r": out.unicodeScalars.append(scalar)
            default:
                let v = scalar.value
                if v < 0x20 || v == 0xFFFE || v == 0xFFFF { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func escapeAttribute(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\t": out += "&#9;"
            case "\n": out += "&#10;"
            case "\r": out += "&#13;"
            default:
                let v = scalar.value
                if v < 0x20 || v == 0xFFFE || v == 0xFFFF { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}

enum XMLTree {
    static func parse(_ data: Data) -> XNode? {
        let parser = XMLParser(data: data)
        let builder = TreeBuilder()
        parser.delegate = builder
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { return nil }
        return builder.root
    }
}

private final class TreeBuilder: NSObject, XMLParserDelegate {
    var root: XNode?
    private var stack: [XNode] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let node = XNode(elementName, attributeDict)
        if let parent = stack.last { parent.children.append(node) } else { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let s = String(data: CDATABlock, encoding: .utf8) { stack.last?.text += s }
    }
}

/// An Office file (.docx, .xlsx, .pptx): the parts of its ZIP container, in their order.
struct OfficePackage {
    enum PackageError: LocalizedError {
        case notOffice
        case missingPart(String)

        var errorDescription: String? {
            switch self {
            case .notOffice: return "This is not a valid Office file."
            case .missingPart(let part): return "The file has no \(part)."
            }
        }
    }

    private(set) var order: [String] = []
    private(set) var files: [String: Data] = [:]

    init() {}

    init(data: Data) throws {
        let entries: [ZipEntry]
        do { entries = try ZipReader.read(data) } catch { throw PackageError.notOffice }
        for entry in entries {
            if files[entry.name] == nil { order.append(entry.name) }
            files[entry.name] = entry.data
        }
        guard files["[Content_Types].xml"] != nil else { throw PackageError.notOffice }
    }

    func has(_ path: String) -> Bool { files[path] != nil }

    func tree(_ path: String) -> XNode? {
        guard let data = files[path] else { return nil }
        return XMLTree.parse(data)
    }

    func requireTree(_ path: String) throws -> XNode {
        guard let node = tree(path) else { throw PackageError.missingPart(path) }
        return node
    }

    mutating func set(_ path: String, _ data: Data) {
        if files[path] == nil { order.append(path) }
        files[path] = data
    }

    mutating func set(_ path: String, tree: XNode) {
        set(path, tree.document)
    }

    /// Takes a part out of the package, with its relationships and its entry in the content types. Relationships
    /// that point to it are not touched.
    mutating func removePart(_ path: String) {
        for name in [path, OfficePackage.relsPath(for: path)] {
            files[name] = nil
            order.removeAll { $0 == name }
        }
        if let root = tree("[Content_Types].xml") {
            root.children.removeAll { $0.name == "Override" && $0.attr("PartName") == "/" + path }
            set("[Content_Types].xml", tree: root)
        }
    }

    mutating func removeRelationship(_ id: String, of part: String) {
        let path = OfficePackage.relsPath(for: part)
        guard let root = tree(path) else { return }
        root.children.removeAll { $0.attr("Id") == id }
        set(path, tree: root)
    }

    func data() -> Data {
        var zip = ZipWriter()
        for name in order {
            if let bytes = files[name] { zip.add(name, bytes, method: .deflated) }
        }
        return zip.finish()
    }

    /// "word/_rels/document.xml.rels" for "word/document.xml".
    static func relsPath(for part: String) -> String {
        let ns = part as NSString
        let folder = ns.deletingLastPathComponent
        let file = ns.lastPathComponent
        return (folder.isEmpty ? "" : folder + "/") + "_rels/" + file + ".rels"
    }

    /// Resolves a relationship target against the folder of the part that owns it.
    static func resolve(_ target: String, from part: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var parts = (part as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        for piece in target.split(separator: "/").map(String.init) {
            if piece == ".." { if !parts.isEmpty { parts.removeLast() } } else if piece != "." { parts.append(piece) }
        }
        return parts.joined(separator: "/")
    }

    /// Relationship id -> target path inside the package, for one part.
    func relationships(of part: String) -> [String: String] {
        guard let root = tree(OfficePackage.relsPath(for: part)) else { return [:] }
        var out: [String: String] = [:]
        for rel in root.all("Relationship") {
            guard let id = rel.attr("Id"), let target = rel.attr("Target") else { continue }
            if rel.attr("TargetMode") == "External" { continue }
            out[id] = OfficePackage.resolve(target, from: part)
        }
        return out
    }

    /// Adds a relationship to a part and returns its new id.
    mutating func addRelationship(to part: String, type: String, target: String, external: Bool = false) -> String {
        let path = OfficePackage.relsPath(for: part)
        let root = tree(path) ?? XNode("Relationships", ["xmlns": "http://schemas.openxmlformats.org/package/2006/relationships"])
        var highest = 0
        for rel in root.all("Relationship") {
            let id: String = rel.attr("Id") ?? ""
            if id.hasPrefix("rId"), let n = Int(id.dropFirst(3)) { highest = max(highest, n) }
        }
        let id = "rId\(highest + 1)"
        var attrs: [String: String] = ["Id": id, "Type": type, "Target": target]
        if external { attrs["TargetMode"] = "External" }
        root.children.append(XNode("Relationship", attrs))
        set(path, tree: root)
        return id
    }

    /// Makes sure [Content_Types].xml knows this extension.
    mutating func addDefaultContentType(extension ext: String, type: String) {
        guard let root = tree("[Content_Types].xml") else { return }
        let known = root.all("Default").contains { ($0.attr("Extension") ?? "").lowercased() == ext.lowercased() }
        if known { return }
        root.children.insert(XNode("Default", ["Extension": ext, "ContentType": type]), at: 0)
        set("[Content_Types].xml", tree: root)
    }

    mutating func addOverrideContentType(part: String, type: String) {
        guard let root = tree("[Content_Types].xml") else { return }
        let name = "/" + part
        if root.all("Override").contains(where: { $0.attr("PartName") == name }) { return }
        root.children.append(XNode("Override", ["PartName": name, "ContentType": type]))
        set("[Content_Types].xml", tree: root)
    }
}
