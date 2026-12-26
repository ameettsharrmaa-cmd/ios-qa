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
        editor.insertAfter(id)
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
        do {
            let png = SignatureRaster.toPNG(strokes: strokes, width: canvasW, height: canvasH)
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
