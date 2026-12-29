import XCTest
import PDFKit
import UIKit
@testable import PDFEditor

/// Big-file stress tests: every editor operation, both directions where they exist, on a 300-page PDF with
/// selectable text and a photo on every page. Each run prints a "LARGE:" line with time and peak memory, and
/// fails if memory grows past `limitMB` (an iPhone kills apps at roughly 1.5–3 GB, so this leaves a wide margin).
final class LargeFileTests: XCTestCase {

    private let limitMB = 700
    private static var bigPDF: URL?
    static let pages = 300

    // MARK: Memory sampling

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    private final class Sampler {
        private let lock = NSLock()
        private var running = true
        private var peakMB = 0
        let baseMB = LargeFileTests.footprintMB()

        init() {
            Thread.detachNewThread { [self] in
                while true {
                    let now = LargeFileTests.footprintMB()
                    lock.lock()
                    peakMB = max(peakMB, now)
                    let go = running
                    lock.unlock()
                    if !go { return }
                    usleep(15_000)
                }
            }
        }

        func stop() -> Int {
            let now = LargeFileTests.footprintMB()
            lock.lock(); running = false; peakMB = max(peakMB, now); let p = peakMB; lock.unlock()
            return max(0, p - baseMB)
        }
    }

    private func check(_ name: String, _ sampler: Sampler, _ start: Date, _ detail: String) {
        let grew = sampler.stop()
        let secs = Date().timeIntervalSince(start)
        print(String(format: "LARGE: %@ | %.1fs | +%d MB peak | %@", name, secs, grew, detail))
        XCTAssertLessThan(grew, limitMB, "\(name) used +\(grew) MB")
    }

    private func track<T>(_ name: String, _ body: () throws -> T, detail: (T) -> String) rethrows -> T {
        let s = Sampler(), t = Date()
        let r = try autoreleasepool { try body() }
        check(name, s, t, detail(r))
        return r
    }

    // MARK: Inputs

    private static func noisyImage(_ w: Int, _ h: Int) -> UIImage {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        var seed: UInt32 = 12345
        for i in stride(from: 0, to: bytes.count, by: 4) {
            seed = seed &* 1_103_515_245 &+ 12345
            let v = UInt8(truncatingIfNeeded: seed >> 16)
            bytes[i] = v; bytes[i + 1] = v &+ 40; bytes[i + 2] = v &+ 90; bytes[i + 3] = 255
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: cg)
    }

    static let paragraph = "The quarterly report covers revenue, costs and the plan for next year. Each section lists the numbers, "
        + "the reasons behind them and what the team will change. Customers asked for faster delivery and clearer invoices. "

    /// A 300-page Letter PDF: real selectable text plus a photo on every page (made once, reused by every test).
    private static func largePDF() throws -> URL {
        if let u = bigPDF, FileManager.default.fileExists(atPath: u.path) { return u }
        let photo = UIImage(data: noisyImage(900, 600).jpegData(compressionQuality: 0.8)!)!
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.black]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("editor-large-\(pages).pdf")
        try UIGraphicsPDFRenderer(bounds: PDFOps.letter).writePDF(to: url) { ctx in
            for i in 0..<pages {
                autoreleasepool {
                    ctx.beginPage()
                    ("Page \(i + 1)" as NSString).draw(at: CGPoint(x: 54, y: 40), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20)])
                    (String(repeating: paragraph, count: 6) as NSString)
                        .draw(in: CGRect(x: 54, y: 80, width: 504, height: 330), withAttributes: attrs)
                    photo.draw(in: CGRect(x: 54, y: 420, width: 504, height: 336))
                }
            }
        }
        bigPDF = url
        return url
    }

    /// A fresh, editable copy of the big PDF (each test changes its own copy).
    private func openBig() throws -> PDFDocument {
        try XCTUnwrap(PDFDocument(url: try Self.largePDF()))
    }

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("large-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    private func mb(_ data: Data) -> String { String(format: "%.1f MB", Double(data.count) / 1_048_576) }

    private func fileMB(_ url: URL) -> String {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return String(format: "%.1f MB", Double(size) / 1_048_576)
    }

    private func text(_ doc: PDFDocument, page i: Int) -> String { doc.page(at: i)?.string ?? "" }

    private func reopened(_ doc: PDFDocument) throws -> PDFDocument {
        try XCTUnwrap(PDFDocument(data: try XCTUnwrap(doc.dataRepresentation())))
    }

    // MARK: Open, library, thumbnails

    func testLargePDFIsBuiltAndOpens() throws {
        let url = try Self.largePDF()
        let doc = try track("open 300-page PDF", { try XCTUnwrap(PDFDocument(url: url)) }, detail: { "\($0.pageCount) pages" })
        XCTAssertEqual(doc.pageCount, Self.pages)
        XCTAssertTrue(text(doc, page: Self.pages - 1).contains("Page 300"))
        print("LARGE: input PDF | \(Self.pages) pages | \(fileMB(url))")
    }

    @MainActor
    func testLargePDFImportDuplicateOverwriteInLibrary() throws {
        let url = try Self.largePDF()
        let store = LibraryStore(directory: try tempDir(), arguments: [])
        let imported = try track("library import", { try XCTUnwrap(store.importFile(url)) }, detail: { _ in "\(store.docs.count) docs" })
        XCTAssertEqual(store.docs.first?.pageCount, Self.pages)

        let item = try XCTUnwrap(store.docs.first { $0.url == imported })
        let copy = track("library duplicate", { store.duplicate(item) }, detail: { _ in "\(store.docs.count) docs" })
        XCTAssertNotNil(copy)
        XCTAssertEqual(store.docs.count, 2)
        XCTAssertTrue(store.docs.allSatisfy { $0.pageCount == Self.pages })

        // Saving an edit writes the whole file back (what the editor does after each change).
        let doc = try XCTUnwrap(PDFDocument(url: imported))
        PDFOps.rotate(doc, page: 0)
        let data = try XCTUnwrap(PDFOps.data(of: doc, password: nil))
        track("library overwrite", { store.overwrite(imported, with: data) }, detail: { _ in self.mb(data) })
        XCTAssertEqual(PDFDocument(url: imported)?.page(at: 0)?.rotation, 90)
        XCTAssertEqual(PDFDocument(url: imported)?.pageCount, Self.pages)
    }

    func testLargePDFAllPageThumbnails() throws {
        // What scrolling the whole Pages grid does: one 220×290 thumbnail per page, plus the library cover.
        let doc = try openBig()
        let count = track("thumbnails ×300 (page grid)", {
            (0..<doc.pageCount).reduce(0) { (n: Int, i: Int) -> Int in
                autoreleasepool { () -> Int in
                    let img = doc.page(at: i)?.thumbnail(of: CGSize(width: 220, height: 290), for: .cropBox)
                    return n + ((img?.size.width ?? 0) > 0 ? 1 : 0)
                }
            }
        }, detail: { "\($0) rendered" })
        XCTAssertEqual(count, Self.pages)
        let cover = PDFDocument(url: try Self.largePDF())?.page(at: 0)?.thumbnail(of: CGSize(width: 300, height: 390), for: .cropBox)
        XCTAssertGreaterThan(cover?.size.width ?? 0, 0)
    }

    // MARK: Annotate, sign, fill forms

    func testLargePDFAnnotateEveryPageAndSave() throws {
        let doc = try openBig()
        let added = track("ink + shapes + text + note ×300", { () -> Int in
            var n = 0
            for i in 0..<doc.pageCount {
                autoreleasepool {
                    guard let page = doc.page(at: i) else { return }
                    if Annotations.addInk(points: [CGPoint(x: 100, y: 100), CGPoint(x: 150, y: 140), CGPoint(x: 200, y: 90)],
                                          to: page, color: .red, width: 3) != nil { n += 1 }
                    Annotations.addShape(.rectangle, from: CGPoint(x: 300, y: 300), to: CGPoint(x: 200, y: 200), on: page, color: .blue, width: 2)
                    Annotations.addShape(.oval, from: CGPoint(x: 50, y: 400), to: CGPoint(x: 150, y: 460), on: page, color: .blue, width: 2)
                    Annotations.addShape(.arrow, from: CGPoint(x: 50, y: 600), to: CGPoint(x: 250, y: 650), on: page, color: .blue, width: 2)
                    if Annotations.addTextBox("Approved \(i + 1)", at: CGPoint(x: 300, y: 700), on: page, color: .black) != nil { n += 1 }
                    if Annotations.addNote("Check page \(i + 1)", at: CGPoint(x: 500, y: 500), on: page) != nil { n += 1 }
                    n += 3
                }
            }
            return n
        }, detail: { "\($0) annotations" })
        XCTAssertEqual(added, Self.pages * 6)

        let saved = try track("save + reopen annotated", { try reopened(doc) }, detail: { "\($0.pageCount) pages" })
        XCTAssertEqual(saved.pageCount, Self.pages)
        let types = Set(saved.page(at: Self.pages - 1)!.annotations.compactMap(\.type))
        for expected in ["Ink", "Square", "Circle", "Line", "FreeText", "Text"] {
            XCTAssertTrue(types.contains(expected), "missing \(expected) in \(types)")
        }
        XCTAssertTrue(text(saved, page: Self.pages - 1).contains("Page 300"), "page text survives annotating")
    }

    func testLargePDFHighlightUnderlineStrikeSelectedText() throws {
        let doc = try openBig()
        // "Page 1" matches pages 1, 10–19 and 100–199: 111 selections spread across the file.
        let selections = track("find text in 300 pages", { doc.findString("Page 1", withOptions: []) }, detail: { "\($0.count) hits" })
        XCTAssertGreaterThanOrEqual(selections.count, 111)
        let marks = track("markup ×3 on every hit", {
            selections.reduce(0) { (n: Int, s: PDFSelection) -> Int in
                autoreleasepool { () -> Int in
                    n + Annotations.markup(s, subtype: .highlight, color: Annotations.highlightColor).count
                      + Annotations.markup(s, subtype: .underline, color: Annotations.underlineColor).count
                      + Annotations.markup(s, subtype: .strikeOut, color: Annotations.strikeColor).count
                }
            }
        }, detail: { "\($0) marks" })
        XCTAssertGreaterThanOrEqual(marks, 111 * 3)
        let saved = try reopened(doc)
        let types = Set(saved.page(at: 150)!.annotations.compactMap(\.type)) // page 151 contains "Page 1"
        XCTAssertEqual(types, ["Highlight", "Underline", "StrikeOut"])
    }

    func testLargePDFSignEveryPage() throws {
        let sig = try XCTUnwrap(SavedSignature.trimmed(strokes: [[CGPoint(x: 40, y: 50), CGPoint(x: 90, y: 70), CGPoint(x: 140, y: 40)],
                                                                  [CGPoint(x: 60, y: 80), CGPoint(x: 160, y: 85)]]))
        let doc = try openBig()
        let signed = track("signature ×300", {
            (0..<doc.pageCount).reduce(0) { (n: Int, i: Int) -> Int in
                autoreleasepool { () -> Int in
                    guard let page = doc.page(at: i) else { return n }
                    return n + (Annotations.addSignature(sig, to: page, in: CGRect(x: 360, y: 40, width: 200, height: 60)) != nil ? 1 : 0)
                }
            }
        }, detail: { "\($0) signed" })
        XCTAssertEqual(signed, Self.pages)
        let saved = try reopened(doc)
        XCTAssertEqual(saved.page(at: 150)?.annotations.compactMap(\.type), ["Ink"])
    }

    func testLargePDFAddAndFillFormFields() throws {
        let doc = try openBig()
        track("add 2 fields ×300", {
            for i in 0..<doc.pageCount {
                autoreleasepool {
                    guard let page = doc.page(at: i) else { return }
                    FormFields.addTextField(named: "name_\(i)", to: page, in: CGRect(x: 54, y: 20, width: 200, height: 18))
                    FormFields.addCheckbox(named: "ok_\(i)", to: page, in: CGRect(x: 270, y: 20, width: 14, height: 14))
                }
            }
        }, detail: { _ in "\(doc.pageCount * 2) fields" })

        let fields = track("find fields", { FormFields.all(in: doc) }, detail: { "\($0.count) fields" })
        XCTAssertEqual(fields.count, Self.pages * 2)
        for f in fields {
            if f.isCheckbox { f.annotation.buttonWidgetState = .onState } else { f.annotation.widgetStringValue = "Filled \(f.pageIndex + 1)" }
        }
        let saved = try track("save + reopen filled form", { try reopened(doc) }, detail: { "\($0.pageCount) pages" })
        let back = FormFields.all(in: saved)
        XCTAssertEqual(back.count, Self.pages * 2)
        XCTAssertEqual(back.last { !$0.isCheckbox }?.annotation.widgetStringValue, "Filled 300")
        XCTAssertEqual(back.filter(\.isCheckbox).count, Self.pages)
    }

    func testLargePDFWatermarkFooterAndExport() throws {
        let doc = try openBig()
        track("watermark ×300", { PDFOps.addWatermark("confidential", to: doc) }, detail: { _ in "\(doc.pageCount) pages" })
        XCTAssertEqual(doc.page(at: 299)?.annotations.first?.contents, "CONFIDENTIAL")

        // Free-plan export: footer on a copy, then the bytes written to a temp file to share.
        let stamped = track("footer ×300 (free export copy)", { PDFOps.footerStamped(doc) }, detail: { "\($0.pageCount) pages" })
        XCTAssertEqual(stamped.pageCount, Self.pages)
        XCTAssertTrue(stamped.page(at: 299)!.annotations.contains { $0.contents == PDFOps.footerText })
        XCTAssertFalse(doc.page(at: 299)!.annotations.contains { $0.contents == PDFOps.footerText }, "original untouched")

        let out = try tempDir().appendingPathComponent("export.pdf")
        let data = try track("export bytes + write", { () throws -> Data in
            let d = try XCTUnwrap(PDFOps.data(of: stamped, password: nil))
            try d.write(to: out)
            return d
        }, detail: { self.mb($0) })
        XCTAssertGreaterThan(data.count, 0)
        XCTAssertEqual(PDFDocument(url: out)?.pageCount, Self.pages)
    }

    // MARK: Pages

    func testLargePDFRotateReorderDuplicateBlankDelete() throws {
        let doc = try openBig()
        track("rotate ×300", { for i in 0..<doc.pageCount { PDFOps.rotate(doc, page: i) } }, detail: { _ in "90°" })
        // Reverse the whole document with single moves (what dragging pages in the grid does).
        track("reorder: reverse 300 pages", {
            for i in 0..<doc.pageCount { autoreleasepool { PDFOps.move(doc, from: doc.pageCount - 1, to: i) } }
        }, detail: { _ in "\(doc.pageCount) pages" })
        XCTAssertTrue(text(doc, page: 0).contains("Page 300"))
        XCTAssertTrue(text(doc, page: Self.pages - 1).contains("Page 1"))

        track("duplicate + blank ×20", {
            for i in 0..<20 { PDFOps.duplicate(doc, page: i * 2); PDFOps.insertBlank(doc, after: doc.pageCount - 1) }
        }, detail: { _ in "\(doc.pageCount) pages" })
        XCTAssertEqual(doc.pageCount, Self.pages + 40)
        track("delete ×40", { for _ in 0..<40 { PDFOps.delete(doc, page: doc.pageCount - 1) } }, detail: { _ in "\(doc.pageCount) pages" })
        XCTAssertEqual(doc.pageCount, Self.pages)

        let saved = try track("save + reopen reordered", { try reopened(doc) }, detail: { "\($0.pageCount) pages" })
        XCTAssertEqual(saved.pageCount, Self.pages)
        XCTAssertEqual(saved.page(at: Self.pages - 1)?.rotation, 90)
    }

    func testMergeTwoLargePDFs() throws {
        let a = try openBig(), b = try openBig()
        // Editor "Merge PDFs": the other file's pages are appended to the open document.
        track("merge: append 300 into 300", { PDFOps.append(b, to: a) }, detail: { _ in "\(a.pageCount) pages" })
        XCTAssertEqual(a.pageCount, Self.pages * 2)
        let data = try track("save merged", { try XCTUnwrap(a.dataRepresentation()) }, detail: { self.mb($0) })
        let merged = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(merged.pageCount, Self.pages * 2)
        XCTAssertTrue(text(merged, page: Self.pages * 2 - 1).contains("Page 300"))
    }

    func testLargePDFSplitThenMergeBack() throws {
        let doc = try openBig()
        let (a, b) = track("split after 150", { PDFOps.split(doc, after: 150) }, detail: { "\($0.0.pageCount)+\($0.1.pageCount)" })
        let dataA = try XCTUnwrap(a.dataRepresentation()), dataB = try XCTUnwrap(b.dataRepresentation())
        let partA = try XCTUnwrap(PDFDocument(data: dataA)), partB = try XCTUnwrap(PDFDocument(data: dataB))
        XCTAssertEqual(partA.pageCount, 150)
        XCTAssertEqual(partB.pageCount, 150)
        XCTAssertTrue(text(partB, page: 0).contains("Page 151"))

        // Vice versa: the two saved parts merged back into one 300-page file.
        let whole = track("merge parts back", { PDFOps.merge([partA, partB]) }, detail: { "\($0.pageCount) pages" })
        let saved = try reopened(whole)
        XCTAssertEqual(saved.pageCount, Self.pages)
        XCTAssertTrue(text(saved, page: 150).contains("Page 151"))
        XCTAssertTrue(text(saved, page: 299).contains("Page 300"))
    }

    func testLargePDFExtractRange() throws {
        let doc = try openBig()
        let pages = try XCTUnwrap(PDFOps.parsePageRange("1-50, 120, 300-251", pageCount: doc.pageCount))
        XCTAssertEqual(pages.count, 101)
        let out = track("extract 101 pages", { PDFOps.extract(doc, pages: pages) }, detail: { "\($0.pageCount) pages" })
        let saved = try reopened(out)
        XCTAssertEqual(saved.pageCount, 101)
        XCTAssertTrue(text(saved, page: 50).contains("Page 120"))
        XCTAssertTrue(text(saved, page: 51).contains("Page 300"))
        XCTAssertEqual(doc.pageCount, Self.pages, "source unchanged")
    }

    // MARK: Compress

    func testLargePDFCompressAllQualities() throws {
        let url = try Self.largePDF()
        let doc = try openBig()
        for q in PDFOps.Quality.allCases {
            let data = track("compress \(q.rawValue)", { PDFOps.compressed(doc, quality: q) },
                             detail: { "\(self.mb($0)) (from \(self.fileMB(url)))" })
            XCTAssertEqual(PDFDocument(data: data)?.pageCount, Self.pages)
        }
    }

    // MARK: Password

    func testLargePDFEncryptThenDecrypt() throws {
        let doc = try openBig()
        let locked = try track("encrypt (add password)", { try XCTUnwrap(PDFOps.data(of: doc, password: "s3cret")) }, detail: { self.mb($0) })
        let reopenedLocked = try XCTUnwrap(PDFDocument(data: locked))
        XCTAssertTrue(reopenedLocked.isLocked)
        XCTAssertFalse(reopenedLocked.unlock(withPassword: "wrong"))
        XCTAssertTrue(reopenedLocked.unlock(withPassword: "s3cret"))
        XCTAssertEqual(reopenedLocked.pageCount, Self.pages)

        // Vice versa: remove the password and save a plain copy.
        let open = track("decrypt (remove password)", { PDFOps.unlockedCopy(reopenedLocked) }, detail: { "\($0.pageCount) pages" })
        let plain = try track("save decrypted", { try XCTUnwrap(PDFOps.data(of: open, password: nil)) }, detail: { self.mb($0) })
        let back = try XCTUnwrap(PDFDocument(data: plain))
        XCTAssertFalse(back.isLocked)
        XCTAssertFalse(back.isEncrypted)
        XCTAssertEqual(back.pageCount, Self.pages)
        XCTAssertTrue(text(back, page: 299).contains("Page 300"))
    }

    // MARK: Undo / redo

    @MainActor
    func testLargePDFEditUndoRedoLikeTheEditor() throws {
        // The editor's mutate(): snapshot for undo, change, write the whole file back. 20 edits on the big file.
        let edits = 20
        let url = try tempDir().appendingPathComponent("big.pdf")
        try FileManager.default.copyItem(at: try Self.largePDF(), to: url)
        let store = LibraryStore(directory: url.deletingLastPathComponent(), arguments: [])
        var doc = try XCTUnwrap(PDFDocument(url: url))
        var history = EditHistory()
        // The bodies below change `doc` / `history`, so they return their own summary instead of the
        // detail closures reading those vars (keeps exclusive access simple).
        _ = track("\(edits) edits with undo snapshots", { () -> String in
            for i in 0..<edits {
                autoreleasepool {
                    guard let before = doc.dataRepresentation(), let page = doc.page(at: i) else { return }
                    history.record(before)
                    _ = Annotations.addNote("Edit \(i)", at: CGPoint(x: 300, y: 300), on: page)
                    if let data = PDFOps.data(of: doc, password: nil) { store.overwrite(url, with: data) }
                }
            }
            return String(format: "%d snapshots, %.0f MB", history.undoStack.count, Double(history.totalBytes) / 1_048_576)
        }, detail: { $0 })
        XCTAssertTrue(history.canUndo)
        XCTAssertTrue(history.totalBytes <= history.byteLimit || history.undoStack.count == 1,
                      "undo snapshots are capped (\(history.totalBytes) bytes in \(history.undoStack.count))")

        let steps = min(3, history.undoStack.count)
        _ = track("undo ×\(steps) then redo ×\(steps)", { () -> String in
            for _ in 0..<steps {
                autoreleasepool {
                    guard let current = doc.dataRepresentation(), let prev = history.undo(current: current),
                          let restored = PDFDocument(data: prev) else { return }
                    doc = restored
                }
            }
            for _ in 0..<steps {
                autoreleasepool {
                    guard let current = doc.dataRepresentation(), let next = history.redo(current: current),
                          let restored = PDFDocument(data: next) else { return }
                    doc = restored
                }
            }
            return "\(doc.pageCount) pages"
        }, detail: { $0 })
        XCTAssertEqual(doc.pageCount, Self.pages)
        let last = edits - 1
        XCTAssertEqual(doc.page(at: last)?.annotations.first?.contents, "Edit \(last)", "redo brings the last edit back")
        XCTAssertEqual(PDFDocument(url: url)?.page(at: last)?.annotations.first?.contents, "Edit \(last)", "saved file has every edit")
    }

    func testHistoryByteCapDropsOldestButKeepsNewest() {
        var h = EditHistory(limit: 25, byteLimit: 10)
        for _ in 0..<5 { h.record(Data(count: 4)) }
        XCTAssertEqual(h.undoStack.count, 2, "4+4 bytes fit in 10, a third doesn't")
        h.record(Data(count: 50))
        XCTAssertEqual(h.undoStack.count, 1, "a single snapshot bigger than the cap is still kept")
        XCTAssertEqual(h.undoStack.first?.count, 50)
    }
}
