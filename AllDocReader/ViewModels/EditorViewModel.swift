import Foundation
import SwiftUI
import UIKit

/// The Word editor's state: paragraphs, undo / redo, saving and exporting.
@MainActor
final class EditorViewModel: NotifyingModel {
    @Published private(set) var paras: [DocxEditor.EditableParagraph] = []
    @Published private(set) var exporting = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var fileName = "Document.docx"

    private let editor = DocxEditor()
    private let recents: RecentFilesStore
    private var undoStack: [DocxEditor.Snapshot] = []
    private var redoStack: [DocxEditor.Snapshot] = []
    /// Consecutive typing in one paragraph is one undo step.
    private var lastEditId: Int?
    private var sourceName = "Document.docx"
    private(set) var sourceURL: URL?

    init(recents: RecentFilesStore = RecentFilesStore()) {
        self.recents = recents
    }

    func load(_ url: URL) {
        do {
            paras = try editor.load(url: url)
            undoStack = []
            redoStack = []
            lastEditId = nil
            updateUndoFlags()
            sourceName = url.lastPathComponent
            sourceURL = url
            fileName = sourceName
            recents.record(url: url, name: sourceName, format: .docx, now: Clock.nowMs())
        } catch {
            // As on Android: a file that cannot be read leaves the editor as it was.
        }
    }

    /// The size of text that does not say its own.
    var defaultSize: Int { editor.defaultSize }

    private func pushUndo() {
        undoStack.append(editor.snapshot())
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack = []
        updateUndoFlags()
    }

    private func updateUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func refresh() {
        paras = editor.current()
    }

    func edit(_ p: DocxEditor.EditableParagraph) {
        if lastEditId != p.id {
            pushUndo()
            lastEditId = p.id
        }
        editor.update(p)
        refresh()
    }

    func insertAfter(_ id: Int) {
        pushUndo()
        lastEditId = nil
        let before = paras.first { $0.id == id }
        var np = editor.insertAfter(id)
        if let before, before.heading == 0, !before.isTable {
            // As in Word, the new paragraph goes on in the same font.
            np.fontFamily = before.fontFamily
            np.fontSize = before.fontSize
            editor.update(np)
        }
        refresh()
    }

    func duplicate(_ id: Int) {
        pushUndo()
        lastEditId = nil
        editor.duplicate(id)
        refresh()
    }

    func delete(_ id: Int) {
        pushUndo()
        lastEditId = nil
        editor.delete(id)
        refresh()
    }

    /// Inserts a hyperlink paragraph (visible text + address) after `afterId`.
    func insertLink(afterId: Int, text: String, url: String) {
        pushUndo()
        lastEditId = nil
        var np = editor.insertAfter(afterId)
        np.text = text.trimmingCharacters(in: .whitespaces).isEmpty ? url : text
        np.linkUrl = url
        np.underline = true
        np.colorHex = "1A56DB"
        editor.update(np)
        refresh()
    }

    // MARK: Replace

    /// Puts other words in the place of a match.
    func replace(_ match: FindMatch, with words: String) {
        guard var item = paras.first(where: { $0.id == match.paragraph }) else { return }
        let text = item.text as NSString
        guard match.location + match.length <= text.length else { return }
        pushUndo()
        lastEditId = nil
        item.text = text.replacingCharacters(in: NSRange(location: match.location, length: match.length), with: words)
        editor.update(item)
        refresh()
    }

    /// Replaces the words everywhere, as one step for undo. Returns how many places were changed.
    @discardableResult
    func replaceAll(_ query: String, with words: String) -> Int {
        let found = DocxFind.matches(query, in: paras)
        if found.isEmpty {
            say("No matches")
            return 0
        }
        pushUndo()
        lastEditId = nil
        for var item in paras {
            // From the end, so that the places before it stay right.
            let places = found.filter { $0.paragraph == item.id }.reversed()
            if places.isEmpty { continue }
            var text = item.text as NSString
            for match in places {
                text = text.replacingCharacters(in: NSRange(location: match.location, length: match.length), with: words) as NSString
            }
            item.text = text as String
            editor.update(item)
        }
        refresh()
        say(found.count == 1 ? "Replaced 1 match" : "Replaced \(found.count) matches")
        return found.count
    }

    /// The size of a picture on the page: its own at 96 dots per inch, but never wider or higher than the text.
    static func pageSize(pixels: CGSize) -> (width: Double, height: Double) {
        let width: Double = max(Double(pixels.width) * 0.75, 1)
        let height: Double = max(Double(pixels.height) * 0.75, 1)
        let scale: Double = min(1, min(468 / width, 600 / height))
        return (width: width * scale, height: height * scale)
    }

    /// Inserts a picture after `afterId`. Returns the id of its paragraph.
    func insertPicture(afterId: Int, _ image: UIImage) -> Int? {
        let small = ScanEngine.normalized(image, maxDimension: 1600)
        guard let data = small.jpegData(compressionQuality: 0.85) else {
            say("This picture could not be opened")
            return nil
        }
        pushUndo()
        lastEditId = nil
        let size = EditorViewModel.pageSize(pixels: small.size)
        let np = editor.insertPicture(after: afterId, data, ext: "jpeg", widthPt: size.width, heightPt: size.height)
        refresh()
        return np.id
    }

    /// Inserts a rows x cols table after `afterId`.
    func insertTable(afterId: Int, rows: Int, cols: Int) {
        pushUndo()
        lastEditId = nil
        var np = editor.insertAfter(afterId)
        np.text = "Table \(rows)×\(cols)"
        np.tableRows = rows
        np.tableCols = cols
        editor.update(np)
        refresh()
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(editor.snapshot())
        editor.restore(last)
        lastEditId = nil
        refresh()
        updateUndoFlags()
    }

    func redo() {
        guard let last = redoStack.popLast() else { return }
        undoStack.append(editor.snapshot())
        editor.restore(last)
        lastEditId = nil
        refresh()
        updateUndoFlags()
    }

    /// The edited document as bytes, without writing it anywhere.
    func currentBytes() throws -> Data {
        try editor.save(mode: .copy).bytes
    }

    func save(isSubscribed: Bool, asCopy: Bool) {
        if !isSubscribed { requireSubscription(); return }
        do {
            let result = try editor.save(mode: asCopy ? .copy : .overwrite)
            if asCopy {
                let out = AppPaths.exportFile("edited_\(AppPaths.now()).docx")
                try result.bytes.write(to: out, options: .atomic)
                say("Saved a copy: \(out.lastPathComponent)")
            } else {
                if let url = sourceURL { recents.record(url: url, name: sourceName, format: .docx, now: Clock.nowMs()) }
                say(result.wroteToOriginal ? "Saved" : "Saved (read-only source — exported a copy instead)")
            }
            RatingPrompt.recordSuccess()
        } catch {
            say("Save failed: \(error.localizedDescription)")
        }
    }

    /// "Save As": the edited document as a file with the suggested name, for the system's save screen.
    func fileForSaveAs(isSubscribed: Bool) -> URL? {
        if !isSubscribed { requireSubscription(); return nil }
        do {
            let out = AppPaths.temporaryFile(suggestedName())
            try currentBytes().write(to: out, options: .atomic)
            return out
        } catch {
            say("Save As failed: \(error.localizedDescription)")
            return nil
        }
    }

    func didSaveAs() {
        say("Saved As ✓")
    }

    /// The document as it is in the editor now, under its own name, for the "Share or export" list.
    func fileForExport() -> URL? {
        do {
            let out = AppPaths.temporaryFile(sourceName)
            try currentBytes().write(to: out, options: .atomic)
            return out
        } catch {
            say("Could not share: \(error.localizedDescription)")
            return nil
        }
    }

    /// The edited document as a file to share.
    func exportCopyFile() -> URL? {
        do {
            var base = PDFTools.baseName(sourceName)
            if base.trimmingCharacters(in: .whitespaces).isEmpty { base = "document" }
            let out = AppPaths.exportFile("\(base)_\(AppPaths.now()).docx")
            try currentBytes().write(to: out, options: .atomic)
            return out
        } catch {
            return nil
        }
    }

    /// Stamps a drawn signature into the edited document (a new right-aligned paragraph at the end)
    /// and returns the signed copy.
    func addSignature(strokes: [[CGPoint]], canvasW: Int, canvasH: Int) -> URL? {
        addSignature(png: SignatureRaster.toPNG(strokes: strokes, width: canvasW, height: canvasH))
    }

    /// The same with a signature picture (a transparent PNG).
    func addSignature(png: Data) -> URL? {
        do {
            let signed = try DocxSignatureStamper.stamp(docx: try currentBytes(), png: png)
            let out = AppPaths.exportFile("signed_\(AppPaths.now()).docx")
            try signed.write(to: out, options: .atomic)
            say("Signature added ✓")
            return out
        } catch {
            say("Sign failed: \(error.localizedDescription)")
            return nil
        }
    }

    func downloadAsWord(isSubscribed: Bool) {
        if !isSubscribed { requireSubscription(); return }
        do {
            let saved = try FileStore.saveToDownloads(fileName: downloadFileName("docx"), data: try currentBytes())
            recents.record(url: saved.url, name: saved.displayName, format: .docx, now: Clock.nowMs())
            say("Saved to Downloads: \(saved.displayName)")
        } catch {
            say("Download failed: \(error.localizedDescription)")
        }
    }

    /// Converts the edited document to PDF on the device and saves it to Downloads.
    func downloadAsPdf(isSubscribed: Bool) async {
        if !isSubscribed { requireSubscription(); return }
        exporting = true
        defer { exporting = false }
        do {
            let temporary = AppPaths.temporaryFile("topdf_\(AppPaths.now()).docx")
            try currentBytes().write(to: temporary, options: .atomic)
            let pdf = try await ConversionEngine.officeToPDF(url: temporary, displayName: temporary.lastPathComponent)
            try? FileManager.default.removeItem(at: temporary)
            let saved = try FileStore.saveToDownloads(fileName: downloadFileName("pdf"), data: pdf)
            recents.record(url: saved.url, name: saved.displayName, format: .pdf, now: Clock.nowMs())
            say("Saved to Downloads: \(saved.displayName)")
        } catch {
            say("PDF export failed: \(error.localizedDescription)")
        }
    }

    private func downloadFileName(_ ext: String) -> String {
        var base = PDFTools.baseName(sourceName)
        if base.trimmingCharacters(in: .whitespaces).isEmpty { base = "document" }
        return "\(base).\(ext)"
    }

    func suggestedName() -> String {
        var base = PDFTools.baseName(sourceName)
        if base.trimmingCharacters(in: .whitespaces).isEmpty { base = "document" }
        return "\(base) (edited).docx"
    }
}
