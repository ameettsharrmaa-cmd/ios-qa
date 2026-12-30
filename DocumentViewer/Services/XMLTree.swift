import Foundation

/// A tiny DOM built with Foundation's XMLParser. Element and attribute names are stored
/// without their namespace prefix ("w:p" -> "p", "r:id" -> "id").
final class XNode {
    /// The name as written, prefix included ("w:p"), to write the element back.
    let qualifiedName: String
    let name: String
    let attrs: [String: String]
    /// Attributes as written, prefix included: "id" and "r:id" can sit on the same element.
    let qualifiedAttrs: [String: String]
    var children: [XNode] = []
    var text = ""

    init(_ qualifiedName: String, _ qualifiedAttrs: [String: String]) {
        self.qualifiedName = qualifiedName
        name = XNode.localName(qualifiedName)
        var plain: [String: String] = [:]
        for (key, value) in qualifiedAttrs { plain[XNode.localName(key)] = value }
        attrs = plain
        self.qualifiedAttrs = qualifiedAttrs
    }

    /// The relationship id of the element ("r:id"), whatever prefix the file uses.
    var relationId: String? {
        if let id = qualifiedAttrs["r:id"] { return id }
        return qualifiedAttrs.first { $0.key.hasSuffix(":id") }?.value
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

    /// The text of every descendant with this name, in document order.
    func collectText(of name: String, skipping skipped: String? = nil) -> String {
        var out = ""
        collect(name, skipped, &out)
        return out
    }

    private func collect(_ wanted: String, _ skipped: String?, _ out: inout String) {
        for c in children {
            if let skipped, c.name == skipped { continue }
            if c.name == wanted { out += c.text }
            c.collect(wanted, skipped, &out)
        }
    }

    /// The prefix with its colon ("w:"), or "" when the name has none.
    var prefix: String { String(qualifiedName.dropLast(name.count)) }

    func deepCopy() -> XNode {
        let node = XNode(qualifiedName, qualifiedAttrs)
        node.text = text
        node.children = children.map { $0.deepCopy() }
        return node
    }

    /// The element as XML text.
    var xml: String {
        var out = ""
        write(to: &out)
        return out
    }

    private func write(to out: inout String) {
        out += "<" + qualifiedName
        for key in qualifiedAttrs.keys.sorted() {
            let value: String = XMLTree.escape(qualifiedAttrs[key] ?? "")
                .replacingOccurrences(of: "\n", with: "&#10;")
                .replacingOccurrences(of: "\t", with: "&#9;")
            out += " " + key + "=\"" + value + "\""
        }
        if children.isEmpty && text.isEmpty {
            out += "/>"
            return
        }
        out += ">"
        if children.isEmpty {
            out += XMLTree.escape(text)
        } else {
            for child in children { child.write(to: &out) }
        }
        out += "</" + qualifiedName + ">"
    }

    static func localName(_ qualified: String) -> String {
        guard let i = qualified.lastIndex(of: ":") else { return qualified }
        return String(qualified[qualified.index(after: i)...])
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

    /// XML-escapes text and drops characters that are not allowed in XML 1.0.
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                let v = scalar.value
                if v == 0x09 || v == 0x0A || v == 0x0D {
                    out.unicodeScalars.append(scalar)
                } else if (v >= 0x20 && v <= 0xD7FF) || (v >= 0xE000 && v <= 0xFFFD) || v >= 0x10000 {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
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
