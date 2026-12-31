import Foundation

/// Adds, copies, deletes and moves whole slides in the parts of a .pptx file. Everything that names a slide is
/// kept in step: the slide list, relationships, content types, sections, custom shows and speaker notes.
enum PptxArranger {
    private static let relBase = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    private static let slideType = "application/vnd.openxmlformats-officedocument.presentationml.slide+xml"

    // MARK: Reading

    /// True when the file has a complete list of its slides, which every change here needs.
    static func canArrange(_ package: OfficePackage) -> Bool {
        let part = Pptx.presentationPart(package)
        guard let root = package.tree(part), let list = root.child("sldIdLst") else { return false }
        let entries = list.all("sldId")
        if entries.isEmpty { return false }
        let rels = package.relationships(of: part)
        for entry in entries {
            guard let id = entry.attr("id", qualifiedPrefix: "r"), let path = rels[id], package.has(path) else { return false }
        }
        return true
    }

    /// The parts a part points to with relationships of this kind ("slideLayout", "notesSlide" …).
    private static func related(_ package: OfficePackage, _ part: String, kind: String) -> [String] {
        guard let root = package.tree(OfficePackage.relsPath(for: part)) else { return [] }
        var out: [String] = []
        for rel in root.all("Relationship") where relationKind(rel) == kind && rel.attr("TargetMode") != "External" {
            if let target = rel.attr("Target") { out.append(OfficePackage.resolve(target, from: part)) }
        }
        return out
    }

    /// The last word of a relationship's type.
    private static func relationKind(_ rel: XNode) -> String {
        let type: String = rel.attr("Type") ?? ""
        return type.components(separatedBy: "/").last ?? ""
    }

    /// "../slideLayouts/slideLayout1.xml" for a slide that points to a layout.
    static func relativeTarget(from part: String, to path: String) -> String {
        var from: [String] = part.components(separatedBy: "/")
        from.removeLast()
        var to: [String] = path.components(separatedBy: "/")
        while let a = from.first, let b = to.first, a == b, to.count > 1 {
            from.removeFirst()
            to.removeFirst()
        }
        let up: [String] = Array(repeating: "..", count: from.count)
        return (up + to).joined(separator: "/")
    }

    // MARK: Changes

    /// Puts an empty slide (a title and a text box) after the slide at `index`. Returns its part.
    static func add(_ package: inout OfficePackage, after index: Int) -> String? {
        let paths = Pptx.slidePaths(package)
        guard index >= 0, index < paths.count, let anchorLayout = related(package, paths[index], kind: "slideLayout").first else { return nil }
        // "Title and Content" of the same design, else the layout of the slide before.
        var layout = anchorLayout
        if let master = related(package, anchorLayout, kind: "slideMaster").first {
            for candidate in related(package, master, kind: "slideLayout") {
                if let root = package.tree(candidate), root.attr("type") == "obj" {
                    layout = candidate
                    break
                }
            }
        }
        var width = 9144000
        var height = 6858000
        if let size = package.tree(Pptx.presentationPart(package))?.child("sldSz") {
            width = Int(size.attr("cx") ?? "") ?? width
            height = Int(size.attr("cy") ?? "") ?? height
        }
        let frame = placeholders(of: package.tree(layout))
        let path = freePath(package, like: paths[index])
        package.set(path, PptxBuilder.emptySlide(title: frame.title, body: frame.body, width: width, height: height))
        _ = package.addRelationship(to: path, type: relBase + "slideLayout", target: relativeTarget(from: path, to: layout))
        package.addOverrideContentType(part: path, type: slideType)
        guard list(path, in: &package, after: index) else { return nil }
        return path
    }

    /// Puts a copy of the slide at `index` right after it. Pictures are shared with the first slide; charts and
    /// other embedded parts get their own copy. Speaker notes and comments are not copied.
    static func duplicate(_ package: inout OfficePackage, at index: Int) -> String? {
        let paths = Pptx.slidePaths(package)
        guard index >= 0, index < paths.count, let path = copyPart(&package, paths[index], depth: 0) else { return nil }
        guard list(path, in: &package, after: index) else { return nil }
        return path
    }

    /// Deletes the slide at `index`. The last slide of a presentation stays.
    static func delete(_ package: inout OfficePackage, at index: Int) -> Bool {
        let part = Pptx.presentationPart(package)
        let paths = Pptx.slidePaths(package)
        guard paths.count > 1, index >= 0, index < paths.count else { return false }
        guard let root = package.tree(part), let slideList = root.child("sldIdLst") else { return false }
        let entries = slideList.all("sldId")
        guard index < entries.count, let relID = entries[index].attr("id", qualifiedPrefix: "r") else { return false }
        let number: String = entries[index].qualifiedAttrs["id"] ?? ""
        slideList.remove(entries[index])
        for section in root.descendants("section") {
            guard let sectionList = section.child("sldIdLst") else { continue }
            sectionList.children.removeAll { $0.qualifiedAttrs["id"] == number }
        }
        for show in root.child("custShowLst")?.all("custShow") ?? [] {
            guard let showList = show.child("sldLst") else { continue }
            showList.children.removeAll { $0.attr("id", qualifiedPrefix: "r") == relID }
        }
        package.set(part, tree: root)
        package.removeRelationship(relID, of: part)

        let path = paths[index]
        // Another slide may have a link to this one: then the part has to stay, or that link would be broken.
        for other in paths where other != path {
            if related(package, other, kind: "slide").contains(path) { return true }
        }
        for notes in related(package, path, kind: "notesSlide") { package.removePart(notes) }
        package.removePart(path)
        return true
    }

    /// Changes the places of the slides at `index` and `index + 1`.
    static func swapWithNext(_ package: inout OfficePackage, at index: Int) -> Bool {
        let part = Pptx.presentationPart(package)
        guard let root = package.tree(part), let slideList = root.child("sldIdLst") else { return false }
        let entries = slideList.all("sldId")
        guard index >= 0, index + 1 < entries.count else { return false }
        guard let a = slideList.index(of: entries[index]), let b = slideList.index(of: entries[index + 1]) else { return false }
        slideList.children.swapAt(a, b)
        // The sections keep their sizes; the two slides change places in them too.
        let first: String = entries[index].qualifiedAttrs["id"] ?? ""
        let second: String = entries[index + 1].qualifiedAttrs["id"] ?? ""
        for section in root.descendants("section") {
            for entry in section.child("sldIdLst")?.all("sldId") ?? [] {
                if entry.qualifiedAttrs["id"] == first {
                    entry.qualifiedAttrs["id"] = second
                } else if entry.qualifiedAttrs["id"] == second {
                    entry.qualifiedAttrs["id"] = first
                }
            }
        }
        package.set(part, tree: root)
        return true
    }

    // MARK: Helpers

    /// Writes a new slide part into the slide list, after the slide at `index`.
    private static func list(_ path: String, in package: inout OfficePackage, after index: Int) -> Bool {
        let part = Pptx.presentationPart(package)
        let relID = package.addRelationship(to: part, type: relBase + "slide", target: relativeTarget(from: part, to: path))
        guard let root = package.tree(part), let slideList = root.child("sldIdLst") else { return false }
        let entries = slideList.all("sldId")
        guard index < entries.count, let at = slideList.index(of: entries[index]) else { return false }

        // Slide numbers start at 256 and stay below 2147483648.
        var used: Set<Int> = []
        for entry in entries { used.insert(Int(entry.qualifiedAttrs["id"] ?? "") ?? 0) }
        var number: Int = max(used.max() ?? 255, 255) + 1
        if number >= 2147483648 {
            number = 256
            while used.contains(number) { number += 1 }
        }
        // The prefix this file uses for relationship ids, nearly always "r:".
        var relKey = "r:id"
        for key in entries[index].qualifiedAttrs.keys where key.contains(":") && XNode.localName(key) == "id" { relKey = key }
        let entry = XNode(entries[index].prefix + "sldId", ["id": String(number), relKey: relID])
        slideList.children.insert(entry, at: at + 1)

        let anchor: String = entries[index].qualifiedAttrs["id"] ?? ""
        for section in root.descendants("section") {
            guard let sectionList = section.child("sldIdLst") else { continue }
            for (i, node) in sectionList.children.enumerated() where node.qualifiedAttrs["id"] == anchor {
                sectionList.children.insert(XNode(node.prefix + "sldId", ["id": String(number)]), at: i + 1)
                break
            }
        }
        package.set(part, tree: root)
        return true
    }

    /// A free name in the same folder: "slide1.xml" -> "slide4.xml".
    private static func freePath(_ package: OfficePackage, like path: String) -> String {
        let ns = path as NSString
        let folder: String = ns.deletingLastPathComponent
        let ext: String = ns.pathExtension
        var base: String = (ns.lastPathComponent as NSString).deletingPathExtension
        while let last = base.last, last.isNumber { base.removeLast() }
        if base.isEmpty { base = "part" }
        var n = 1
        while true {
            let name: String = base + String(n) + (ext.isEmpty ? "" : "." + ext)
            let candidate: String = folder.isEmpty ? name : folder + "/" + name
            if !package.has(candidate) { return candidate }
            n += 1
        }
    }

    /// Parts that may be used by several slides at once.
    private static let sharedKinds: Set<String> = [
        "image", "media", "video", "audio", "hyperlink", "slide", "slideLayout", "slideMaster", "theme", "notesMaster", "font",
    ]
    /// Parts that belong to one slide only and are not copied.
    private static let droppedKinds: Set<String> = ["notesSlide", "comments"]

    /// Copies a part, and with it the parts only it may use. The copy lies in the same folder.
    private static func copyPart(_ package: inout OfficePackage, _ path: String, depth: Int) -> String? {
        guard let bytes = package.files[path] else { return nil }
        let copy = freePath(package, like: path)
        package.set(copy, bytes)
        if let types = package.tree("[Content_Types].xml") {
            for item in types.all("Override") where item.attr("PartName") == "/" + path {
                package.addOverrideContentType(part: copy, type: item.attr("ContentType") ?? "")
            }
        }
        guard let rels = package.tree(OfficePackage.relsPath(for: path)) else { return copy }
        rels.children.removeAll { droppedKinds.contains(relationKind($0)) }
        for rel in rels.all("Relationship") {
            if rel.attr("TargetMode") == "External" || sharedKinds.contains(relationKind(rel)) { continue }
            guard depth < 4, let target = rel.attr("Target") else { continue }
            guard let made = copyPart(&package, OfficePackage.resolve(target, from: path), depth: depth + 1) else { continue }
            rel.setAttr("Target", relativeTarget(from: copy, to: made))
        }
        package.set(OfficePackage.relsPath(for: copy), tree: rels)
        return copy
    }

    /// The title and text placeholders of a layout, when it has both: a new slide then takes its look from them.
    private static func placeholders(of layout: XNode?) -> (title: [String: String]?, body: [String: String]?) {
        guard let layout else { return (title: nil, body: nil) }
        var title: [String: String]?
        var body: [String: String]?
        for shape in Pptx.textShapes(layout) {
            guard let ph = shape.child("nvSpPr")?.child("nvPr")?.child("ph") else { continue }
            var kept: [String: String] = [:]
            for key in ["type", "idx", "orient", "sz"] {
                if let value = ph.attr(key) { kept[key] = value }
            }
            let type: String = kept["type"] ?? "obj"
            if type == "title" || type == "ctrTitle" {
                if title == nil { title = kept }
            } else if type == "obj" || type == "body" {
                if body == nil { body = kept }
            }
        }
        if title == nil || body == nil { return (title: nil, body: nil) }
        return (title: title, body: body)
    }
}
