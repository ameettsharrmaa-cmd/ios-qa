import Foundation

/// A picture of a Word file, with the size it has on the page.
struct DocxPicture: Equatable {
    /// The part that holds it ("word/media/image1.png"), or a name of its own for a picture that is not saved yet.
    let name: String
    let data: Data
    let widthPt: Double
    let heightPt: Double

    /// The bytes of a part do not change while a file is open.
    static func == (a: DocxPicture, b: DocxPicture) -> Bool {
        a.name == b.name && a.widthPt == b.widthPt && a.heightPt == b.heightPt && a.data.count == b.data.count
    }
}

/// Finds the pictures in the text of a Word file.
struct DocxPictures {
    private let package: OfficePackage
    private let targets: [String: String]

    init(_ package: OfficePackage, main: String) {
        self.package = package
        targets = package.relationships(of: main)
    }

    /// The pictures of a paragraph in their order: those before its first text, and the others.
    func pictures(in paragraph: XNode) -> (before: [DocxPicture], after: [DocxPicture]) {
        var before: [DocxPicture] = []
        var after: [DocxPicture] = []
        var seenText = false
        for item in Docx.runs(of: paragraph) {
            for child in item.run.children {
                if child.name == "t" && !child.text.trimmingCharacters(in: .whitespaces).isEmpty { seenText = true }
                let found = pictures(ofChild: child)
                if seenText { after.append(contentsOf: found) } else { before.append(contentsOf: found) }
            }
        }
        return (before: before, after: after)
    }

    /// The pictures in all paragraphs below a node, for the cells of a table.
    func pictures(below node: XNode) -> [DocxPicture] {
        var out: [DocxPicture] = []
        for paragraph in node.descendants("p") {
            let found = pictures(in: paragraph)
            out.append(contentsOf: found.before + found.after)
        }
        return out
    }

    private func pictures(ofChild child: XNode) -> [DocxPicture] {
        switch child.name {
        case "drawing":
            // One size for the whole drawing; a group of pictures shares it.
            let extent = child.first("extent")
            let width: Double = (Double(extent?.attr("cx") ?? "") ?? 0) / 12700
            let height: Double = (Double(extent?.attr("cy") ?? "") ?? 0) / 12700
            return child.descendants("blip").compactMap { picture($0.attr("embed"), width: width, height: height) }
        case "pict", "object":
            // The old way (VML): the size is in the style text of the shape.
            let style: String = child.first("shape")?.attr("style") ?? ""
            let width: Double = DocxPictures.points(style, "width")
            let height: Double = DocxPictures.points(style, "height")
            return child.descendants("imagedata").compactMap { picture($0.attr("id"), width: width, height: height) }
        case "AlternateContent":
            // The same drawing in two versions: the first one that has a picture.
            for version in child.children {
                let found: [DocxPicture] = version.children.flatMap { pictures(ofChild: $0) }
                if !found.isEmpty { return found }
            }
            return []
        default:
            return []
        }
    }

    private func picture(_ id: String?, width: Double, height: Double) -> DocxPicture? {
        guard let id, let path = targets[id], let data = package.files[path] else { return nil }
        return DocxPicture(name: path, data: data, widthPt: width, heightPt: height)
    }

    /// "width:120pt;height:1in" -> 120 for "width".
    static func points(_ style: String, _ name: String) -> Double {
        for part in style.components(separatedBy: ";") {
            let pair = part.components(separatedBy: ":")
            guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces) == name else { continue }
            let value: String = pair[1].trimmingCharacters(in: .whitespaces)
            let number: Double = Double(value.filter { $0.isNumber || $0 == "." }) ?? 0
            if value.hasSuffix("in") { return number * 72 }
            if value.hasSuffix("cm") { return number * 72 / 2.54 }
            if value.hasSuffix("mm") { return number * 72 / 25.4 }
            if value.hasSuffix("px") { return number * 0.75 }
            return number
        }
        return 0
    }
}
