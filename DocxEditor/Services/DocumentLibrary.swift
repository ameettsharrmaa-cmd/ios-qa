import Foundation
import SwiftUI

struct DocItem: Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    let modified: Date
    let bytes: Int64
}

struct DocSummary: Equatable, Sendable {
    let words: Int
    let snippet: String
}

/// .docx files live as plain files in Documents/My Documents (visible in the Files app).
/// Everything stays on-device.
@MainActor
final class DocumentLibrary: ObservableObject {
    static let freeLimit = 3

    @Published private(set) var docs: [DocItem] = []
    /// A file handed to the app through "Open in" / AirDrop, waiting to be imported.
    @Published var incoming: URL?
    let dir: URL
    /// Summaries already read, so switching tabs doesn't parse every (possibly huge) file again.
    /// Page size, margins, headers and footers of files opened from elsewhere, put back on every save.
    private var pageSetups: [URL: DocxPageSetup] = [:]
    /// The files the open documents were read from: what isn't edited is saved exactly as it was.
    private var sources: [URL: DocxSource] = [:]
    /// The last documents opened. Older ones are closed, so what was kept for them can go.
    private var recent: [URL] = []
    /// The newest text of documents that couldn't be written. Kept until a save works.
    @Published private(set) var unsaved: [URL: NSAttributedString] = [:]
    /// Set when changes couldn't be saved, so the user is told and can try again.
    @Published var showSaveError = false
    /// News about a document whose editor is already closed. Shown in the library.
    @Published var notice: String?
    /// The document that is open in the editor.
    var openDocument: URL?
    private var summaries: [URL: (modified: Date, value: DocSummary)] = [:]

    /// The files outside the app that documents were opened from.
    let originals: OriginalFiles

    init(directory: URL? = nil) {
        originals = OriginalFiles(defaults: directory == nil ? .standard : nil)
        dir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("My Documents", isDirectory: true)
        let args = ProcessInfo.processInfo.arguments
        if directory == nil && args.contains("-resetData") {
            try? FileManager.default.removeItem(at: dir)
            originals.forgetAll()
            UserDefaults.standard.removeObject(forKey: "librarySort")
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
        if directory == nil && args.contains("-sampleData") && docs.isEmpty { seedSamples() }
        #if DEBUG
        // UI tests: files to import at launch, one path per line.
        if directory == nil, let paths = ProcessInfo.processInfo.environment["QA_FILES"] {
            for path in paths.split(separator: "\n") {
                _ = importFile(URL(fileURLWithPath: String(path)),
                               isOriginal: ProcessInfo.processInfo.environment["QA_LINK"] != nil)
            }
        }
        #endif
    }

    func reload() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? []
        docs = files.filter { $0.pathExtension.lowercased() == "docx" }.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return DocItem(url: url, modified: values?.contentModificationDate ?? Date(),
                           bytes: Int64(values?.fileSize ?? 0))
        }
        .sorted { $0.modified > $1.modified }
    }

    @discardableResult
    func create(name: String, model: DocxModel) -> URL? {
        let url = uniqueURL(for: name)
        do {
            try DocxWriter.write(model).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            originals.forget(url)
            reload()
            return url
        } catch {
            return nil
        }
    }

    /// Converts the editor's text to .docx and writes it in place. If that fails the text is kept, and
    /// with `ask` the user is asked to try again.
    @discardableResult
    func save(_ text: NSAttributedString, to url: URL, ask: Bool = true) -> Bool {
        if write(text, to: url) {
            if unsaved[url] != nil { unsaved[url] = nil }
            return true
        }
        unsaved[url] = text
        guard ask else { return false }
        showSaveError = false
        Task { @MainActor in
            // An alert can't open while another one or a sheet is still closing.
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !unsaved.isEmpty { showSaveError = true }
        }
        return false
    }

    /// Tries again after a failed save. Does nothing when everything is saved.
    func retrySave() {
        for (url, text) in unsaved { save(text, to: url) }
    }

    private func write(_ text: NSAttributedString, to url: URL) -> Bool {
        let model = DocxAttributed.model(from: text)
        // Never take the source from the text itself: it may have been pasted from another document.
        if let source = sources[url] { return store(source.write(model), at: url) }
        if pageSetups[url] == nil, let current = try? Data(contentsOf: url), let entries = try? DocxReader.unzip(current) {
            pageSetups[url] = DocxPageSetup.read(entries: entries)
        }
        return store(DocxWriter.write(model, setup: pageSetups[url]), at: url)
    }

    private func store(_ data: Data, at url: URL) -> Bool {
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            originals.markEdited(url)
            reload()
            return true
        } catch {
            return false
        }
    }

    func load(_ url: URL) throws -> NSAttributedString {
        // Changes that couldn't be written yet are newer than the file.
        if let waiting = unsaved[url] {
            recent = Array((recent.filter { $0 != url } + [url]).suffix(2))
            return waiting
        }
        let entries = try DocxReader.unzip(try Data(contentsOf: url))
        let model = try DocxReader.read(entries: entries)
        pageSetups[url] = DocxPageSetup.read(entries: entries)
        let text = DocxAttributed.attributedString(from: model)
        DocxSource.remember(DocxAttributed.model(from: text))
        sources[url] = DocxSource.of(model)
        // The editor being left may still save after the next one has opened.
        recent = Array((recent.filter { $0 != url } + [url]).suffix(2))
        sources = sources.filter { recent.contains($0.key) || unsaved[$0.key] != nil }
        pageSetups = pageSetups.filter { recent.contains($0.key) || unsaved[$0.key] != nil }
        return text
    }

    /// The library document for a file that needs no import: it lives in the library, or was opened before.
    func existing(_ source: URL) -> URL? {
        if source.isInAppDocuments {
            let own = dir.appendingPathComponent(source.lastPathComponent)
            let same = own.resolvingSymlinksInPath().path == source.resolvingSymlinksInPath().path
            return same && FileManager.default.fileExists(atPath: own.path) ? own : nil
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: source),
              let name = originals.documentName(for: source, contents: data) else { return nil }
        let document = dir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: document.path) ? document : nil
    }

    /// Remembers where the user saved a document, so later changes can go there too (after asking).
    func linkSaved(_ document: URL, to place: URL) {
        guard originals.link(for: document) == nil, !place.isInAppDocuments,
              let data = try? Data(contentsOf: document) else { return }
        let scoped = place.startAccessingSecurityScopedResource()
        defer { if scoped { place.stopAccessingSecurityScopedResource() } }
        originals.link(document, to: place, contents: data)
    }

    /// Copies a .docx (validated) or a .txt (converted) into the library. A .docx opened from another folder
    /// stays linked to its original (`isOriginal` forces that in tests).
    func importFile(_ source: URL, isOriginal: Bool = false) -> URL? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: source) else { return nil }
        let output: Data
        if source.pathExtension.lowercased() == "docx" {
            guard (try? DocxReader.read(data)) != nil else { return nil }
            output = data
        } else if let text = Self.plainText(data) {
            output = DocxWriter.write(DocBuilder.plain(text))
        } else {
            return nil
        }
        let destination = uniqueURL(for: source.deletingPathExtension().lastPathComponent)
        do {
            try output.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return nil
        }
        // "Open in" copies land in Documents/Inbox: don't leave a duplicate behind.
        if source.isInboxCopy { try? FileManager.default.removeItem(at: source) }
        originals.forget(destination)
        if isOriginal || (scoped && !source.isInAppDocuments), source.pathExtension.lowercased() == "docx" {
            originals.link(destination, to: source, contents: data)
        }
        reload()
        return destination
    }

    /// The words of a .txt file. Text saved as "Unicode" on Windows starts with a two-byte mark. Pure, tested.
    nonisolated static func plainText(_ data: Data) -> String? {
        let start = Array(data.prefix(2))
        if start == [0xFF, 0xFE] || start == [0xFE, 0xFF], let text = String(data: data, encoding: .utf16) { return text }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    @discardableResult
    func rename(_ item: DocItem, to newName: String) -> URL? {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.safeName(trimmed) != item.name else { return nil }
        let target = uniqueURL(for: trimmed)
        do {
            try FileManager.default.moveItem(at: item.url, to: target)
            originals.moved(item.url, to: target)
            sources[target] = sources.removeValue(forKey: item.url)
            pageSetups[target] = pageSetups.removeValue(forKey: item.url)
            if let waiting = unsaved.removeValue(forKey: item.url) { unsaved[target] = waiting }
            recent = recent.map { $0 == item.url ? target : $0 }
            reload()
            return target
        } catch {
            return nil
        }
    }

    @discardableResult
    func duplicate(_ item: DocItem) -> URL? {
        let target = uniqueURL(for: item.name + " copy")
        do {
            try FileManager.default.copyItem(at: item.url, to: target)
            originals.forget(target)
            reload()
            return target
        } catch {
            return nil
        }
    }

    func delete(_ item: DocItem) {
        try? FileManager.default.removeItem(at: item.url)
        originals.forget(item.url)
        sources[item.url] = nil
        unsaved[item.url] = nil
        pageSetups[item.url] = nil
        reload()
    }

    func uniqueURL(for name: String) -> URL {
        let base = Self.safeName(name)
        var candidate = dir.appendingPathComponent(base).appendingPathExtension("docx")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension("docx")
            n += 1
        }
        return candidate
    }

    /// Strips characters that aren't allowed in file names. Pure, tested.
    nonisolated static func safeName(_ raw: String) -> String {
        let cleaned = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let noExt = cleaned.lowercased().hasSuffix(".docx") ? String(cleaned.dropLast(5)) : cleaned
        let result = noExt.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? "Document" : String(result.prefix(80))
    }

    /// Word count and a short preview, read off the main thread by the library rows.
    nonisolated static func summary(of url: URL) -> DocSummary? {
        guard let data = try? Data(contentsOf: url), let model = try? DocxReader.read(data) else { return nil }
        let text = model.plainText
        let snippet = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .joined(separator: " · ")
        return DocSummary(words: TextTools.wordCount(text), snippet: String(snippet.prefix(160)))
    }

    /// Cached until the file changes; read off the main thread.
    func summary(for doc: DocItem) async -> DocSummary? {
        if let hit = summaries[doc.url], hit.modified == doc.modified { return hit.value }
        let url = doc.url
        let value = await Task.detached(priority: .utility) { DocumentLibrary.summary(of: url) }.value
        if let value { summaries[url] = (modified: doc.modified, value: value) }
        return value
    }

    /// Demo documents for first-run QA and screenshots.
    private func seedSamples() {
        let samples: [(String, DocTemplate)] = [
            ("Cover Letter", .letter),
            ("Project Kickoff Notes", .meetingNotes),
            ("Quarterly Report", .report),
        ]
        let now = Date()
        for (i, sample) in samples.enumerated() {
            guard let url = create(name: sample.0, model: sample.1.model(date: now)) else { continue }
            let stamp = now.addingTimeInterval(TimeInterval((i - samples.count) * 3600))
            try? FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        }
        reload()
    }
}
