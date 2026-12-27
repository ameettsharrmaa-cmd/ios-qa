import Foundation

/// A tiny DOM built with Foundation's XMLParser. Element and attribute names are stored
/// without their namespace prefix ("w:p" -> "p", "r:embed" -> "embed").
final class XNode {
    let name: String
    let attrs: [String: String]
    /// Names as written in the file, prefix included, to put the element back unchanged.
    let qualifiedName: String
    var qualifiedAttrs: [String: String]
    var children: [XNode] = []
    var text = ""

    init(_ qualifiedName: String, _ qualifiedAttrs: [String: String]) {
        self.qualifiedName = qualifiedName
        self.qualifiedAttrs = qualifiedAttrs
        name = XNode.localName(qualifiedName)
        var plain: [String: String] = [:]
        for (k, v) in qualifiedAttrs { plain[XNode.localName(k)] = v }
        attrs = plain
    }

    /// Same element and the same children, in a list of its own.
    func copy() -> XNode {
        let node = XNode(qualifiedName, qualifiedAttrs)
        node.children = children
        node.text = text
        return node
    }

    /// A new element with this one's prefix.
    func sibling(_ name: String, _ attrs: [String: String]) -> XNode {
        let prefix = qualifiedName.lastIndex(of: ":").map { String(qualifiedName[...$0]) } ?? ""
        return XNode(prefix + name, attrs)
    }

    func visit(_ body: (XNode) -> Void) {
        body(self)
        for child in children { child.visit(body) }
    }

    var openTag: String {
        var s = "<" + qualifiedName
        for (name, value) in qualifiedAttrs.sorted(by: { $0.key < $1.key }) { s += " \(name)=\"\(DocxWriter.escape(value))\"" }
        return s + ">"
    }

    var xml: String {
        var s = ""
        append(to: &s)
        return s
    }

    private func append(to s: inout String) {
        s += openTag
        if children.isEmpty {
            if text.isEmpty {
                s.removeLast()
                s += "/>"
                return
            }
            s += DocxWriter.escape(text)
        }
        for child in children { child.append(to: &s) }
        s += "</" + qualifiedName + ">"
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
