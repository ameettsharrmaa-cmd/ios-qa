import Foundation
import PDFKit
import UIKit

struct DocItem: Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    let modified: Date
    let pageCount: Int
    let bytes: Int64
    let isLocked: Bool
}

/// What the free plan allows. Pure, tested.
enum FreePlan {
    static let documentLimit = 3

    static func canAdd(count: Int, isPro: Bool) -> Bool { isPro || count < documentLimit }
}

enum FileNames {
    /// Strips characters that aren't allowed in file names. Pure, tested.
    static func safe(_ raw: String) -> String {
        let cleaned = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let noExt = cleaned.lowercased().hasSuffix(".pdf") ? String(cleaned.dropLast(4)) : cleaned
        let trimmed = noExt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Document" : String(trimmed.prefix(80))
    }
}

/// PDFs live as plain files in Documents/PDFs (visible in the Files app). Everything stays on-device.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var docs: [DocItem] = []
    let dir: URL
    /// Set when changes couldn't be saved, so the user is told and can try again.
    @Published var showSaveError = false
    /// The same, shown on the tool sheet that is open in the editor.
    @Published var showSaveErrorInSheet = false
    /// What the editor has open above the page. An alert behind it could not appear.
    enum EditorCover { case none, toolSheet, other }
    var editorCover = EditorCover.none {
        didSet {
            guard editorCover != oldValue else { return }
            // The sheet closed before its alert was answered.
            if showSaveErrorInSheet { showSaveErrorInSheet = false; saveErrorDue = true }
            if saveErrorDue { announceSaveError() }
        }
    }
    private var saveErrorDue = false
    /// News about a PDF whose editor is already closed. Shown in the library.
    @Published var notice: String?
    /// The PDF that is open in the editor.
    var openDocument: URL?
    /// The newest contents of PDFs that couldn't be written. Kept until a save works.
    private var unsaved: [URL: Data] = [:]
    /// The files outside the app that PDFs were opened from.
    let originals: OriginalFiles

    init(directory: URL? = nil, arguments: [String] = ProcessInfo.processInfo.arguments) {
        originals = OriginalFiles(defaults: directory == nil ? .standard : nil)
        dir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PDFs", isDirectory: true)
        if arguments.contains("-resetData") {
            try? FileManager.default.removeItem(at: dir)
            SignatureStore.clear()
            originals.forgetAll()
            if directory == nil { UserDefaults.standard.removeObject(forKey: AutoFill.key) }
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
        if arguments.contains("-sampleData") && docs.isEmpty { addSamples() }
        if arguments.contains("-formSample") && docs.isEmpty {
            let form = SampleDocuments.printedForm()
            _ = save(form.data, name: form.name)
        }
        // First launch: three sample PDFs, so the app does not open on an empty screen.
        // Once only: when the user deletes them they stay gone.
        if directory == nil {
            let defaults = UserDefaults.standard
            if docs.isEmpty, !arguments.contains("-resetData"), !defaults.bool(forKey: Self.samplesSeededKey) { addSamples() }
            defaults.set(true, forKey: Self.samplesSeededKey)
        }
        #if DEBUG
        // Store screenshots: a tidy handwritten-looking signature, so nobody has to draw one with test taps.
        if arguments.contains("-sampleSignature") { SignatureStore.save(.sample) }
        // UI tests: files to import at launch, one path per line.
        if directory == nil, let paths = ProcessInfo.processInfo.environment["QA_FILES"] {
            for path in paths.split(separator: "\n") {
                importFile(URL(fileURLWithPath: String(path)),
                           isOriginal: ProcessInfo.processInfo.environment["QA_LINK"] != nil)
            }
        }
        #endif
    }

    static let samplesSeededKey = "samplesSeeded"

    /// Adds the three sample PDFs drawn in code.
    func addSamples() {
        for sample in SampleDocuments.all() { save(sample.data, name: sample.name) }
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        docs = files.filter { $0.pathExtension.lowercased() == "pdf" }.map { url in
            let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let pdf = PDFDocument(url: url)
            let locked = pdf?.isLocked ?? false
            return DocItem(url: url, modified: v?.contentModificationDate ?? Date(),
                           pageCount: locked ? 0 : (pdf?.pageCount ?? 0),
                           bytes: Int64(v?.fileSize ?? 0), isLocked: locked)
        }
        .sorted { $0.modified > $1.modified }
    }

    /// Saves PDF data under a unique, filesystem-safe name and returns the new file's URL.
    @discardableResult
    func save(_ data: Data, name: String) -> URL? {
        let url = uniqueURL(for: name)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            originals.forget(url)
            reload()
            return url
        } catch {
            return nil
        }
    }

    /// false = the file could not be written (for example, no space left).
    @discardableResult
    func overwrite(_ url: URL, with data: Data) -> Bool {
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            return false
        }
        unsaved[url] = nil
        originals.markEdited(url)
        reload()
        return true
    }

    /// Keeps changes that couldn't be written, and tells the user once other alerts have closed.
    func keepUnsaved(_ data: Data, for url: URL) {
        unsaved[url] = data
        showSaveError = false
        showSaveErrorInSheet = false
        saveErrorDue = true
        announceSaveError()
    }

    private func announceSaveError() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard saveErrorDue, editorCover != .other else { return } // tried again when that has closed
            saveErrorDue = false
            guard !unsaved.isEmpty else { return }
            if editorCover == .toolSheet { showSaveErrorInSheet = true } else { showSaveError = true }
        }
    }

    func unsavedData(for url: URL) -> Data? { unsaved[url] }

    /// Tries again after a failed save. Does nothing when everything is saved.
    func retrySave() {
        for (url, data) in unsaved {
            if overwrite(url, with: data) { sendDueUpdate(url) } else { keepUnsaved(data, for: url) }
        }
    }

    /// Sends changes the original missed, if the user allowed updates.
    func sendDueUpdate(_ url: URL) {
        guard originals.updateDue(url) else { return }
        Task { @MainActor in
            if let problem = await originals.update(url)?.problem { notice = problem }
        }
    }

    /// The library PDF for a file that needs no import: it lives in the library, or was opened before.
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

    /// Remembers where the user saved a PDF, so later changes can go there too (after asking).
    func linkSaved(_ document: URL, to place: URL, contents: Data) {
        guard originals.link(for: document) == nil, !place.isInAppDocuments else { return }
        let scoped = place.startAccessingSecurityScopedResource()
        defer { if scoped { place.stopAccessingSecurityScopedResource() } }
        originals.link(document, to: place, contents: contents)
    }

    /// Copies a PDF picked in Files (or opened from another app) into the library. One opened from another
    /// folder stays linked to its original (`isOriginal` forces that in tests).
    @discardableResult
    func importFile(_ url: URL, isOriginal: Bool = false) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), PDFDocument(data: data) != nil else { return nil }
        guard let saved = save(data, name: url.deletingPathExtension().lastPathComponent) else { return nil }
        // "Open in" copies land in Documents/Inbox: don't leave a duplicate behind.
        if url.isInboxCopy { try? FileManager.default.removeItem(at: url) }
        if isOriginal || (scoped && !url.isInAppDocuments) { originals.link(saved, to: url, contents: data) }
        return saved
    }

    @discardableResult
    func duplicate(_ item: DocItem) -> URL? {
        guard let data = try? Data(contentsOf: item.url) else { return nil }
        return save(data, name: item.name + " copy")
    }

    /// false = the file could not be renamed.
    @discardableResult
    func rename(_ item: DocItem, to newName: String) -> Bool {
        // An empty name keeps the old one.
        guard !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              FileNames.safe(newName) != item.name else { return true }
        let target = uniqueURL(for: newName)
        let moved = (try? FileManager.default.moveItem(at: item.url, to: target)) != nil
        if moved {
            originals.moved(item.url, to: target)
            unsaved[target] = unsaved.removeValue(forKey: item.url)
        }
        reload()
        return moved
    }

    func delete(_ item: DocItem) {
        try? FileManager.default.removeItem(at: item.url)
        originals.forget(item.url)
        unsaved[item.url] = nil
        reload()
    }

    func uniqueURL(for name: String) -> URL {
        let base = FileNames.safe(name)
        var candidate = dir.appendingPathComponent(base).appendingPathExtension("pdf")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension("pdf")
            n += 1
        }
        return candidate
    }
}
