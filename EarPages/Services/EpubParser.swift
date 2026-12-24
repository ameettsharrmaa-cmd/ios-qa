import Foundation

struct EpubTocEntry: Equatable {
    let path: String
    let fragment: String?
    let title: String
    let depth: Int
}

/// Reads EPUB 2 and 3 books without copy protection: container.xml, the OPF spine, and the table of contents from
/// nav.xhtml or toc.ncx. Text is converted one file at a time.
final class EpubParser {
    let archive: EPZipArchive
    private(set) var title = ""
    private(set) var author = ""
    private(set) var language: String?
    /// Reading order, as full paths inside the archive.
    private(set) var spine: [String] = []
    private(set) var toc: [EpubTocEntry] = []
    private(set) var coverPath: String?
    /// Damaged files inside the book that had to be left out.
    private(set) var skippedFiles = 0

    private struct ManifestItem {
        let id: String
        let path: String
        let mediaType: String
        let properties: String

        var isHTML: Bool {
            if mediaType.contains("html") { return true }
            let ext = (path as NSString).pathExtension.lowercased()
            return ["xhtml", "html", "htm"].contains(ext)
        }
        var isImage: Bool { mediaType.hasPrefix("image/") && !mediaType.contains("svg") }
    }

    init(archive: EPZipArchive) throws {
        self.archive = archive
        if try Self.isProtected(archive) { throw EPImportError.protectedBook }
        try readPackage(at: try packagePath())
        if spine.isEmpty { throw EPImportError.damaged }
    }

    convenience init(url: URL) throws {
        do {
            try self.init(archive: EPZipArchive(url: url))
        } catch let error as EPZipError {
            throw error == .encrypted ? EPImportError.protectedBook : EPImportError.damaged
        }
    }

    // MARK: - Copy protection

    /// Font scrambling is allowed (it doesn't touch the text); any other encryption means DRM.
    static func isProtected(_ archive: EPZipArchive) throws -> Bool {
        for name in ["META-INF/rights.xml", "META-INF/license.lcpl", "META-INF/sinf.xml"]
        where archive.entry(named: name) != nil {
            return true
        }
        guard let data = try archive.data(named: "META-INF/encryption.xml") else { return false }
        let fontSchemes = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]
        var found = false
        MarkupScanner.scan(TextDecoding.utf8Bytes(data)) { event in
            if case .open(let name, let attributes, _) = event, name == "encryptionmethod" {
                if !fontSchemes.contains(attributes["algorithm"] ?? "") { found = true }
            }
        }
        return found
    }

    // MARK: - Package

    private func packagePath() throws -> String {
        var paths: [(path: String, isPackage: Bool)] = []
        if let data = try archive.data(named: "META-INF/container.xml") {
            MarkupScanner.scan(TextDecoding.utf8Bytes(data)) { event in
                if case .open(let name, let attributes, _) = event, name == "rootfile", let raw = attributes["full-path"],
                   let resolved = Self.resolve(raw, from: "") {
                    paths.append((resolved.path, attributes["media-type"] == "application/oebps-package+xml"))
                }
            }
        }
        let choice = paths.first { $0.isPackage } ?? paths.first
        if let choice, archive.entry(named: choice.path) != nil { return choice.path }
        // Some home-made books have no usable container file.
        if let opf = archive.entries.first(where: { $0.name.lowercased().hasSuffix(".opf") }) { return opf.name }
        throw EPImportError.damaged
    }

    private func readPackage(at path: String) throws {
        guard let data = try archive.data(named: path) else { throw EPImportError.damaged }
        let base = Self.directory(of: path)
        var items: [String: ManifestItem] = [:]
        var order: [ManifestItem] = []
        var refs: [(id: String, linear: Bool)] = []
        var ncxID: String?
        var coverID: String?
        var inMetadata = false
        var capturing: String?
        var texts: [String: String] = [:]

        MarkupScanner.scan(TextDecoding.utf8Bytes(data)) { event in
            switch event {
            case .open(let name, let attributes, let selfClosing):
                if name == "metadata" { inMetadata = !selfClosing }
                if inMetadata, !selfClosing, ["title", "creator", "language"].contains(name), texts[name] == nil {
                    capturing = name
                    texts[name] = ""
                }
                if name == "meta", attributes["name"]?.lowercased() == "cover" { coverID = attributes["content"] }
                if name == "item", let id = attributes["id"], let href = attributes["href"],
                   let resolved = Self.resolve(href, from: base) {
                    let item = ManifestItem(id: id, path: resolved.path,
                                            mediaType: (attributes["media-type"] ?? "").lowercased(),
                                            properties: (attributes["properties"] ?? "").lowercased())
                    items[id] = item
                    order.append(item)
                }
                if name == "spine" { ncxID = attributes["toc"] }
                if name == "itemref", let id = attributes["idref"] {
                    refs.append((id, attributes["linear"]?.lowercased() != "no"))
                }
            case .close(let name):
                if name == "metadata" { inMetadata = false }
                if name == capturing { capturing = nil }
            case .text(let s):
                if let key = capturing { texts[key, default: ""] += s }
            }
        }

        title = Self.collapsed(texts["title"] ?? "")
        author = Self.collapsed(texts["creator"] ?? "")
        let code = Self.collapsed(texts["language"] ?? "")
        language = code.count >= 2 ? code : nil

        let linear = refs.filter { $0.linear }
        for ref in linear.isEmpty ? refs : linear {
            if let item = items[ref.id], item.isHTML { spine.append(item.path) }
        }
        coverPath = findCover(items, order, coverID)
        readContents(items, order, ncxID)
    }

    private func findCover(_ items: [String: ManifestItem], _ order: [ManifestItem], _ coverID: String?) -> String? {
        let marked = order.first { $0.isImage && $0.properties.split(separator: " ").contains("cover-image") }
        if let marked { return marked.path }
        if let coverID, let item = items[coverID], item.isImage { return item.path }
        return order.first { $0.isImage && ($0.id + $0.path).lowercased().contains("cover") }?.path
    }

    // MARK: - Table of contents

    private func readContents(_ items: [String: ManifestItem], _ order: [ManifestItem], _ ncxID: String?) {
        if let nav = order.first(where: { $0.properties.split(separator: " ").contains("nav") }),
           let data = try? archive.data(named: nav.path) {
            toc = Self.parseNav(TextDecoding.utf8Bytes(data), base: Self.directory(of: nav.path))
        }
        guard toc.isEmpty else { return }
        let ncx = ncxID.flatMap { items[$0] } ?? order.first { $0.mediaType == "application/x-dtbncx+xml" }
        if let ncx, let data = try? archive.data(named: ncx.path) {
            toc = Self.parseNCX(TextDecoding.utf8Bytes(data), base: Self.directory(of: ncx.path))
        }
    }

    static func parseNav(_ bytes: [UInt8], base: String) -> [EpubTocEntry] {
        var lists: [(isToc: Bool, entries: [EpubTocEntry])] = []
        var inNav = false
        var depth = 0
        var href: String?
        var label = ""
        MarkupScanner.scan(bytes) { event in
            switch event {
            case .open(let name, let attributes, _):
                if name == "nav" {
                    let kind = attributes["epub:type"] ?? attributes["role"] ?? ""
                    lists.append((kind.contains("toc"), []))
                    inNav = true
                    depth = 0
                }
                guard inNav else { return }
                if name == "ol" { depth += 1 }
                if name == "a" { href = attributes["href"]; label = "" }
            case .close(let name):
                guard inNav else { return }
                if name == "nav" { inNav = false }
                if name == "ol" { depth -= 1 }
                if name == "a", let link = href {
                    let title = collapsed(label)
                    if !title.isEmpty, let target = resolve(link, from: base), !lists.isEmpty {
                        lists[lists.count - 1].entries.append(
                            EpubTocEntry(path: target.path, fragment: target.fragment, title: title, depth: depth))
                    }
                    href = nil
                }
            case .text(let s):
                if href != nil { label += s }
            }
        }
        return (lists.first { $0.isToc && !$0.entries.isEmpty } ?? lists.first { !$0.entries.isEmpty })?.entries ?? []
    }

    static func parseNCX(_ bytes: [UInt8], base: String) -> [EpubTocEntry] {
        var out: [EpubTocEntry] = []
        var depth = 0
        var inMap = false
        var inText = false
        var label = ""
        MarkupScanner.scan(bytes) { event in
            switch event {
            case .open(let name, let attributes, _):
                if name == "navmap" { inMap = true }
                guard inMap else { return }
                if name == "navpoint" { depth += 1; label = "" }
                if name == "text" { inText = true; label = "" }
                if name == "content", let src = attributes["src"], let target = resolve(src, from: base) {
                    let title = collapsed(label)
                    if !title.isEmpty {
                        out.append(EpubTocEntry(path: target.path, fragment: target.fragment, title: title, depth: depth))
                    }
                }
            case .close(let name):
                if name == "navmap" { inMap = false }
                if name == "navpoint" { depth -= 1 }
                if name == "text" { inText = false }
            case .text(let s):
                if inText { label += s }
            }
        }
        return out
    }

    // MARK: - Text

    /// Converts the book, one spine file at a time. `progress` gets 0...1.
    func writeChapters(to writer: ChapterWriter, progress: (Double) -> Void) throws {
        var byPath: [String: [EpubTocEntry]] = [:]
        for entry in toc where entry.depth <= 2 { byPath[entry.path, default: []].append(entry) }
        let inSpine = Set(spine)
        let useContents = byPath.keys.contains { inSpine.contains($0) }
        var section = 0
        for (i, path) in spine.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool { () throws -> Void in
                guard let data = readOrSkip(path) else { return }
                let entries = byPath[path] ?? []
                let page = MarkupText.convert(TextDecoding.utf8Bytes(data), anchors: Set(entries.compactMap(\.fragment)))
                guard !page.text.isEmpty else { return }
                if !useContents {
                    section += 1
                    try writer.begin(page.firstHeading ?? "Section \(section)")
                    try writer.append(page.text)
                } else {
                    try write(page, entries, to: writer)
                }
            }
            progress(Double(i + 1) / Double(spine.count))
        }
    }

    private func readOrSkip(_ path: String) -> Data? {
        if let data = try? archive.data(named: path) { return data }
        skippedFiles += 1
        return nil
    }

    private func write(_ page: MarkupText, _ entries: [EpubTocEntry], to writer: ChapterWriter) throws {
        let ns = page.text as NSString
        let cuts = Self.cuts(entries, anchors: page.anchors, length: ns.length)
        let first = cuts.first?.offset ?? ns.length
        if first > 0 {
            // Text before the first listed chapter belongs to whatever came before it.
            if !writer.hasOpenChapter { try writer.begin(page.firstHeading ?? "Opening pages") }
            try writer.append(ns.substring(to: first))
        }
        for (i, cut) in cuts.enumerated() {
            let end = i + 1 < cuts.count ? cuts[i + 1].offset : ns.length
            try writer.begin(cut.title)
            try writer.append(ns.substring(with: NSRange(location: cut.offset, length: end - cut.offset)))
        }
    }

    /// Where the listed chapters start inside one file. Entries at the same place are joined ("Part One · Chapter 1").
    static func cuts(_ entries: [EpubTocEntry], anchors: [String: Int], length: Int) -> [(offset: Int, title: String)] {
        var out: [(offset: Int, title: String)] = []
        var placed: [(order: Int, offset: Int, title: String)] = []
        for (order, entry) in entries.enumerated() {
            var offset = 0
            if let fragment = entry.fragment, let anchor = anchors[fragment] { offset = anchor }
            offset = min(max(offset, 0), length)
            placed.append((order: order, offset: offset, title: entry.title))
        }
        placed.sort { a, b in
            if a.offset != b.offset { return a.offset < b.offset }
            return a.order < b.order
        }
        for item in placed {
            if let last = out.last, last.offset == item.offset {
                if last.title != item.title { out[out.count - 1].title = last.title + " · " + item.title }
            } else {
                out.append((item.offset, item.title))
            }
        }
        return out
    }

    // MARK: - Paths

    static func directory(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// Resolves a link inside the archive. Returns nil for web links and anything that would leave the archive.
    static func resolve(_ href: String, from directory: String) -> (path: String, fragment: String?)? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains("://"), !trimmed.lowercased().hasPrefix("data:") else { return nil }
        var filePart = trimmed
        var fragment: String?
        if let hash = trimmed.firstIndex(of: "#") {
            filePart = String(trimmed[..<hash])
            let raw = String(trimmed[trimmed.index(after: hash)...])
            fragment = raw.isEmpty ? nil : (raw.removingPercentEncoding ?? raw)
        }
        let decoded = filePart.removingPercentEncoding ?? filePart
        guard !decoded.isEmpty, !decoded.contains("\\"), !decoded.contains("\0") else { return nil }
        var parts: [String] = decoded.hasPrefix("/") ? [] : directory.split(separator: "/").map(String.init)
        for piece in decoded.split(separator: "/") {
            if piece == "." { continue }
            if piece == ".." {
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            } else {
                parts.append(String(piece))
            }
        }
        guard !parts.isEmpty else { return nil }
        return (parts.joined(separator: "/"), fragment)
    }

    private static func collapsed(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
