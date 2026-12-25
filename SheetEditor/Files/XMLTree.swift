import Foundation

/// A tiny DOM built with Foundation's XMLParser. Namespace prefixes are dropped from element and
/// attribute names ("x:c" -> "c", "r:id" -> "id"), which is all the .xlsx reader needs.
final class XMLElementNode {
    let name: String
    let attributes: [String: String]
    private(set) var children: [XMLElementNode] = []
    fileprivate(set) var text = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    subscript(attribute: String) -> String? { attributes[attribute] }

    func child(_ name: String) -> XMLElementNode? { children.first { $0.name == name } }

    func children(_ name: String) -> [XMLElementNode] { children.filter { $0.name == name } }

    /// Every descendant with this name, depth first, optionally not descending into `skipping` elements.
    func descendants(_ name: String, skipping: Set<String> = []) -> [XMLElementNode] {
        var out: [XMLElementNode] = []
        var stack: [XMLElementNode] = children.reversed()
        while let node = stack.popLast() {
            if skipping.contains(node.name) { continue }
            if node.name == name { out.append(node) }
            stack.append(contentsOf: node.children.reversed())
        }
        return out
    }

    fileprivate func append(_ child: XMLElementNode) { children.append(child) }
}

enum XMLTree {
    struct ParseError: Error, LocalizedError {
        let message: String
        var errorDescription: String? { "The spreadsheet XML couldn't be read (\(message))." }
    }

    static func parse(_ data: Data) throws -> XMLElementNode {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else {
            throw ParseError(message: parser.parserError?.localizedDescription ?? "unknown error")
        }
        return root
    }

    static func localName(_ qualified: String) -> String {
        if let i = qualified.lastIndex(of: ":") { return String(qualified[qualified.index(after: i)...]) }
        return qualified
    }

    /// Attribute names without namespace prefixes ("r:id" -> "id").
    static func localAttributes(_ attributeDict: [String: String]) -> [String: String] {
        var attrs: [String: String] = [:]
        for (k, v) in attributeDict {
            let local = localName(k)
            // Keep un-prefixed attributes when a prefixed one has the same local name.
            if attrs[local] == nil || !k.contains(":") { attrs[local] = v }
        }
        return attrs
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLElementNode?
        private var stack: [XMLElementNode] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let node = XMLElementNode(name: XMLTree.localName(elementName), attributes: XMLTree.localAttributes(attributeDict))
            if let parent = stack.last { parent.append(node) } else { root = node }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            _ = stack.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            stack.last?.text += String(decoding: CDATABlock, as: UTF8.self)
        }
    }
}

enum XMLEscape {
    /// Escapes text for element content and attribute values, dropping characters XML 1.0 forbids.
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
            case "\t", "\n", "\r": out.unicodeScalars.append(scalar)
            default:
                let v = scalar.value
                if v < 0x20 || v == 0xFFFE || v == 0xFFFF { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    /// Decodes Excel's "_x000D_" escapes for control characters in shared strings.
    static func decodeExcelEscapes(_ s: String) -> String {
        guard s.contains("_x") else { return s }
        var out = ""
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            if chars[i] == "_", i + 6 < chars.count, chars[i + 1] == "x", chars[i + 6] == "_",
               let v = UInt32(String(chars[(i + 2)...(i + 5)]), radix: 16), let scalar = Unicode.Scalar(v) {
                out.unicodeScalars.append(scalar)
                i += 7
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }
}
