import Foundation

/// Writes a changed text into an existing Word paragraph. Only the runs whose own words changed are touched: the
/// others keep their formatting, and pictures, page breaks, notes and fields stay where they are.
enum DocxTextEdit {
    /// The characters `start..<end` of the old text are replaced by `text`.
    struct Hunk: Equatable {
        var start: Int
        var end: Int
        var text: [Unicode.Scalar]
    }

    private static let maxTokens = 3000

    // MARK: What changed

    /// The text in pieces: words, and every other character by itself.
    static func tokens(_ text: [Unicode.Scalar]) -> [[Unicode.Scalar]] {
        var out: [[Unicode.Scalar]] = []
        var word: [Unicode.Scalar] = []
        for scalar in text {
            if scalar.properties.isAlphabetic || (scalar.value >= 48 && scalar.value <= 57) {
                word.append(scalar)
            } else {
                if !word.isEmpty { out.append(word) }
                word = []
                out.append([scalar])
            }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }

    /// The changes from one text to the other, in order, none touching the next.
    static func hunks(from old: String, to new: String) -> [Hunk] {
        let a = Array(old.unicodeScalars)
        let b = Array(new.unicodeScalars)
        if a == b { return [] }
        let oldTokens = tokens(a)
        let newTokens = tokens(b)
        if oldTokens.count > maxTokens || newTokens.count > maxTokens {
            return [trimmed(Hunk(start: 0, end: a.count, text: b), old: a)]
        }
        var removed: Set<Int> = []
        var inserted: Set<Int> = []
        for change in newTokens.difference(from: oldTokens) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var out: [Hunk] = []
        var open: Hunk?
        var i = 0
        var j = 0
        var place = 0
        while i < oldTokens.count || j < newTokens.count {
            if i < oldTokens.count && removed.contains(i) {
                var hunk: Hunk = open ?? Hunk(start: place, end: place, text: [])
                place += oldTokens[i].count
                hunk.end = place
                open = hunk
                i += 1
            } else if j < newTokens.count && inserted.contains(j) {
                var hunk: Hunk = open ?? Hunk(start: place, end: place, text: [])
                hunk.text.append(contentsOf: newTokens[j])
                open = hunk
                j += 1
            } else {
                if let hunk = open { out.append(trimmed(hunk, old: a)) }
                open = nil
                if i < oldTokens.count { place += oldTokens[i].count }
                i += 1
                j += 1
            }
        }
        if let hunk = open { out.append(trimmed(hunk, old: a)) }
        return out
    }

    /// Leaves out what is the same at the start and the end: "Bold" to "Bolder" only adds "er".
    private static func trimmed(_ hunk: Hunk, old: [Unicode.Scalar]) -> Hunk {
        var out = hunk
        while out.start < out.end, let first = out.text.first, first == old[out.start] {
            out.start += 1
            out.text.removeFirst()
        }
        while out.start < out.end, let last = out.text.last, last == old[out.end - 1] {
            out.end -= 1
            out.text.removeLast()
        }
        return out
    }

    // MARK: Writing

    /// A child of a run that holds text, and its place in the text of the paragraph.
    private struct Leaf {
        let run: XNode
        let node: XNode
        let text: [Unicode.Scalar]
        let start: Int
    }

    private static func leaves(of paragraph: XNode) -> [Leaf] {
        var out: [Leaf] = []
        var place = 0
        for item in Docx.runs(of: paragraph) {
            for child in item.run.children {
                let text: [Unicode.Scalar]
                switch child.name {
                case "t": text = Array(child.text.unicodeScalars)
                case "tab": text = ["\t"]
                case "br", "cr": text = ["\n"]
                case "noBreakHyphen": text = ["-"]
                default: continue
                }
                if text.isEmpty { continue }
                out.append(Leaf(run: item.run, node: child, text: text, start: place))
                place += text.count
            }
        }
        return out
    }

    private static func string(_ scalars: [Unicode.Scalar]) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// Changes the text of a paragraph. Returns false when it has no text yet to start from.
    static func apply(_ new: String, to paragraph: XNode, prefix: String) -> Bool {
        let list = leaves(of: paragraph)
        if list.isEmpty { return false }
        let old: String = list.map { string($0.text) }.joined()
        // For each leaf: the characters that stay, and the new ones with the place they go to.
        var gone: Set<Int> = []
        var added: [Int: [(at: Int, text: [Unicode.Scalar])]] = [:]
        for hunk in hunks(from: old, to: new) {
            for place in hunk.start..<hunk.end { gone.insert(place) }
            if hunk.text.isEmpty { continue }
            // Text typed over other text looks like that text, else like the character before it.
            let anchor: Int = hunk.start < hunk.end ? hunk.start : max(hunk.start - 1, 0)
            var index = 0
            for (i, leaf) in list.enumerated() where leaf.start <= anchor { index = i }
            added[index, default: []].append((at: hunk.start, text: hunk.text))
        }
        for (index, leaf) in list.enumerated() {
            let end: Int = leaf.start + leaf.text.count
            let extra = added[index] ?? []
            let isCut: Bool = (leaf.start..<end).contains(where: { gone.contains($0) })
            if extra.isEmpty && !isCut { continue }
            rebuild(leaf, end: end, gone: gone, extra: extra, prefix: prefix)
        }
        removeEmptyRuns(list.map { $0.run }, in: paragraph)
        return true
    }

    private static func rebuild(_ leaf: Leaf, end: Int, gone: Set<Int>, extra: [(at: Int, text: [Unicode.Scalar])], prefix: String) {
        guard let at = leaf.run.index(of: leaf.node) else { return }
        var made: [XNode] = []
        if leaf.node.name == "t" {
            var text: [Unicode.Scalar] = []
            for place in leaf.start...end {
                for item in extra where item.at == place { text.append(contentsOf: item.text) }
                if place < end && !gone.contains(place) { text.append(leaf.text[place - leaf.start]) }
            }
            made = DocxEditor.textNodes(string(text), prefix: prefix)
        } else {
            // A tab or a break stays the same element: a page break must not become a line break.
            for item in extra where item.at == leaf.start { made.append(contentsOf: DocxEditor.textNodes(string(item.text), prefix: prefix)) }
            if !gone.contains(leaf.start) { made.append(leaf.node) }
            for item in extra where item.at > leaf.start { made.append(contentsOf: DocxEditor.textNodes(string(item.text), prefix: prefix)) }
        }
        leaf.run.children.remove(at: at)
        leaf.run.children.insert(contentsOf: made, at: at)
    }

    /// Takes away the runs that lost all their text and hold nothing else, and links without any run.
    private static func removeEmptyRuns(_ touched: [XNode], in paragraph: XNode) {
        for item in Docx.runs(of: paragraph) where touched.contains(where: { $0 === item.run }) {
            if item.run.children.contains(where: { $0.name != "rPr" }) { continue }
            item.parent.remove(item.run)
        }
        paragraph.children.removeAll { $0.name == "hyperlink" && $0.children.isEmpty }
    }
}
