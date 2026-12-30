import Foundation

/// Writes the editor's text back into an existing Word file. Only what changed is touched: tables, pictures, headers,
/// styles, notes and the formatting of the other words stay as they are.
///
/// The editor shows the paragraphs of the body, one below the other (`DocumentTextLoader.wordText`). Tables are not
/// in that text, so they are never changed here.
enum DocxPatcher {
    /// The format bar's choices to write. `nil`: leave what the file has.
    struct Format: Equatable {
        var bold: Bool?
        var italic: Bool?
        var underline: Bool?
        var fontSize: Int?
        /// A value of `w:jc`: "left", "center" or "right".
        var justify: String?
    }

    /// The file with the new text, or `nil` when it cannot be read as a Word file.
    static func patched(_ data: Data, text: String, format: Format) -> Data? {
        guard let entries = try? ZipReader.read(data),
              let part = entries.last(where: { $0.name == documentPart }),
              let root = XMLTree.parse(part.data),
              let body = root.child("body") else { return nil }
        var parts: [String: Data] = [:]
        for entry in entries { parts[entry.name] = entry.data }
        let notes = DocxParser.NoteTexts(entries: parts)

        applyText(text, to: body, notes: notes)
        apply(format, to: body)

        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        var zip = ZipWriter()
        for entry in entries {
            let bytes: Data = entry.name == documentPart ? Data((head + root.xml).utf8) : entry.data
            zip.add(entry.name, bytes, method: .deflated)
        }
        return zip.finish()
    }

    private static let documentPart = "word/document.xml"

    // MARK: Which line belongs to which paragraph

    private struct OldLine {
        let owner: Int
        let text: String
    }

    /// Lines in the middle part above this number are paired one by one instead of compared.
    private static let maxLines = 2000

    private static func applyText(_ text: String, to body: XNode, notes: DocxParser.NoteTexts) {
        let paragraphs: [XNode] = body.all("p")
        var old: [OldLine] = []
        var oldTexts: [String] = []
        for (index, node) in paragraphs.enumerated() {
            let shown = shownText(node, notes: notes)
            oldTexts.append(shown)
            for line in shown.components(separatedBy: "\n") { old.append(OldLine(owner: index, text: line)) }
        }
        let new: [String] = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        var kept: [[String]] = Array(repeating: [], count: paragraphs.count)
        var added: [(after: Int?, text: String)] = []
        var last: Int?
        for step in steps(from: old.map { $0.text }, to: new) {
            let pairs: Int = min(step.old.count, step.new.count)
            // Lines joined into one: it stays in the longest of them.
            var first: Int = step.old.lowerBound
            if step.new.count == 1 && step.old.count > 1 {
                let joined = new[step.new.lowerBound]
                let parts = step.old.filter { !old[$0].text.isEmpty && joined.contains(old[$0].text) }
                first = parts.max { old[$0].text.count < old[$1].text.count } ?? first
            }
            for offset in 0..<pairs {
                let owner = old[first + offset].owner
                kept[owner].append(new[step.new.lowerBound + offset])
                last = owner
            }
            let extra = (step.new.lowerBound + pairs)..<step.new.upperBound
            if extra.isEmpty { continue }
            // A line put between two lines of one paragraph (line breaks) stays in that paragraph.
            let next: Int? = step.old.upperBound < old.count ? old[step.old.upperBound].owner : nil
            for index in extra {
                if let last, let next, last == next {
                    kept[last].append(new[index])
                } else {
                    added.append((after: last, text: new[index]))
                }
            }
        }

        // The look of new paragraphs is taken before anything is removed.
        let patterns: [Int: XNode] = Dictionary(uniqueKeysWithValues: Set(added.map { $0.after ?? 0 })
            .filter { paragraphs.indices.contains($0) }.map { ($0, emptyCopy(of: paragraphs[$0])) })

        var gone: Set<Int> = []
        for (index, node) in paragraphs.enumerated() {
            let lines = kept[index]
            if lines.isEmpty {
                if holdsMoreThanText(node) { setText("", of: node, notes: notes) } else { gone.insert(index) }
            } else {
                let wanted = withoutForeignMarks(lines.joined(separator: "\n"), was: oldTexts[index], notes: notes)
                if wanted != oldTexts[index] { setText(wanted, of: node, notes: notes) }
            }
        }

        var made: [Int: [XNode]] = [:]
        for item in added {
            let node: XNode = patterns[item.after ?? 0]?.deepCopy() ?? XNode(body.prefix + "p", [:])
            fill(node, with: item.text, body: body, made: made, notes: notes)
            made[item.after ?? -1, default: []].append(node)
        }

        var out: [XNode] = []
        var index = 0
        var topDone = false
        for child in body.children {
            if !topDone && (child.name == "p" || child.name == "sectPr") {
                out.append(contentsOf: made[-1] ?? [])
                topDone = true
            }
            if child.name == "p" {
                if !gone.contains(index) { out.append(child) }
                out.append(contentsOf: made[index] ?? [])
                index += 1
            } else {
                out.append(child)
            }
        }
        if !topDone { out.append(contentsOf: made[-1] ?? []) }
        body.children = out
    }

    /// The text of a paragraph as the editor shows it.
    private static func shownText(_ paragraph: XNode, notes: DocxParser.NoteTexts) -> String {
        let text = DocxParser.paragraphText(paragraph, notes: notes)
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : text
    }

    private struct Step {
        var old: Range<Int>
        var new: Range<Int>
    }

    /// Both lists in order: equal lines one by one, changed places as one step.
    private static func steps(from old: [String], to new: [String]) -> [Step] {
        var head = 0
        while head < old.count && head < new.count && old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < old.count - head && tail < new.count - head
            && old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }

        var out: [Step] = (0..<head).map { Step(old: $0..<($0 + 1), new: $0..<($0 + 1)) }
        let oldEnd = old.count - tail
        let newEnd = new.count - tail
        if oldEnd - head > maxLines || newEnd - head > maxLines {
            out.append(Step(old: head..<oldEnd, new: head..<newEnd))
        } else if head < oldEnd || head < newEnd {
            var removed: Set<Int> = []
            var inserted: Set<Int> = []
            for change in Array(new[head..<newEnd]).difference(from: Array(old[head..<oldEnd])) {
                switch change {
                case .remove(let offset, _, _): removed.insert(offset + head)
                case .insert(let offset, _, _): inserted.insert(offset + head)
                }
            }
            var i = head
            var j = head
            while i < oldEnd || j < newEnd {
                let firstOld = i
                let firstNew = j
                while i < oldEnd && removed.contains(i) { i += 1 }
                while j < newEnd && inserted.contains(j) { j += 1 }
                if i > firstOld || j > firstNew { out.append(Step(old: firstOld..<i, new: firstNew..<j)) }
                if i < oldEnd && j < newEnd {
                    out.append(Step(old: i..<(i + 1), new: j..<(j + 1)))
                    i += 1
                    j += 1
                }
            }
        }
        for offset in 0..<tail {
            out.append(Step(old: (oldEnd + offset)..<(oldEnd + offset + 1), new: (newEnd + offset)..<(newEnd + offset + 1)))
        }
        return out
    }

    // MARK: Changing the text of one paragraph

    /// A piece of the shown text and the element it comes from.
    private struct Leaf {
        /// The run (or the element in a content control) that holds `node`.
        let holder: XNode?
        /// `nil` for the text of the notes, which is shown behind the paragraph but is kept elsewhere in the file.
        let node: XNode?
        let text: [Unicode.Scalar]
        let start: Int
    }

    private static func leaves(of paragraph: XNode, notes: DocxParser.NoteTexts) -> [Leaf] {
        var out: [Leaf] = []
        var place = 0
        var noteText = ""
        func add(_ holder: XNode?, _ node: XNode?, _ text: String) {
            let scalars = Array(text.unicodeScalars)
            if scalars.isEmpty { return }
            out.append(Leaf(holder: holder, node: node, text: scalars, start: place))
            place += scalars.count
        }
        func texts(in node: XNode) {
            for child in node.children {
                if child.name == "t" { add(node, child, child.text) }
                texts(in: child)
            }
        }
        func walk(_ node: XNode) {
            for child in node.children {
                switch child.name {
                case "r":
                    for item in child.children {
                        let id = item.attrs["id"] ?? ""
                        switch item.name {
                        case "t": add(child, item, item.text)
                        case "tab", "ptab": add(child, item, "\t")
                        case "br", "cr": add(child, item, "\n")
                        case "footnoteReference":
                            add(child, item, "[footnoteRef:\(id)]")
                            noteText += notes.reference(id: id, endnote: false)
                        case "endnoteReference":
                            add(child, item, "[endnoteRef:\(id)]")
                            noteText += notes.reference(id: id, endnote: true)
                        default: break
                        }
                    }
                case "hyperlink", "fldSimple", "ins", "smartTag": walk(child)
                case "sdt": texts(in: child)
                default: break
                }
            }
        }
        walk(paragraph)
        add(nil, nil, noteText)
        return out
    }

    private static func setText(_ new: String, of paragraph: XNode, notes: DocxParser.NoteTexts) {
        let list = leaves(of: paragraph, notes: notes)
        guard let lastReal = list.lastIndex(where: { $0.node != nil }) else {
            if !new.isEmpty { appendRun(new, to: paragraph) }
            return
        }
        let old: String = list.map { string($0.text) }.joined()
        var gone: Set<Int> = []
        var added: [Int: [(at: Int, text: [Unicode.Scalar])]] = [:]
        for hunk in hunks(from: old, to: new) {
            for place in hunk.start..<hunk.end { gone.insert(place) }
            if hunk.text.isEmpty { continue }
            // Text typed over other text looks like that text, else like the character before it.
            let anchor: Int = hunk.start < hunk.end ? hunk.start : max(hunk.start - 1, 0)
            let index: Int = list.lastIndex { $0.start <= anchor } ?? 0
            added[min(index, lastReal), default: []].append((at: hunk.start, text: hunk.text))
        }
        var touched: [XNode] = []
        for (index, leaf) in list.enumerated() {
            guard let node = leaf.node, let holder = leaf.holder else { continue }
            let places = leaf.start..<(leaf.start + leaf.text.count)
            let extra = added[index] ?? []
            if extra.isEmpty && !places.contains(where: { gone.contains($0) }) { continue }
            guard let at = holder.children.firstIndex(where: { $0 === node }) else { continue }
            var made: [XNode] = []
            if node.name == "t" {
                var text: [Unicode.Scalar] = []
                for place in places {
                    for item in extra where item.at == place { text.append(contentsOf: item.text) }
                    if !gone.contains(place) { text.append(leaf.text[place - leaf.start]) }
                }
                for item in extra where item.at >= places.upperBound { text.append(contentsOf: item.text) }
                made = textNodes(string(text), prefix: node.prefix)
            } else {
                // A tab, a break or a note mark stays the same element, unless all of it was deleted.
                for item in extra where item.at <= leaf.start { made += textNodes(string(item.text), prefix: node.prefix) }
                if !places.allSatisfy({ gone.contains($0) }) { made.append(node) }
                for item in extra where item.at > leaf.start { made += textNodes(string(item.text), prefix: node.prefix) }
            }
            holder.children.replaceSubrange(at...at, with: made)
            touched.append(holder)
        }
        removeEmptyRuns(touched, in: paragraph)
    }

    /// Takes away the runs that lost all their text and hold nothing else, and links without any run.
    private static func removeEmptyRuns(_ touched: [XNode], in node: XNode) {
        node.children.removeAll { child in
            child.name == "r" && touched.contains { $0 === child } && !child.children.contains { $0.name != "rPr" }
        }
        for child in node.children where ["hyperlink", "fldSimple", "ins", "smartTag"].contains(child.name) {
            removeEmptyRuns(touched, in: child)
        }
        node.children.removeAll { $0.name == "hyperlink" && $0.children.isEmpty }
    }

    /// Pictures, drawings, a section's page setup and the ends of a field must not go with the text around them.
    private static func holdsMoreThanText(_ paragraph: XNode) -> Bool {
        ["drawing", "pict", "object", "sectPr", "fldChar"].contains { paragraph.first($0) != nil }
    }

    /// The children that hold the text of a run: text, tabs and line breaks.
    private static func textNodes(_ text: String, prefix: String) -> [XNode] {
        var out: [XNode] = []
        var buffer = String.UnicodeScalarView()
        func flush() {
            if buffer.isEmpty { return }
            let node = XNode(prefix + "t", ["xml:space": "preserve"])
            node.text = String(buffer)
            out.append(node)
            buffer = String.UnicodeScalarView()
        }
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n":
                flush()
                out.append(XNode(prefix + "br", [:]))
            case "\t":
                flush()
                out.append(XNode(prefix + "tab", [:]))
            case "\r": break
            default: buffer.append(scalar)
            }
        }
        flush()
        return out
    }

    private static func string(_ scalars: [Unicode.Scalar]) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    // MARK: New paragraphs

    /// A paragraph with the same look and one run without text. A section's page setup is not copied.
    private static func emptyCopy(of paragraph: XNode) -> XNode {
        let node = XNode(paragraph.qualifiedName, [:])
        if let properties = paragraph.child("pPr")?.deepCopy() {
            properties.children.removeAll { ["sectPr", "pageBreakBefore", "pPrChange"].contains($0.name) }
            node.children.append(properties)
        }
        if let look = paragraph.all("r").last(where: { $0.child("t") != nil })?.child("rPr") {
            let run = XNode(paragraph.prefix + "r", [:])
            run.children.append(look.deepCopy())
            node.children.append(run)
        }
        return node
    }

    /// Puts text into a new paragraph. A note mark that was moved here (a paragraph split in two) becomes the note's
    /// reference again, and the note's own text, which is only shown, is left out.
    private static func fill(_ paragraph: XNode, with text: String, body: XNode, made: [Int: [XNode]], notes: DocxParser.NoteTexts) {
        var rest = text
        var pieces: [(text: String, mark: XNode?)] = []
        while let found = rest.range(of: "\\[(foot|end)noteRef:[^\\]]*\\]", options: .regularExpression) {
            let mark = String(rest[found])
            let endnote = mark.hasPrefix("[endnote")
            let id = String(mark.dropFirst(endnote ? 12 : 13).dropLast())
            let name = endnote ? "endnoteReference" : "footnoteReference"
            let others: [XNode] = [body] + made.values.flatMap { $0 }
            let used = others.contains { holds($0, name, id: id) } || pieces.contains { $0.mark?.name == name && $0.mark?.attrs["id"] == id }
            let node: XNode? = used ? nil : XNode(paragraph.prefix + name, [paragraph.prefix + "id": id])
            pieces.append((text: String(rest[..<found.lowerBound]), mark: node))
            rest = String(rest[found.upperBound...])
            if let shown = rest.range(of: notes.reference(id: id, endnote: endnote)) { rest.removeSubrange(shown) }
        }
        pieces.append((text: rest, mark: nil))

        let pattern: XNode? = paragraph.child("r")
        paragraph.children.removeAll { $0.name == "r" }
        for piece in pieces {
            if !piece.text.isEmpty { appendRun(piece.text, to: paragraph, look: pattern?.child("rPr")) }
            if let mark = piece.mark {
                let raised = XNode(paragraph.prefix + "vertAlign", [paragraph.prefix + "val": "superscript"])
                let look = XNode(paragraph.prefix + "rPr", [:])
                look.children = [raised]
                let run = XNode(paragraph.prefix + "r", [:])
                run.children = [look, mark]
                paragraph.children.append(run)
            }
        }
    }

    /// A note mark that came from another paragraph (two joined ones) would be written as plain text: it is left out.
    private static func withoutForeignMarks(_ text: String, was old: String, notes: DocxParser.NoteTexts) -> String {
        var out = text
        for kind in ["foot", "end"] {
            var from = out.startIndex
            while let found = out.range(of: "\\[" + kind + "noteRef:[^\\]]*\\]", options: .regularExpression, range: from..<out.endIndex) {
                let mark = String(out[found])
                if old.contains(mark) {
                    from = found.upperBound
                    continue
                }
                let id = String(mark.dropFirst(kind.count + 9).dropLast())
                out.removeSubrange(found)
                if let shown = out.range(of: notes.reference(id: id, endnote: kind == "end")) { out.removeSubrange(shown) }
                from = out.startIndex
            }
        }
        return out
    }

    private static func holds(_ node: XNode, _ name: String, id: String) -> Bool {
        node.children.contains { ($0.name == name && $0.attrs["id"] == id) || holds($0, name, id: id) }
    }

    /// Adds a run. Without `look` it takes the one of the paragraph mark, as Word does for an empty line.
    private static func appendRun(_ text: String, to paragraph: XNode, look: XNode? = nil) {
        let run = XNode(paragraph.prefix + "r", [:])
        if let look {
            run.children.append(look.deepCopy())
        } else if let mark = paragraph.child("pPr")?.child("rPr")?.deepCopy() {
            mark.children.removeAll { ["ins", "del", "moveFrom", "moveTo", "rPrChange"].contains($0.name) }
            if !mark.children.isEmpty { run.children.append(mark) }
        }
        run.children += textNodes(text, prefix: paragraph.prefix)
        paragraph.children.append(run)
    }

    // MARK: Format bar

    private static let runOrder = ["rStyle", "rFonts", "b", "bCs", "i", "iCs", "caps", "smallCaps", "strike", "dstrike", "outline",
                                   "shadow", "emboss", "imprint", "noProof", "snapToGrid", "vanish", "webHidden", "color",
                                   "spacing", "w", "kern", "position", "sz", "szCs", "highlight", "u"]
    private static let paragraphOrder = ["pStyle", "keepNext", "keepLines", "pageBreakBefore", "framePr", "widowControl", "numPr",
                                         "suppressLineNumbers", "pBdr", "shd", "tabs", "suppressAutoHyphens", "kinsoku",
                                         "wordWrap", "overflowPunct", "topLinePunct", "autoSpaceDE", "autoSpaceDN", "bidi",
                                         "adjustRightInd", "snapToGrid", "spacing", "ind", "contextualSpacing",
                                         "mirrorIndents", "suppressOverlap", "jc"]

    /// The format bar styles the whole text of the editor: every paragraph of the body, not the tables.
    private static func apply(_ format: Format, to body: XNode) {
        if format == Format() { return }
        for paragraph in body.all("p") {
            let val = paragraph.prefix + "val"
            if let justify = format.justify {
                setProperty("jc", [val: justify], of: paragraph, in: "pPr", order: paragraphOrder)
            }
            for run in runs(of: paragraph) {
                if let bold = format.bold { setFlag("b", bold, of: run, val: val) }
                if let italic = format.italic { setFlag("i", italic, of: run, val: val) }
                if let size = format.fontSize, size > 0 {
                    setProperty("sz", [val: String(size * 2)], of: run, in: "rPr", order: runOrder)
                }
                if let underline = format.underline, underline || run.child("rPr")?.child("u") != nil {
                    setProperty("u", [val: underline ? "single" : "none"], of: run, in: "rPr", order: runOrder)
                }
            }
        }
    }

    private static func runs(of node: XNode) -> [XNode] {
        var out: [XNode] = []
        for child in node.children {
            if child.name == "r" {
                out.append(child)
            } else if ["hyperlink", "fldSimple", "ins", "smartTag", "sdt", "sdtContent"].contains(child.name) {
                out += runs(of: child)
            }
        }
        return out
    }

    private static func setFlag(_ name: String, _ on: Bool, of run: XNode, val: String) {
        if on {
            setProperty(name, [:], of: run, in: "rPr", order: runOrder)
        } else if run.child("rPr")?.child(name) != nil {
            setProperty(name, [val: "0"], of: run, in: "rPr", order: runOrder)
        }
    }

    /// Word wants the properties in a fixed order.
    private static func setProperty(_ name: String, _ attrs: [String: String], of owner: XNode, in group: String, order: [String]) {
        let properties: XNode
        if let found = owner.child(group) {
            properties = found
        } else {
            properties = XNode(owner.prefix + group, [:])
            owner.children.insert(properties, at: 0)
        }
        properties.children.removeAll { $0.name == name }
        let rank: Int = order.firstIndex(of: name) ?? order.count
        let at: Int = properties.children.firstIndex { (order.firstIndex(of: $0.name) ?? order.count) > rank } ?? properties.children.count
        properties.children.insert(XNode(owner.prefix + name, attrs), at: at)
    }

    // MARK: What changed inside a paragraph

    /// The characters `start..<end` of the old text are replaced by `text`.
    private struct Hunk {
        var start: Int
        var end: Int
        var text: [Unicode.Scalar]
    }

    private static let maxTokens = 3000

    /// The text in pieces: words, and every other character by itself.
    private static func tokens(_ text: [Unicode.Scalar]) -> [[Unicode.Scalar]] {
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

    /// The changes from one text to the other, in order.
    private static func hunks(from old: String, to new: String) -> [Hunk] {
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
        var i = 0
        var j = 0
        var place = 0
        while i < oldTokens.count || j < newTokens.count {
            var hunk = Hunk(start: place, end: place, text: [])
            while i < oldTokens.count && removed.contains(i) {
                place += oldTokens[i].count
                i += 1
            }
            hunk.end = place
            while j < newTokens.count && inserted.contains(j) {
                hunk.text.append(contentsOf: newTokens[j])
                j += 1
            }
            if hunk.end > hunk.start || !hunk.text.isEmpty { out.append(trimmed(hunk, old: a)) }
            if i < oldTokens.count && j < newTokens.count {
                place += oldTokens[i].count
                i += 1
                j += 1
            }
        }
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
}
