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
}

/// PDFs live as plain files in Documents/Scanly (visible in the Files app). Everything stays on-device.
@MainActor
final class DocumentStore: ObservableObject {
    @Published private(set) var docs: [DocItem] = []
    let dir: URL

    init(directory: URL? = nil) {
        dir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Scanly", isDirectory: true)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetData") { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
        if args.contains("-sampleData") && docs.isEmpty { seedSamples() }
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        docs = files.filter { $0.pathExtension.lowercased() == "pdf" }.map { url in
            let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return DocItem(url: url, modified: v?.contentModificationDate ?? Date(),
                           pageCount: PDFDocument(url: url)?.pageCount ?? 0,
                           bytes: Int64(v?.fileSize ?? 0))
        }
        .sorted { $0.modified > $1.modified }
    }

    /// Saves PDF data under a unique, filesystem-safe name and returns the new item's URL.
    @discardableResult
    func save(_ data: Data, name: String) -> URL? {
        let url = uniqueURL(for: name)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            reload()
            return url
        } catch {
            return nil
        }
    }

    /// False when the file couldn't be written; the old file is then untouched.
    func overwrite(_ url: URL, with data: Data) -> Bool {
        do { try data.write(to: url, options: [.atomic, .completeFileProtection]) } catch { return false }
        reload()
        return true
    }

    /// False when the file couldn't be renamed.
    @discardableResult
    func rename(_ item: DocItem, to newName: String) -> Bool {
        // The same name again must not become "Name 2".
        guard Self.safeName(newName) != item.name else { return true }
        let target = uniqueURL(for: newName)
        do { try FileManager.default.moveItem(at: item.url, to: target) } catch { return false }
        reload()
        return true
    }

    func delete(_ item: DocItem) {
        try? FileManager.default.removeItem(at: item.url)
        reload()
    }

    func uniqueURL(for name: String) -> URL {
        let base = Self.safeName(name)
        var candidate = dir.appendingPathComponent(base).appendingPathExtension("pdf")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension("pdf")
            n += 1
        }
        return candidate
    }

    /// Strips characters that aren't allowed in file names. Pure, tested.
    nonisolated static func safeName(_ raw: String) -> String {
        let cleaned = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let noExt = cleaned.lowercased().hasSuffix(".pdf") ? String(cleaned.dropLast(4)) : cleaned
        var name = String(noExt.prefix(80))
        // The system's limit is 255 bytes, and one letter can take several. Leave room for " 2.pdf".
        while name.utf8.count > 200 { name.removeLast() }
        return name.isEmpty ? "Document" : name
    }

    nonisolated static func defaultScanName(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm"
        return "Scan \(f.string(from: date))"
    }

    /// Demo documents for first-run QA and screenshots.
    private func seedSamples() {
        func page(_ title: String, lines: [String], tint: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 850, height: 1100)).image { ctx in
                UIColor(white: 0.97, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 850, height: 1100))
                tint.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 850, height: 120))
                (title as NSString).draw(at: CGPoint(x: 50, y: 40), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 40), .foregroundColor: UIColor.white])
                for (i, l) in lines.enumerated() {
                    (l as NSString).draw(at: CGPoint(x: 50, y: 180 + i * 46), withAttributes: [.font: UIFont.systemFont(ofSize: 28), .foregroundColor: UIColor.darkGray])
                }
            }
        }
        let invoice = PDFTools.pdf(from: [
            page("INVOICE #1042", lines: ["Bill to: Acme Corp", "Design services — $1,200", "Hosting — $180", "Total due: $1,380", "Due date: Dec 15"], tint: .systemBlue),
        ])
        save(invoice, name: "Invoice 1042")
        let lease = PDFTools.pdf(from: [
            page("LEASE AGREEMENT", lines: ["Tenant: Jordan Lee", "Unit 4B, 220 Pine St", "Term: 12 months", "Monthly rent: $1,850"], tint: .systemTeal),
            page("SIGNATURES", lines: ["Tenant signature:", "", "Landlord signature:", ""], tint: .systemTeal),
        ])
        save(lease, name: "Lease Agreement")
        let receipt = PDFTools.pdf(from: [
            page("RECEIPT", lines: ["Corner Cafe", "2 × Latte  $9.00", "1 × Bagel  $3.50", "Total  $12.50"], tint: .systemOrange),
        ])
        save(receipt, name: "Cafe Receipt")
    }
}
