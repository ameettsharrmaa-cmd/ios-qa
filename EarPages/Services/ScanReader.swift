import Foundation
import PDFKit
import UIKit
import Vision

struct ScanResult {
    let directory: URL
    let chapters: [EPChapter]
    let position: EPPosition
    /// New places for the book's bookmarks, in the same order.
    let bookmarks: [EPPosition]
    let language: String?
}

/// On-device text recognition for scanned PDFs, page by page. Finished pages are kept, so a cancelled scan continues
/// where it stopped.
@MainActor
final class ScanReader: ObservableObject {
    enum Phase: Equatable {
        case idle
        case running(done: Int, total: Int)
        case finished
        case failed(String)
    }

    /// What the worker needs to find a place again after the text has changed.
    struct Place: Sendable {
        let snippet: String
        let fraction: Double
    }

    private enum PageError: Error { case notReadable, someFailed }

    @Published private(set) var phase: Phase = .idle
    private var worker: Task<ScanResult, Error>?

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    nonisolated static func cacheDirectory(in folder: URL) -> URL {
        folder.appendingPathComponent("scan-pages", isDirectory: true)
    }

    /// Pages recognized in an earlier, cancelled run.
    nonisolated static func pagesReady(in folder: URL) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory(in: folder).path)) ?? []
        return files.filter { $0.hasSuffix(".txt") }.count
    }

    func start(_ book: EPBook, library: LibraryStore) {
        guard !isRunning else { return }
        phase = .running(done: 0, total: max(book.scanPages, 1))
        let folder = library.folder(book.id)
        let places = [Place(snippet: "", fraction: book.progress)] + book.bookmarks.map {
            Place(snippet: $0.snippet, fraction: ReadingProgress.fraction(book.chapters, $0.position))
        }
        let report: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor [weak self] in self?.advance(done, total) }
        }
        let task = Task.detached(priority: .userInitiated) { () throws -> ScanResult in
            try ScanReader.recognize(folder: folder, places: places, report: report)
        }
        worker = task
        // A long scan would stop when the screen locks.
        UIApplication.shared.isIdleTimerDisabled = true
        Task { [weak self] in
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let result = try await task.value
                defer { try? FileManager.default.removeItem(at: result.directory) }
                try library.finishScan(book.id, with: result)
                self?.phase = .finished
            } catch is CancellationError {
                self?.phase = .idle
            } catch EPImportError.empty {
                self?.phase = .failed("No words were found on these pages.")
            } catch EPImportError.damaged {
                self?.phase = .failed("The pages couldn't be read. Try adding the file again.")
            } catch PageError.someFailed {
                self?.phase = .failed("Some pages couldn't be read. Try again: the finished pages are kept.")
            } catch {
                self?.phase = .failed("The pages couldn't be saved. Check that your iPhone has free storage, then try again.")
            }
            self?.worker = nil
        }
    }

    func cancel() { worker?.cancel() }

    private func advance(_ done: Int, _ total: Int) {
        if isRunning { phase = .running(done: done, total: total) }
    }

    // MARK: - Worker (background)

    private nonisolated static func recognize(folder: URL, places: [Place],
                                              report: (Int, Int) -> Void) throws -> ScanResult {
        guard let document = PDFDocument(url: folder.appendingPathComponent(BookImporter.scanFile)) else {
            throw EPImportError.damaged
        }
        let cache = cacheDirectory(in: folder)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let pages = (0..<document.pageCount).filter { index in
            autoreleasepool { !PDFPageText.hasWords(document.page(at: index)?.string ?? "") }
        }
        var failed: [Int] = []
        for (done, index) in pages.enumerated() {
            try Task.checkCancellation()
            report(done, pages.count)
            let file = pageFile(cache, index)
            if FileManager.default.fileExists(atPath: file.path) { continue }
            try autoreleasepool { () throws -> Void in
                // Only a page that was really read is kept, also when it has no words.
                guard let page = document.page(at: index), let text = try? readPage(page) else {
                    failed.append(index)
                    return
                }
                try Data(text.utf8).write(to: file, options: .atomic)
            }
        }
        // A page that fails twice is left out, so one bad page can't hold back the whole book.
        let firstFailures = failed.filter { !FileManager.default.fileExists(atPath: failureMark(cache, $0).path) }
        if !firstFailures.isEmpty {
            for index in firstFailures { try Data().write(to: failureMark(cache, index)) }
            throw PageError.someFailed
        }
        report(pages.count, pages.count)

        let staging = try LibraryStore.makeStagingDirectory()
        do {
            let writer = ChapterWriter(directory: staging, prefix: "s")
            _ = try PDFBook.write(document, to: writer,
                                  scanned: { LibraryStore.readChapter(pageFile(cache, $0)) }, progress: { _ in })
            let chapters = try writer.finish()
            guard !chapters.isEmpty else { throw EPImportError.empty }
            let found = locate(places, in: chapters, directory: staging)
            return ScanResult(directory: staging, chapters: chapters, position: found.first ?? EPPosition(),
                              bookmarks: Array(found.dropFirst()), language: TextDecoding.language(of: writer.sample))
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private nonisolated static func pageFile(_ cache: URL, _ index: Int) -> URL {
        cache.appendingPathComponent("p\(index).txt")
    }

    private nonisolated static func failureMark(_ cache: URL, _ index: Int) -> URL {
        cache.appendingPathComponent("p\(index).failed")
    }

    private nonisolated static func readPage(_ page: PDFPage) throws -> String {
        let bounds = page.bounds(for: .cropBox)
        let longest = max(bounds.width, bounds.height, 1)
        let scale = 2_200 / longest
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard let image = page.thumbnail(of: size, for: .cropBox).cgImage else { throw PageError.notReadable }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return PDFPageText.clean(lines.joined(separator: "\n"))
    }

    /// Finds the bookmarked words in the new chapters; falls back to the same fraction of the book.
    nonisolated static func locate(_ places: [Place], in chapters: [EPChapter], directory: URL) -> [EPPosition] {
        var found: [EPPosition?] = places.map { place in
            place.fraction == 0 && place.snippet.isEmpty ? EPPosition() : nil
        }
        for (c, chapter) in chapters.enumerated() {
            let open = places.indices.filter { found[$0] == nil && !places[$0].snippet.isEmpty }
            if open.isEmpty { break }
            guard let text = LibraryStore.readChapter(directory.appendingPathComponent(chapter.file)) else { continue }
            let ns = text as NSString
            for i in open {
                let r = ns.range(of: places[i].snippet)
                if r.location != NSNotFound { found[i] = EPPosition(chapter: c, offset: r.location) }
            }
        }
        return places.indices.map { i in
            found[i] ?? ReadingProgress.position(chapters, atFraction: places[i].fraction)
        }
    }
}
