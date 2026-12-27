import XCTest
import UIKit
import PDFKit
@testable import DocxEditor

/// Big-file stress tests: every document operation, both directions, on large inputs (a 300-page / ~150,000-word
/// .docx with headings, lists, mixed formatting, 50 tables and 50 photos; a Word-style .docx with 15,000 paragraphs;
/// ten 12 MP camera photos). Each run prints a "LARGE:" line with time and peak memory, and fails if memory grows
/// past `limitMB` (an iPhone kills apps at roughly 1.5–3 GB, so this leaves a wide safety margin).
final class LargeFileTests: XCTestCase {

    private let limitMB = 700
    static let pages = 300
    static let imageCount = 50
    static let wordParagraphs = 15_000
    static let marker = "FinalPageMarker"
    static let findWord = "Zephyr"
    static let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)

    private static var cachedPhoto: Data?
    private static var cachedModel: DocxModel?
    private static var cachedDocx: Data?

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

    static func mb(_ bytes: Int) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }

    // MARK: Inputs

    /// A photo-like JPEG (gradient plus grain, so it compresses like a real picture rather than flat colour).
    static func photoJPEG(_ w: Int, _ h: Int) -> Data {
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        var seed: UInt32 = 12345
        bytes.withUnsafeMutableBufferPointer { p in
            for y in 0..<h {
                let g = UInt8(truncatingIfNeeded: y * 200 / h)
                for x in 0..<w {
                    seed = seed &* 1_103_515_245 &+ 12345
                    let n = UInt8(truncatingIfNeeded: seed >> 28) // 0...15
                    let i = (y * w + x) * 4
                    p[i] = UInt8(truncatingIfNeeded: x * 200 / w) &+ n
                    p[i + 1] = g &+ n
                    p[i + 2] = 120 &+ n
                }
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                         space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)!
    }

    /// 1600 px is the size the app itself stores inserted photos at.
    static func photo() -> Data {
        if let p = cachedPhoto { return p }
        let p = photoJPEG(1600, 1200)
        cachedPhoto = p
        return p
    }

    static let vocabulary = ["report", "market", "growth", "customer", "delivery", "invoice", "planning", "quality",
                             "review", "budget", "service", "product", "team", "schedule", "design", "support",
                             "network", "contract", "pricing", "results", "training", "safety", "partner", "region"]

    static func sentence(_ seed: Int) -> String {
        var words: [String] = []
        for k in 0..<22 { words.append(vocabulary[(seed * 7 + k * 13 + k * k) % vocabulary.count]) }
        words[0] = words[0].capitalized
        return words.joined(separator: " ") + "."
    }

    static func textRun(_ text: String, bold: Bool = false, italic: Bool = false, underline: Bool = false,
                        strike: Bool = false, size: Double? = nil, color: String? = nil, highlight: String? = nil) -> DocxInline {
        .run(DocxRun(text: text, bold: bold, italic: italic, underline: underline, strike: strike,
                     size: size, color: color, highlight: highlight))
    }

    /// ~300 Word pages: a heading per page, four ~110-word paragraphs with bold / italic / underline / colour /
    /// highlight / size / strike runs, a bullet and a numbered list, and every 6th page a table and a photo.
    static func bigModel() -> DocxModel {
        if let m = cachedModel { return m }
        let picture = photo()
        let n = vocabulary.count
        var blocks: [DocxBlock] = []
        var seed = 0
        func s() -> String {
            seed += 1
            return sentence(seed)
        }
        var figure = 0
        for p in 0..<pages {
            if p % 10 == 0 {
                blocks.append(.paragraph(DocxParagraph(inlines: [textRun("Chapter \(p / 10 + 1)")], heading: 1, alignment: .center)))
            } else {
                blocks.append(.paragraph(DocxParagraph(inlines: [textRun("Section \(p + 1)")], heading: p % 2 == 0 ? 2 : 3)))
            }
            blocks.append(.paragraph(DocxParagraph(inlines: [
                textRun("Page \(p + 1) opens with "), textRun(findWord, bold: true), textRun(" " + s() + " "),
                textRun(s() + " ", italic: true), textRun(s() + " " + s() + " " + s()),
            ])))
            blocks.append(.paragraph(DocxParagraph(inlines: [
                textRun(s() + " "), textRun(s() + " ", bold: true), textRun(s() + " "),
                textRun(s() + " ", underline: true, color: "DC2626"), textRun(s()),
            ])))
            blocks.append(.paragraph(DocxParagraph(inlines: [
                textRun(s() + " "), textRun(s() + " ", highlight: "FFFF00"), textRun(s() + " " + s() + " "),
                textRun(s(), strike: true, size: 14),
            ])))
            blocks.append(.paragraph(DocxParagraph(inlines: [
                textRun(s() + " ", bold: true, italic: true), textRun(s() + " " + s() + " " + s() + " " + s()),
            ], alignment: .justify)))
            for b in 1...3 {
                let text = "Bullet \(b) on page \(p + 1) about \(vocabulary[(p + b) % n]) and \(vocabulary[(p * 3 + b) % n])"
                blocks.append(.paragraph(DocxParagraph(inlines: [textRun(text)], list: .bullet)))
            }
            for b in 1...3 {
                let text = "Step \(b) on page \(p + 1) checks \(vocabulary[(p + 2 * b) % n]) with the \(vocabulary[(p + 5 * b) % n]) team"
                blocks.append(.paragraph(DocxParagraph(inlines: [textRun(text)], list: .numbered)))
            }
            if p % 6 == 0 {
                var rows = [["Item", "Quarter", "Amount", "Owner"]]
                for r in 1...4 { rows.append(["Item \(p) row \(r)", "Q\(r)", "\(1000 + p * r)", vocabulary[(p + r) % n]]) }
                blocks.append(.table(DocxTable(rows: rows)))
                figure += 1
                blocks.append(.paragraph(DocxParagraph(
                    inlines: [.image(DocxImage(data: picture, ext: "jpeg", width: 432, height: 324))], alignment: .center)))
                blocks.append(.paragraph(DocxParagraph(inlines: [textRun("Figure \(figure) for page \(p + 1)", italic: true)],
                                                       alignment: .center)))
            }
        }
        blocks.append(.paragraph(DocxParagraph(inlines: [textRun(marker + " closes the document.")])))
        let m = DocxModel(blocks: blocks)
        cachedModel = m
        return m
    }

    static func bigDocx() -> Data {
        if let d = cachedDocx { return d }
        let d = DocxWriter.write(bigModel(), date: fixedDate)
        cachedDocx = d
        return d
    }

    /// Words in the document's own text (paragraphs + table cells), counted by spaces.
    static func expectedWords(_ model: DocxModel) -> Int {
        let cells = model.tables.flatMap { $0.rows.flatMap { $0 } }
        let all = (model.paragraphs.map(\.text) + cells).joined(separator: "\n")
        return all.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).count
    }

    /// A .docx written the way Word writes one: deflated parts, a real styles.xml / numbering.xml, rsid attributes,
    /// proofing marks, bookmarks, character styles and text split over several runs.
    static func handBuiltWordDocx() -> Data {
        let ns = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
        let rsids = ["00A1B2C3", "00D4E5F6", "0012AB34"]
        var body = ""
        body.reserveCapacity(wordParagraphs * 700)
        for i in 0..<wordParagraphs {
            let rsid = rsids[i % rsids.count]
            switch i % 100 {
            case 0:
                body += "<w:p w:rsidR=\"\(rsid)\"><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr>"
                body += "<w:r><w:t>Part \(i / 100 + 1)</w:t></w:r></w:p>\n"
            case 1...3:
                body += "<w:p w:rsidR=\"\(rsid)\"><w:pPr><w:pStyle w:val=\"ListBullet\"/></w:pPr>"
                body += "<w:r><w:t>Term \(i) applies to both parties</w:t></w:r></w:p>\n"
            case 4...6:
                body += "<w:p w:rsidR=\"\(rsid)\"><w:pPr><w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"2\"/></w:numPr></w:pPr>"
                body += "<w:r><w:t>Clause \(i) is numbered</w:t></w:r></w:p>\n"
            default:
                body += "<w:p w:rsidR=\"\(rsid)\" w:rsidRDefault=\"00C4A1F2\">"
                if i % 7 == 0 { body += "<w:pPr><w:jc w:val=\"both\"/></w:pPr>" }
                body += "<w:r w:rsidRPr=\"00112233\"><w:t xml:space=\"preserve\">Line \(i) of the long </w:t></w:r>"
                body += "<w:proofErr w:type=\"spellStart\"/><w:r><w:rPr><w:rStyle w:val=\"Strong\"/></w:rPr>"
                body += "<w:t>contract</w:t></w:r><w:proofErr w:type=\"spellEnd\"/>"
                body += "<w:bookmarkStart w:id=\"\(i)\" w:name=\"_Ref\(i)\"/>"
                body += "<w:r><w:t xml:space=\"preserve\"> text that Word split into several runs for legal review and approval,</w:t></w:r>"
                body += "<w:r><w:t xml:space=\"preserve\"> and final signature by both parties.</w:t></w:r><w:bookmarkEnd w:id=\"\(i)\"/></w:p>\n"
            }
        }
        let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        var document = header + "<w:document \(ns)><w:body>\n"
        document += body
        document += "<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/></w:sectPr></w:body></w:document>"

        var styles = header + "<w:styles \(ns)><w:docDefaults><w:rPrDefault><w:rPr><w:sz w:val=\"22\"/></w:rPr></w:rPrDefault></w:docDefaults>"
        styles += "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/></w:style>"
        styles += "<w:style w:type=\"paragraph\" w:styleId=\"Heading1\"><w:name w:val=\"heading 1\"/><w:basedOn w:val=\"Normal\"/>"
        styles += "<w:rPr><w:b/><w:sz w:val=\"32\"/></w:rPr></w:style>"
        styles += "<w:style w:type=\"paragraph\" w:styleId=\"ListBullet\"><w:name w:val=\"List Bullet\"/><w:basedOn w:val=\"Normal\"/></w:style>"
        styles += "<w:style w:type=\"character\" w:styleId=\"Strong\"><w:name w:val=\"Strong\"/><w:rPr><w:b/></w:rPr></w:style>"
        styles += "</w:styles>"

        var numbering = header + "<w:numbering \(ns)>"
        numbering += "<w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"bullet\"/></w:lvl></w:abstractNum>"
        numbering += "<w:abstractNum w:abstractNumId=\"1\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"decimal\"/></w:lvl></w:abstractNum>"
        numbering += "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num><w:num w:numId=\"2\"><w:abstractNumId w:val=\"1\"/></w:num>"
        numbering += "</w:numbering>"

        let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        var rootRels = header + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        rootRels += "<Relationship Id=\"rId1\" Type=\"\(relNS)/officeDocument\" Target=\"word/document.xml\"/></Relationships>"
        var docRels = header + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        docRels += "<Relationship Id=\"rId1\" Type=\"\(relNS)/styles\" Target=\"styles.xml\"/>"
        docRels += "<Relationship Id=\"rId2\" Type=\"\(relNS)/numbering\" Target=\"numbering.xml\"/></Relationships>"

        var zip = ZipWriter(date: fixedDate)
        zip.add("[Content_Types].xml", Data(DocxWriter.contentTypesXML.utf8), method: .deflated)
        zip.add("_rels/.rels", Data(rootRels.utf8), method: .deflated)
        zip.add("word/document.xml", Data(document.utf8), method: .deflated)
        zip.add("word/styles.xml", Data(styles.utf8), method: .deflated)
        zip.add("word/numbering.xml", Data(numbering.utf8), method: .deflated)
        zip.add("word/_rels/document.xml.rels", Data(docRels.utf8), method: .deflated)
        return zip.finish()
    }

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("large-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    private func fileMB(_ url: URL) -> String {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return Self.mb(size)
    }

    /// Strict block-by-block comparison that names the first block that differs.
    private func assertSameBlocks(_ actual: DocxModel, _ expected: DocxModel, _ label: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.blocks.count, expected.blocks.count, "\(label): block count", file: file, line: line)
        for i in 0..<min(actual.blocks.count, expected.blocks.count) where actual.blocks[i] != expected.blocks[i] {
            XCTFail("\(label): first difference at block \(i):\n\(actual.blocks[i])\nexpected\n\(expected.blocks[i])",
                    file: file, line: line)
            return
        }
    }

    private func lastPagesText(_ doc: PDFDocument, _ count: Int = 2) -> String {
        let from = max(0, doc.pageCount - count)
        return (from..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
    }

    // MARK: .docx write / read (both directions)

    func testLargeDocxWriteAndReadKeepsEverything() throws {
        let model = Self.bigModel()
        let words = Self.expectedWords(model)
        print("LARGE: input model | \(Self.pages) pages | \(model.blocks.count) blocks | \(words) words | \(Self.imageCount) photos")
        XCTAssertGreaterThan(words, 140_000)

        let docx = track("model→.docx (300 pages, 50 photos, 50 tables)", { DocxWriter.write(model, date: Self.fixedDate) },
                         detail: { Self.mb($0.count) })
        let entries = try track("unzip .docx", { try ZipReader.entries(docx) }, detail: { "\($0.count) parts" })
        XCTAssertEqual(entries.keys.filter { $0.hasPrefix("word/media/") }.count, Self.imageCount)
        let xml = try XCTUnwrap(entries["word/document.xml"])
        let root = track("parse document.xml (\(Self.mb(xml.count)))", { XMLTree.parse(xml) }, detail: { $0 == nil ? "failed" : "ok" })
        XCTAssertNotNil(root?.child("body"))

        let parsed = try track(".docx→model", { try DocxReader.read(docx) }, detail: { "\($0.blocks.count) blocks" })
        assertSameBlocks(parsed, model, "model → .docx → model")
        XCTAssertEqual(parsed.tables.count, Self.imageCount)
        XCTAssertEqual(parsed.paragraphs.filter { $0.heading == 1 }.count, Self.pages / 10)
        XCTAssertEqual(parsed.paragraphs.filter { $0.list == .numbered }.count, Self.pages * 3)
        XCTAssertEqual(parsed.paragraphs.flatMap(\.runs).filter { $0.text == Self.findWord && $0.bold }.count, Self.pages)

        // Vice versa: the parsed model writes the very same bytes again.
        let again = track("parsed model→.docx again", { DocxWriter.write(parsed, date: Self.fixedDate) },
                          detail: { Self.mb($0.count) })
        XCTAssertTrue(again == docx, "re-saving an opened document must not change it")
    }

    func testLargeDeflatedDocxLikeWordWrites() throws {
        let model = Self.bigModel()
        let stored = try ZipReader.read(Self.bigDocx())
        let packed = track("re-zip 300-page .docx with deflate", { () -> Data in
            var zip = ZipWriter(date: Self.fixedDate)
            for e in stored { zip.add(e.name, e.data, method: .deflated) }
            return zip.finish()
        }, detail: { Self.mb($0.count) })
        let parsed = try track("deflated .docx→model", { try DocxReader.read(packed) }, detail: { "\($0.blocks.count) blocks" })
        assertSameBlocks(parsed, model, "deflated .docx")
    }

    // MARK: .docx ↔ editor text

    @MainActor
    func testLargeDocxToEditorTextAndBack() throws {
        let docx = Self.bigDocx()
        let model = Self.bigModel()
        let text = try track(".docx→editor text (open)", { DocxAttributed.attributedString(from: try DocxReader.read(docx)) },
                             detail: { "\($0.length) chars" })
        XCTAssertTrue(text.string.contains("• Bullet 1 on page 1 "))
        XCTAssertTrue(text.string.contains("3. Step 3 on page 300 "))
        XCTAssertTrue(text.string.hasSuffix(Self.marker + " closes the document."))

        let back = track("editor text→model", { DocxAttributed.model(from: text) }, detail: { "\($0.blocks.count) blocks" })
        assertSameBlocks(back, model, "editor text → model")

        // Vice versa: save the editor text as .docx and open it again.
        let saved = track("editor text→.docx (save)", { DocxWriter.write(back, date: Self.fixedDate) }, detail: { Self.mb($0.count) })
        let reopened = try track("saved .docx→model", { try DocxReader.read(saved) }, detail: { "\($0.blocks.count) blocks" })
        assertSameBlocks(reopened, model, "editor → .docx → model")
    }

    @MainActor
    func testLargeDocumentPhotosAreShownScreenSized() throws {
        let model = Self.bigModel()
        let text = track("open 50 photos as editor attachments", { DocxAttributed.attributedString(from: model) },
                         detail: { "\($0.length) chars" })
        var attachments: [ImageAttachment] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: []) { value, _, _ in
            if let a = value as? ImageAttachment { attachments.append(a) }
        }
        XCTAssertEqual(attachments.count, Self.imageCount)
        track("draw every photo (scroll through)", {
            for a in attachments {
                autoreleasepool {
                    let size = a.bounds.size
                    _ = UIGraphicsImageRenderer(size: size).image { _ in a.image?.draw(in: CGRect(origin: .zero, size: size)) }
                }
            }
        }, detail: { _ in "\(attachments.count) drawn" })
        for a in attachments {
            let shown = try XCTUnwrap(a.image)
            XCTAssertLessThanOrEqual(max(shown.size.width, shown.size.height) * shown.scale, 901, "on-screen copy is screen-sized")
            XCTAssertEqual(a.imageData.count, Self.photo().count, "original bytes are kept for saving")
        }
    }

    @MainActor
    func testTenCameraPhotosInOneDocument() throws {
        let jpeg = Self.photoJPEG(4032, 3024)
        var blocks: [DocxBlock] = []
        for i in 0..<10 {
            blocks.append(.paragraph(DocxParagraph(inlines: [Self.textRun("Photo \(i + 1)")])))
            blocks.append(.paragraph(DocxParagraph(inlines: [.image(DocxImage(data: jpeg, ext: "jpeg", width: 432, height: 324))])))
        }
        let model = DocxModel(blocks: blocks)
        let docx = track("10 camera photos (12 MP)→.docx", { DocxWriter.write(model) }, detail: { Self.mb($0.count) })
        let parsed = try track(".docx with 10 camera photos→model", { try DocxReader.read(docx) }, detail: { "\($0.blocks.count) blocks" })
        XCTAssertTrue(parsed == model, "photos survive the round trip byte for byte")

        let text = track("open + draw 10 camera photos", { () -> NSAttributedString in
            let t = DocxAttributed.attributedString(from: parsed)
            t.enumerateAttribute(.attachment, in: NSRange(location: 0, length: t.length), options: []) { value, _, _ in
                guard let a = value as? ImageAttachment else { return }
                autoreleasepool {
                    let size = a.bounds.size
                    _ = UIGraphicsImageRenderer(size: size).image { _ in a.image?.draw(in: CGRect(origin: .zero, size: size)) }
                }
            }
            return t
        }, detail: { "\($0.length) chars" })

        let pdf = track("10 camera photos→PDF", { Exporter.pdf(text) }, detail: { Self.mb($0.count) })
        let doc = try XCTUnwrap(PDFDocument(data: pdf))
        XCTAssertGreaterThanOrEqual(doc.pageCount, 4)
        XCTAssertTrue(lastPagesText(doc).contains("Photo 10"))
    }

    // MARK: Export (PDF, RTF, plain text) and back

    @MainActor
    func testLargeDocxToPDF() throws {
        let docx = Self.bigDocx()
        let text = try track(".docx→editor text", { DocxAttributed.attributedString(from: try DocxReader.read(docx)) },
                             detail: { "\($0.length) chars" })
        let pdf = track("300-page .docx→PDF", { Exporter.pdf(text) }, detail: { Self.mb($0.count) })
        let doc = try XCTUnwrap(PDFDocument(data: pdf))
        print("LARGE: 300-page .docx→PDF | \(doc.pageCount) pages")
        XCTAssertGreaterThan(doc.pageCount, 250)
        XCTAssertTrue(doc.page(at: 0)?.string?.contains("Chapter 1") ?? false)
        XCTAssertTrue(lastPagesText(doc).contains(Self.marker), "PDF must reach the end of the document")
    }

    @MainActor
    func testLargeDocxToRTFAndPlainTextAndBack() throws {
        let model = Self.bigModel()
        let text = DocxAttributed.attributedString(from: model)

        let rtf = try XCTUnwrap(track("editor text→RTF", { Exporter.rtf(text) }, detail: { $0.map { Self.mb($0.count) } ?? "nil" }))
        let reopened = try track("RTF→attributed text (reopen)", {
            try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        }, detail: { "\($0.length) chars" })
        XCTAssertTrue(reopened.string.contains(Self.marker))
        let hits = TextTools.ranges(of: Self.findWord, in: reopened.string, caseSensitive: true)
        XCTAssertEqual(hits.count, Self.pages)
        let font = hits.first.flatMap { reopened.attribute(.font, at: $0.location, effectiveRange: nil) as? UIFont }
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.traitBold) ?? false, "bold survives RTF")

        let plain = track("editor text→plain text", { Exporter.plainText(text) }, detail: { Self.mb($0.count) })
        let string = String(decoding: plain, as: UTF8.self)
        XCTAssertEqual(string, model.plainText)

        // Vice versa: the plain text back into a .docx (the app's .txt import path).
        let docx = track("plain text→.docx", { DocxWriter.write(DocBuilder.plain(string)) }, detail: { Self.mb($0.count) })
        let parsed = try track("text .docx→model", { try DocxReader.read(docx) }, detail: { "\($0.paragraphs.count) paragraphs" })
        XCTAssertEqual(parsed.paragraphs.map(\.text), string.components(separatedBy: "\n"))
    }

    // MARK: Word count, statistics, find & replace

    @MainActor
    func testLargeWordCountStatsFindAndReplace() throws {
        let model = Self.bigModel()
        let expected = Self.expectedWords(model)
        let plain = model.plainText
        let words = track("word count (\(Self.mb(plain.utf8.count)))", { TextTools.wordCount(plain) }, detail: { "\($0) words" })
        XCTAssertEqual(Double(words), Double(expected), accuracy: Double(expected) * 0.02)
        let stats = track("statistics", { TextTools.stats(plain) }, detail: { "\($0.words) words, \($0.paragraphs) paragraphs" })
        XCTAssertEqual(stats.words, words)
        XCTAssertGreaterThan(stats.readingMinutes, 500)

        let found = track("find all", { TextTools.ranges(of: Self.findWord.lowercased(), in: plain, caseSensitive: false) },
                          detail: { "\($0.count) matches" })
        XCTAssertEqual(found.count, Self.pages)

        let text = NSMutableAttributedString(attributedString: DocxAttributed.attributedString(from: model))
        let replaced = track("replace all", { TextTools.replaceAll(Self.findWord, with: "Aurora", in: text, caseSensitive: true) },
                             detail: { "\($0) replaced" })
        XCTAssertEqual(replaced, Self.pages)
        XCTAssertTrue(TextTools.ranges(of: Self.findWord, in: text.string, caseSensitive: true).isEmpty)
        let parsed = try DocxReader.read(DocxWriter.write(DocxAttributed.model(from: text)))
        XCTAssertEqual(parsed.paragraphs.flatMap(\.runs).filter { $0.text == "Aurora" && $0.bold }.count, Self.pages,
                       "replacements keep the bold formatting of the word they replace")
    }

    @MainActor
    func testLargeDocumentInEditorView() throws {
        let model = Self.bigModel()
        let text = DocxAttributed.attributedString(from: model)
        let tv = track("editor view opens 300-page document", { () -> UITextView in
            let view = UITextView(usingTextLayoutManager: false)
            view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            view.attributedText = text
            return view
        }, detail: { "\($0.textStorage.length) chars" })
        let controller = EditorController()
        controller.attach(tv)

        let count = track("editor find (match count)", { controller.matchCount(Self.findWord, caseSensitive: true) },
                          detail: { "\($0) matches" })
        XCTAssertEqual(count, Self.pages)
        XCTAssertTrue(controller.findNext(Self.findWord, caseSensitive: true))
        let replaced = track("editor replace all", { controller.replaceAll(Self.findWord, with: "Aurora", caseSensitive: true) },
                             detail: { "\($0) replaced" })
        XCTAssertEqual(replaced, Self.pages)
        XCTAssertEqual(controller.matchCount(Self.findWord, caseSensitive: true), 0)

        track("editor word count", { controller.recount() }, detail: { _ in "\(controller.wordCount) words" })
        let expected = Double(Self.expectedWords(model))
        XCTAssertEqual(Double(controller.wordCount), expected, accuracy: expected * 0.02)
        let stats = track("editor statistics", { controller.stats() }, detail: { "\($0.words) words" })
        XCTAssertEqual(stats.words, controller.wordCount)

        let snapshot = try XCTUnwrap(controller.snapshot())
        let saved = track("editor snapshot→.docx", { DocxWriter.write(DocxAttributed.model(from: snapshot)) },
                          detail: { Self.mb($0.count) })
        let parsed = try DocxReader.read(saved)
        XCTAssertEqual(parsed.paragraphs.flatMap(\.runs).filter { $0.text == "Aurora" && $0.bold }.count, Self.pages)
        XCTAssertEqual(parsed.paragraphs.count, model.paragraphs.count)
        XCTAssertEqual(parsed.tables.count, model.tables.count)
    }

    // MARK: Library (create, open, save, import, summary, duplicate)

    @MainActor
    func testLargeDocumentLibraryCreateOpenSaveImport() throws {
        let model = Self.bigModel()
        let dir = try tempDir()
        let library = DocumentLibrary(directory: dir.appendingPathComponent("library", isDirectory: true))

        let url = try XCTUnwrap(track("library create (write 300-page .docx)", { library.create(name: "Big report", model: model) },
                                      detail: { $0.map { self.fileMB($0) } ?? "nil" }))
        let text = try track("library open (.docx→editor text)", { try library.load(url) }, detail: { "\($0.length) chars" })
        XCTAssertTrue(text.string.hasSuffix(Self.marker + " closes the document."))

        let edited = NSMutableAttributedString(attributedString: text)
        edited.append(NSAttributedString(string: "\nAppendix added after opening", attributes: DocxStyle.bodyAttributes))
        let ok = track("library save (editor text→.docx)", { library.save(edited, to: url) }, detail: { "\($0)" })
        XCTAssertTrue(ok)
        let reread = try DocxReader.read(Data(contentsOf: url))
        XCTAssertEqual(reread.paragraphs.last?.text, "Appendix added after opening")
        XCTAssertEqual(reread.paragraphs.count, model.paragraphs.count + 1)
        XCTAssertEqual(reread.paragraphs.flatMap(\.inlines).filter { if case .image = $0 { return true } else { return false } }.count,
                       Self.imageCount)

        let summary = track("library summary (row word count)", { DocumentLibrary.summary(of: url) },
                            detail: { "\($0?.words ?? 0) words" })
        let expected = Double(Self.expectedWords(model))
        XCTAssertEqual(Double(summary?.words ?? 0), expected, accuracy: expected * 0.02)
        XCTAssertTrue(summary?.snippet.hasPrefix("Chapter 1") ?? false)

        let incoming = dir.appendingPathComponent("Incoming report.docx")
        try FileManager.default.copyItem(at: url, to: incoming)
        let importedDocx = track("library import .docx", { library.importFile(incoming) }, detail: { $0?.lastPathComponent ?? "nil" })
        XCTAssertNotNil(importedDocx)

        let txt = dir.appendingPathComponent("Big notes.txt")
        try Data(model.plainText.utf8).write(to: txt)
        let importedTxt = try XCTUnwrap(track("library import \(fileMB(txt)) .txt→.docx", { library.importFile(txt) },
                                              detail: { $0.map { self.fileMB($0) } ?? "nil" }))
        let fromText = try DocxReader.read(Data(contentsOf: importedTxt))
        XCTAssertEqual(fromText.paragraphs.map(\.text), model.plainText.components(separatedBy: "\n"))

        let item = try XCTUnwrap(library.docs.first { $0.url == url })
        let copy = track("library duplicate", { library.duplicate(item) }, detail: { $0?.lastPathComponent ?? "nil" })
        XCTAssertNotNil(copy)
        XCTAssertEqual(library.docs.count, 4)
    }

    // MARK: A Word-style .docx with many paragraphs

    @MainActor
    func testHandBuiltWordDocxWithManyParagraphs() throws {
        let docx = Self.handBuiltWordDocx()
        print("LARGE: input Word-style .docx | \(Self.wordParagraphs) paragraphs | \(Self.mb(docx.count)) deflated")

        let model = try track("Word-style .docx→model", { try DocxReader.read(docx) }, detail: { "\($0.paragraphs.count) paragraphs" })
        let paragraphs = model.paragraphs
        XCTAssertEqual(paragraphs.count, Self.wordParagraphs)
        XCTAssertEqual(paragraphs.filter { $0.heading == 1 }.count, Self.wordParagraphs / 100)
        XCTAssertEqual(paragraphs.filter { $0.list == .bullet }.count, Self.wordParagraphs / 100 * 3)
        XCTAssertEqual(paragraphs.filter { $0.list == .numbered }.count, Self.wordParagraphs / 100 * 3)
        XCTAssertEqual(paragraphs[7].alignment, .justify)
        let last = try XCTUnwrap(paragraphs.last)
        XCTAssertEqual(last.text, "Line \(Self.wordParagraphs - 1) of the long contract text that Word split into several runs for legal review and approval, and final signature by both parties.")
        XCTAssertEqual(last.runs.map(\.bold), [false, true, false], "split runs merge back; the Strong style is bold")
        XCTAssertEqual(last.runs.first?.size, 11, "the document default size (11 pt) is kept")

        let text = track("Word-style model→editor text", { DocxAttributed.attributedString(from: model) }, detail: { "\($0.length) chars" })
        let pdf = track("\(Self.wordParagraphs) paragraphs→PDF", { Exporter.pdf(text) }, detail: { Self.mb($0.count) })
        let doc = try XCTUnwrap(PDFDocument(data: pdf))
        print("LARGE: Word-style .docx→PDF | \(doc.pageCount) pages")
        XCTAssertGreaterThan(doc.pageCount, 500, "longer than the old 500-page export cap")
        XCTAssertTrue(lastPagesText(doc).contains("Line \(Self.wordParagraphs - 1)"), "PDF must reach the last paragraph")

        // Vice versa: the editor text saved as .docx and opened again keeps every paragraph and its formatting.
        let saved = track("Word-style editor text→.docx", { DocxWriter.write(DocxAttributed.model(from: text)) },
                          detail: { Self.mb($0.count) })
        let reread = try track("re-saved .docx→model", { try DocxReader.read(saved) }, detail: { "\($0.paragraphs.count) paragraphs" })
        assertSameBlocks(reread, model, "Word .docx → editor → .docx")
    }
}
