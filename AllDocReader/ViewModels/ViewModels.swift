import Foundation
import PDFKit
import SwiftUI
import UIKit

/// Base of the view models: where their short messages (the Android snackbars and toasts) go.
@MainActor
class NotifyingModel: ObservableObject {
    /// Shows a message to the user. Set by the app model.
    var notify: (String) -> Void = { _ in }
    /// Opens the paywall. Set by the app model.
    var requireSubscription: () -> Void = {}
    private(set) var lastMessage: String?

    func say(_ text: String) {
        lastMessage = text
        notify(text)
    }
}

// MARK: Opening documents

enum DocUiState: Equatable {
    case idle
    case loading
    /// A PDF: shown page by page.
    case ready(OpenedDoc)
    case readyContent(OpenedDoc, DocumentContent)
    case readyWorkbook(OpenedDoc, WorkbookContent)
    case readySlides(OpenedDoc, SlidesContent)
    case error(String)

    var doc: OpenedDoc? {
        switch self {
        case .ready(let doc): return doc
        case .readyContent(let doc, _): return doc
        case .readyWorkbook(let doc, _): return doc
        case .readySlides(let doc, _): return doc
        case .idle, .loading, .error: return nil
        }
    }
}

enum DocumentLoadError: LocalizedError {
    case noRenderer(DocFormat)

    var errorDescription: String? {
        switch self {
        case .noRenderer(let format): return "No renderer for \(format.rawValue) yet"
        }
    }
}

/// What a file turned out to be once it was read.
enum LoadedDocument {
    case pdf(PDFDocument)
    case content(DocumentContent)
    case workbook(WorkbookContent)
    case slides(SlidesContent)
    /// An old binary Office file (.doc / .xls / .ppt): it is rendered to PDF pages by the caller.
    case legacy
}

/// Picks the reader for a file (the Android RendererFactory + DocumentRepository). No UI, usable off the main thread.
enum DocumentLoader {
    static func isLegacyOffice(_ data: Data) -> Bool {
        [UInt8](data.prefix(8)).starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
    }

    static func load(_ url: URL) throws -> (format: DocFormat, document: LoadedDocument, pageCount: Int) {
        let format = DocFormat.fromName(url.lastPathComponent)
        switch format {
        case .unknown:
            throw DocumentLoadError.noRenderer(format)
        case .pdf:
            let document = try PDFOpen.document(url)
            return (format, .pdf(document), document.pageCount)
        case .txt:
            let read = TextReader.read(try Data(contentsOf: url))
            return (format, .content(read.content), 1)
        case .docx:
            let data = try Data(contentsOf: url)
            if isLegacyOffice(data) { return (format, .legacy, 0) }
            return (format, .content(try DocxReader.read(data)), 1)
        case .xlsx:
            let data = try Data(contentsOf: url)
            if isLegacyOffice(data) { return (format, .legacy, 0) }
            let workbook = try XlsxReader.read(data)
            return (format, .workbook(workbook), workbook.sheets.count)
        case .pptx:
            let data = try Data(contentsOf: url)
            if isLegacyOffice(data) { return (format, .legacy, 0) }
            let slides = try PptxReader.read(data)
            return (format, .slides(slides), slides.slides.count)
        }
    }
}

@MainActor
final class DocumentViewModel: NotifyingModel {
    @Published private(set) var state: DocUiState = .idle
    @Published private(set) var searchResults: [SearchHit] = []
    @Published private(set) var bookmarks: Set<Int> = []
    @Published private(set) var searching = false
    /// The PDF that is open, for the viewer.
    private(set) var pdfDocument: PDFDocument?
    /// The file the user opened (for a converted old Office file: the original, not the PDF).
    private(set) var currentURL: URL?

    private let recents: RecentFilesStore
    private let bookmarkStore: BookmarkStore
    private let searcher = PDFTextSearcher()
    private var searchOpened = false
    private var openNumber = 0

    init(recents: RecentFilesStore = RecentFilesStore(), bookmarks: BookmarkStore = BookmarkStore()) {
        self.recents = recents
        self.bookmarkStore = bookmarks
    }

    func openDocument(_ url: URL) {
        Task { await open(url) }
    }

    /// Opens a file and publishes what the viewer needs. Failures end in the error state, never a crash.
    func open(_ url: URL) async {
        openNumber += 1
        let number = openNumber
        state = .loading
        pdfDocument = nil
        searcher.close()
        searchOpened = false
        searchResults = []
        currentURL = url
        bookmarks = bookmarkStore.get(url)
        let name = url.lastPathComponent
        do {
            let loaded = try await Background.run { try DocumentLoader.load(url) }
            guard number == openNumber else { return }
            switch loaded.document {
            case .pdf(let document):
                pdfDocument = document
                state = .ready(OpenedDoc(url: url, displayName: name, format: loaded.format, pageCount: loaded.pageCount))
            case .content(let content):
                state = .readyContent(OpenedDoc(url: url, displayName: name, format: loaded.format, pageCount: 1), content)
            case .workbook(let workbook):
                state = .readyWorkbook(OpenedDoc(url: url, displayName: name, format: loaded.format, pageCount: loaded.pageCount), workbook)
            case .slides(let slides):
                state = .readySlides(OpenedDoc(url: url, displayName: name, format: loaded.format, pageCount: loaded.pageCount), slides)
            case .legacy:
                let data = try await ConversionEngine.officeToPDF(url: url, displayName: name)
                guard number == openNumber else { return }
                let pdfURL = AppPaths.temporaryFile(PDFTools.baseName(name) + ".pdf")
                try data.write(to: pdfURL, options: .atomic)
                let document = try PDFOpen.document(pdfURL)
                pdfDocument = document
                state = .ready(OpenedDoc(url: pdfURL, displayName: name, format: .pdf, pageCount: document.pageCount))
            }
            recents.record(url: url, name: name, format: loaded.format, now: Clock.nowMs())
        } catch {
            guard number == openNumber else { return }
            let text = error.localizedDescription
            state = .error(text.isEmpty ? "Could not open file" : text)
        }
    }

    func searchPdf(_ query: String) {
        guard let pdfURL = state.doc?.url else { return }
        searching = true
        do {
            if !searchOpened {
                try searcher.open(pdfURL)
                searchOpened = true
            }
            searchResults = searcher.search(query)
        } catch {
            searchResults = []
        }
        searching = false
    }

    func clearSearch() {
        searchResults = []
    }

    func toggleBookmark(_ page: Int) {
        guard let url = currentURL else { return }
        bookmarks = bookmarkStore.toggle(url, page: page)
    }
}

// MARK: Files

enum SortBy { case name, date, size }

@MainActor
final class FilesViewModel: NotifyingModel {
    @Published private(set) var recents: [RecentFile] = []
    @Published private(set) var deviceFiles: [DeviceFile] = []
    @Published private(set) var scanning = false
    @Published private(set) var scanned = false
    @Published var query = ""
    @Published var sort: SortBy = .date

    private let recentsStore: RecentFilesStore

    init(recents: RecentFilesStore = RecentFilesStore()) {
        self.recentsStore = recents
    }

    func refreshRecents() {
        recents = recentsStore.all()
    }

    /// Lists the documents in the app's folders.
    func scan() {
        scanning = true
        deviceFiles = FileStore.scan()
        scanning = false
        scanned = true
    }

    func removeRecent(_ file: RecentFile) {
        recentsStore.remove(url: file.url)
        refreshRecents()
    }

    /// "Download": a copy of the file in the Downloads folder.
    func downloadCopy(_ url: URL, name: String) {
        do {
            let data: Data
            do { data = try Data(contentsOf: url) } catch { throw FileStoreError.unreadable }
            let saved = try FileStore.saveToDownloads(fileName: name, data: data)
            say("Saved to Downloads: \(saved.displayName)")
        } catch {
            say("Download failed: \(error.localizedDescription)")
        }
    }

    /// Removes a file from the list and deletes the app's copy of it.
    func deleteRecent(_ file: RecentFile) {
        recentsStore.remove(url: file.url)
        if FileManager.default.fileExists(atPath: file.url.path) { try? FileManager.default.removeItem(at: file.url) }
        refreshRecents()
        say("Removed \(file.name)")
    }

    func visibleFiles() -> [DeviceFile] {
        FilesViewModel.visible(deviceFiles, query: query, sort: sort)
    }

    static func visible(_ files: [DeviceFile], query: String, sort: SortBy) -> [DeviceFile] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = q.isEmpty ? files : files.filter { $0.name.lowercased().contains(q) }
        switch sort {
        case .name: return filtered.sorted { $0.name.lowercased() < $1.name.lowercased() }
        case .date: return filtered.sorted { $0.modified > $1.modified }
        case .size: return filtered.sorted { $0.size > $1.size }
        }
    }

    func rename(_ url: URL, to newName: String) {
        do {
            let moved = try FileStore.rename(url, to: newName)
            let wasRecent = recentsStore.all().first { $0.url.path == url.path }
            if let wasRecent {
                recentsStore.remove(url: url)
                recentsStore.record(url: moved, name: moved.lastPathComponent, format: DocFormat.fromName(moved.lastPathComponent),
                                    now: wasRecent.lastOpened)
            }
            scan()
            refreshRecents()
        } catch {
            say(error.localizedDescription)
        }
    }

    func delete(_ url: URL) {
        do {
            try FileStore.delete(url)
            recentsStore.remove(url: url)
            scan()
            refreshRecents()
        } catch {
            say(error.localizedDescription)
        }
    }

    /// Copies picked files into the app's folder and lists them.
    func importFiles(_ urls: [URL]) {
        scan()
        refreshRecents()
        if !urls.isEmpty { say(urls.count == 1 ? "Added \(urls[0].lastPathComponent)" : "Added \(urls.count) files") }
    }
}

// MARK: Conversion

enum ConvState: Equatable {
    case idle
    case working
    case done(URL, ConversionTarget)
    case failed(String)
}

@MainActor
final class ConversionViewModel: ObservableObject {
    @Published private(set) var state: ConvState = .idle
    private var startedKey: String?

    func start(url: URL, displayName: String, target: ConversionTarget) {
        Task { await run(url: url, displayName: displayName, target: target) }
    }

    func run(url: URL, displayName: String, target: ConversionTarget) async {
        let key = url.path + "|" + target.rawValue
        if state == .working || startedKey == key { return }
        startedKey = key
        state = .working
        switch await ConversionEngine.convert(url: url, displayName: displayName, target: target) {
        case .success(let file): state = .done(file, target)
        case .failure(let message): state = .failed(message)
        }
    }

    func reset() {
        state = .idle
        startedKey = nil
    }
}

// MARK: Signing a PDF

@MainActor
final class SignViewModel: ObservableObject {
    @Published private(set) var working = false
    @Published private(set) var error: String?

    func stampAt(pdfURL: URL, page: Int, strokes: [[CGPoint]], canvas: CGSize, xFrac: CGFloat, yFrac: CGFloat,
                 widthFrac: CGFloat, onSigned: @escaping (URL) -> Void) {
        if working { return }
        working = true
        do {
            let file = try SignatureStamper.stampFile(pdfURL: pdfURL, pageIndex: page, strokes: strokes, canvas: canvas,
                                                      xFrac: xFrac, yFrac: yFrac, widthFrac: widthFrac)
            working = false
            onSigned(file)
        } catch {
            self.error = error.localizedDescription
            working = false
        }
    }

    func clear() {
        error = nil
    }
}

// MARK: Slide show

@MainActor
final class PresentationViewModel: ObservableObject {
    enum ShowState: Equatable {
        case converting
        case ready(Int)
        case error(String)
    }

    @Published private(set) var state: ShowState = .converting
    private var document: PDFDocument?
    private var cache: [Int: UIImage] = [:]
    private var key: String?

    /// Renders the presentation to PDF pages (one per slide) and gets ready to show them.
    func present(url: URL, name: String) async {
        let k = url.path
        if key == k {
            // The same deck again: only an error is tried again.
            if case .error = state {} else { return }
        }
        key = k
        state = .converting
        cache = [:]
        document = nil
        switch await ConversionEngine.convert(url: url, displayName: name, target: .pdf) {
        case .success(let file):
            do {
                let opened = try PDFOpen.document(file)
                document = opened
                state = .ready(opened.pageCount)
            } catch {
                state = .error(error.localizedDescription)
            }
        case .failure(let message):
            state = .error(message)
        }
    }

    func page(_ index: Int, width: CGFloat) -> UIImage? {
        if let cached = cache[index] { return cached }
        guard let page = document?.page(at: index) else { return nil }
        let image = PDFOpen.image(of: page, width: width)
        cache[index] = image
        return image
    }

    func reset() {
        key = nil
        cache = [:]
        document = nil
        state = .converting
    }
}

// MARK: Scanner

@MainActor
final class ScannerViewModel: NotifyingModel {
    /// The cropped pages, as JPEG files in the scratch folder.
    @Published private(set) var pages: [URL] = []
    @Published private(set) var pendingCapture: URL?
    @Published private(set) var busy = false

    private let recents: RecentFilesStore

    init(recents: RecentFilesStore = RecentFilesStore()) {
        self.recents = recents
    }

    func startSession() {
        pages = []
        pendingCapture = nil
    }

    func onCaptured(_ url: URL) { pendingCapture = url }
    func cancelCapture() { pendingCapture = nil }

    func addCroppedPage(_ url: URL) {
        pages.append(url)
        pendingCapture = nil
    }

    func removePage(_ url: URL) {
        pages.removeAll { $0 == url }
    }

    func moveUp(_ index: Int) { swap(index, index - 1) }
    func moveDown(_ index: Int) { swap(index, index + 1) }

    private func swap(_ a: Int, _ b: Int) {
        guard a >= 0, b >= 0, a < pages.count, b < pages.count else { return }
        pages.swapAt(a, b)
    }

    func saveAsPdf(_ name: String) {
        guard !pages.isEmpty else { say("No pages to save"); return }
        busy = true
        do {
            let pdf = try ImageToPDF.create(imageURLs: pages, outName: name)
            let saved = try FileStore.saveToDownloads(fileName: ScanEngine.ensureExt(name, "pdf"), data: Data(contentsOf: pdf))
            recents.record(url: saved.url, name: saved.displayName, format: .pdf, now: Clock.nowMs())
            say("Saved to Downloads: \(saved.displayName)")
        } catch {
            say("Save failed: \(error.localizedDescription)")
        }
        busy = false
    }

    /// Runs text recognition on every page and saves a Word file. Returns the saved file.
    @discardableResult
    func saveAsWord(_ name: String) async -> URL? {
        guard !pages.isEmpty else { say("No pages to save"); return nil }
        busy = true
        defer { busy = false }
        do {
            var images: [UIImage] = []
            var texts: [String] = []
            for url in pages {
                guard let image = UIImage(contentsOfFile: url.path) else { continue }
                images.append(image)
                texts.append(await ScanEngine.ocr(image))
            }
            let docx = ScanEngine.buildDocx(pages: images, ocrTexts: texts)
            let saved = try FileStore.saveToDownloads(fileName: ScanEngine.ensureExt(name, "docx"), data: docx)
            recents.record(url: saved.url, name: saved.displayName, format: .docx, now: Clock.nowMs())
            say("Saved to Downloads (OCR is approximate)")
            return saved.url
        } catch {
            say("Save failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// The scan as a PDF file to share (not added to Downloads).
    func pdfForShare(_ name: String) -> URL? {
        guard !pages.isEmpty else { return nil }
        return try? ImageToPDF.create(imageURLs: pages, outName: name)
    }
}

// MARK: Slides and sheet editors

@MainActor
final class PptxEditorViewModel: NotifyingModel {
    @Published private(set) var items: [PptxEditor.EditableText] = []
    @Published private(set) var loading = true
    private let editor = PptxEditor()
    private let recents: RecentFilesStore

    init(recents: RecentFilesStore = RecentFilesStore()) {
        self.recents = recents
    }

    func load(url: URL, name: String) {
        loading = true
        items = []
        do {
            items = try editor.load(url: url)
            recents.record(url: url, name: name, format: .pptx, now: Clock.nowMs())
        } catch {
            items = []
        }
        loading = false
    }

    func edit(_ item: PptxEditor.EditableText) {
        editor.update(item)
        items = editor.current()
    }

    func save(isSubscribed: Bool, asCopy: Bool) {
        if !isSubscribed { requireSubscription(); return }
        do {
            let result = try editor.save(asCopy: asCopy)
            if asCopy {
                let out = AppPaths.exportFile("edited_\(AppPaths.now()).pptx")
                try result.bytes.write(to: out, options: .atomic)
                say("Saved a copy: \(out.lastPathComponent)")
            } else {
                say(result.wroteToOriginal ? "Saved" : "Saved (read-only source — exported a copy instead)")
            }
        } catch {
            say("Save failed: \(error.localizedDescription)")
        }
    }
}

@MainActor
final class XlsxEditorViewModel: NotifyingModel {
    @Published private(set) var workbook: WorkbookContent?
    @Published private(set) var edits: [XlsxEditor.CellKey: String] = [:]
    private var sourceURL: URL?
    private var baseData: Data?
    private let recents: RecentFilesStore

    init(recents: RecentFilesStore = RecentFilesStore()) {
        self.recents = recents
    }

    func load(url: URL, name: String) {
        workbook = nil
        edits = [:]
        sourceURL = url
        do {
            let data = try Data(contentsOf: url)
            baseData = data
            workbook = try XlsxReader.read(data)
            recents.record(url: url, name: name, format: .xlsx, now: Clock.nowMs())
        } catch {
            baseData = nil
            workbook = WorkbookContent(sheets: [])
        }
    }

    func editCell(sheet: Int, row: Int, col: Int, value: String) {
        edits[XlsxEditor.CellKey(sheet: sheet, row: row, col: col)] = value
    }

    func save(isSubscribed: Bool, asCopy: Bool) {
        if !isSubscribed { requireSubscription(); return }
        do {
            guard let base = baseData else { throw DocxEditor.EditorError.notLoaded }
            let bytes = try XlsxEditor.apply(edits: edits, to: base)
            if asCopy {
                let out = AppPaths.exportFile("edited_\(AppPaths.now()).xlsx")
                try bytes.write(to: out, options: .atomic)
                say("Saved a copy: \(out.lastPathComponent)")
            } else {
                var wrote = false
                if let url = sourceURL {
                    do {
                        try bytes.write(to: url, options: .atomic)
                        wrote = true
                    } catch {
                        wrote = false
                    }
                }
                say(wrote ? "Saved" : "Saved (read-only source — exported a copy instead)")
            }
        } catch {
            say("Save failed: \(error.localizedDescription)")
        }
    }
}
