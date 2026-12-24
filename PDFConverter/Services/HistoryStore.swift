import Foundation
import PDFKit
import UIKit

/// One finished conversion: its output files live in their own folder under Documents/Conversions.
struct Conversion: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    let kind: ConverterKind
    let date: Date
    var files: [String]
    var note: String?
}

/// One output file: bytes in memory, or a temp file on disk that is moved into the history folder
/// (keeps memory low for big jobs such as hundreds of page images).
struct ConversionOutput {
    let ext: String
    let data: Data?
    let file: URL?

    init(ext: String, data: Data) { self.ext = ext; self.data = data; self.file = nil }
    init(ext: String, file: URL) { self.ext = ext; self.data = nil; self.file = file }
}

struct RecentPDF: Identifiable, Hashable {
    let url: URL
    let title: String
    let date: Date
    var id: URL { url }
}

/// "Recent conversions" history. Everything stays on-device; files are visible in the Files app.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var items: [Conversion] = []
    let root: URL
    private var indexURL: URL { root.appendingPathComponent("index.json") }

    init(directory: URL? = nil, arguments: [String] = ProcessInfo.processInfo.arguments) {
        root = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Conversions", isDirectory: true)
        if arguments.contains("-resetData") { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        load()
        if arguments.contains("-sampleData") && items.isEmpty { seedSamples() }
        #if DEBUG
        // UI tests: files to import at launch, one path per line.
        if directory == nil, let paths = ProcessInfo.processInfo.environment["QA_FILES"] {
            for path in paths.split(separator: "\n") {
                let url = URL(fileURLWithPath: String(path))
                guard let data = try? Data(contentsOf: url) else { continue }
                _ = try? add(kind: .mergePDF, title: url.deletingPathExtension().lastPathComponent,
                             outputs: [ConversionOutput(ext: "pdf", data: data)])
            }
        }
        #endif
    }

    // MARK: Queries

    func folder(for c: Conversion) -> URL { root.appendingPathComponent(c.id.uuidString, isDirectory: true) }

    func urls(for c: Conversion) -> [URL] { c.files.map { folder(for: c).appendingPathComponent($0) } }

    func item(_ id: UUID) -> Conversion? { items.first { $0.id == id } }

    func bytes(for c: Conversion) -> Int64 {
        urls(for: c).reduce(Int64(0)) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Every PDF in the history, newest first — usable as input for the From-PDF converters.
    var recentPDFs: [RecentPDF] {
        items.flatMap { c in
            c.files.filter { $0.lowercased().hasSuffix(".pdf") }.map {
                RecentPDF(url: folder(for: c).appendingPathComponent($0), title: c.title, date: c.date)
            }
        }
    }

    // MARK: Changes

    @discardableResult
    func add(kind: ConverterKind, title: String, outputs: [ConversionOutput], note: String? = nil, date: Date = Date()) throws -> Conversion {
        guard !outputs.isEmpty else { throw ConvertError.empty }
        let cleanTitle = Self.safeName(title)
        let c = Conversion(id: UUID(), title: cleanTitle, kind: kind, date: date,
                           files: Self.fileNames(base: cleanTitle, exts: outputs.map(\.ext)), note: note)
        let dir = folder(for: c)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            for (name, output) in zip(c.files, outputs) {
                let dest = dir.appendingPathComponent(name)
                if let data = output.data {
                    try data.write(to: dest, options: [.atomic, .completeFileProtection])
                } else if let file = output.file {
                    try FileManager.default.moveItem(at: file, to: dest)
                    try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dest.path)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        items.insert(c, at: 0)
        items.sort { $0.date > $1.date }
        persist()
        return c
    }

    func rename(_ c: Conversion, to newTitle: String) {
        guard let i = items.firstIndex(where: { $0.id == c.id }) else { return }
        let title = Self.safeName(newTitle)
        let exts = c.files.map { ($0 as NSString).pathExtension }
        let names = Self.fileNames(base: title, exts: exts)
        let dir = folder(for: c)
        var moved: [String] = []
        for (old, new) in zip(c.files, names) {
            if old == new { moved.append(old); continue }
            do {
                try FileManager.default.moveItem(at: dir.appendingPathComponent(old), to: dir.appendingPathComponent(new))
                moved.append(new)
            } catch {
                moved.append(old)
            }
        }
        items[i].title = title
        items[i].files = moved
        persist()
    }

    func delete(_ c: Conversion) {
        try? FileManager.default.removeItem(at: folder(for: c))
        items.removeAll { $0.id == c.id }
        persist()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([Conversion].self, from: data) else { items = []; return }
        items = decoded
            .filter { FileManager.default.fileExists(atPath: folder(for: $0).path) }
            .sorted { $0.date > $1.date }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: indexURL, options: [.atomic])
    }

    // MARK: Pure helpers (tested)

    /// Strips characters that aren't allowed in file names and any known extension.
    nonisolated static func safeName(_ raw: String) -> String {
        var cleaned = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for ext in [".pdf", ".docx", ".txt", ".jpg", ".png"] where cleaned.lowercased().hasSuffix(ext) {
            cleaned = String(cleaned.dropLast(ext.count))
        }
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        cleaned = String(cleaned.prefix(80))
        // The system's limit is 255 bytes, and one letter can take several. Leave room for " 12.docx".
        while cleaned.utf8.count > 200 { cleaned.removeLast() }
        return cleaned.isEmpty ? "Converted" : cleaned
    }

    /// One file keeps the plain name; several get " 1", " 2", … suffixes.
    nonisolated static func fileNames(base: String, exts: [String]) -> [String] {
        if exts.count == 1 { return ["\(base).\(exts[0])"] }
        return exts.enumerated().map { "\(base) \($0.offset + 1).\($0.element)" }
    }

    nonisolated static func defaultName(_ prefix: String, date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm"
        return "\(prefix) \(f.string(from: date))"
    }

    // MARK: Sample content for first-run QA and screenshots

    private func seedSamples() {
        let now = Date()
        let proposal = """
        This proposal outlines a three-month plan to move the customer portal to a faster, simpler design.

        Goals: cut page load time in half, make invoices easier to find, and let customers update payment details on their own.

        Timeline: discovery in January, design in February, build and launch in March.

        Budget: $18,000, including testing on iPhone, iPad and desktop browsers.
        """
        let proposalPDF = ConvertEngine.textToPDF(
            ConvertEngine.note(title: "Project Proposal", body: proposal, fontSize: 13), paper: PageSize.letterSize)
        let proposalPages = PDFDocument(data: proposalPDF)?.pageCount ?? 1
        try? add(kind: .textToPDF, title: "Project Proposal", outputs: [ConversionOutput(ext: "pdf", data: proposalPDF)],
                 note: "\(proposalPages) page\(proposalPages == 1 ? "" : "s")", date: now.addingTimeInterval(-600))

        func photo(_ top: UIColor, _ bottom: UIColor, _ label: String) -> UIImage {
            let size = CGSize(width: 1200, height: 900)
            return UIGraphicsImageRenderer(size: size).image { ctx in
                let colors = [top.cgColor, bottom.cgColor] as CFArray
                if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
                }
                (label as NSString).draw(at: CGPoint(x: 60, y: 760), withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: 64), .foregroundColor: UIColor.white])
            }
        }
        let trip = ConvertEngine.imagesToPDF([
            photo(.systemOrange, .systemPink, "Beach"),
            photo(.systemTeal, .systemBlue, "Harbor"),
            photo(.systemGreen, .systemIndigo, "Trail"),
        ], pageSize: .a4, margin: MarginOption.small.points, watermark: false)
        try? add(kind: .photosToPDF, title: "Weekend Trip", outputs: [ConversionOutput(ext: "pdf", data: trip)],
                 note: "3 pages", date: now.addingTimeInterval(-3_600))

        let meeting = DocxWriter.document(title: "Meeting Notes", pages: [[
            "Attendees: Jordan, Priya, Sam.",
            "Decisions: launch the new pricing page on Monday.",
            "Next steps: Sam prepares the announcement email.",
        ]])
        try? add(kind: .pdfToWord, title: "Meeting Notes", outputs: [ConversionOutput(ext: "docx", data: meeting)],
                 note: "1 page", date: now.addingTimeInterval(-86_400))

        let receipt = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 1100)).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 1100))
            let lines = ["CORNER CAFE", "2 x Latte     $9.00", "1 x Bagel     $3.50", "Total        $12.50"]
            for (i, l) in lines.enumerated() {
                (l as NSString).draw(at: CGPoint(x: 80, y: 120 + i * 80), withAttributes: [
                    .font: UIFont.monospacedSystemFont(ofSize: 44, weight: i == 0 ? .bold : .regular),
                    .foregroundColor: UIColor.black])
            }
        }
        if let jpg = receipt.jpegData(compressionQuality: 0.85) {
            try? add(kind: .pdfToImages, title: "Cafe Receipt", outputs: [ConversionOutput(ext: "jpg", data: jpg)],
                     note: "1 JPG · 150 DPI", date: now.addingTimeInterval(-172_800))
        }
    }
}
