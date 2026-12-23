import Foundation
import PDFKit

struct FittedText: Equatable {
    let text: String
    let wasTruncated: Bool
}

/// Reads text from .txt / .pdf files and trims it to fit the on-device model's context window.
enum DocumentText {
    /// About 1,500 tokens: leaves room in the ~4K context for instructions, history and the answer.
    /// Counted in Latin letters, see `size(of:)`.
    static let maxCharacters = 6000

    /// How many Latin letters take the same room in the model. A Chinese, Japanese, Korean or Hindi
    /// character needs about a whole token, a token holds about four Latin letters.
    static func size(of character: Character) -> Int {
        guard let scalar = character.unicodeScalars.first?.value else { return 1 }
        switch scalar {
        case 0..<0x0530, 0x2000..<0x2070: return 1 // Latin, Greek, Cyrillic, dashes and quotes
        case 0x0530..<0x0900: return 2 // Hebrew, Arabic
        default: return 4
        }
    }

    static func isTooLong(_ text: String, limit: Int = maxCharacters) -> Bool {
        cutIndex(in: text, limit: limit) != nil
    }

    /// Where the text stops fitting, nil when all of it fits.
    private static func cutIndex(in text: String, limit: Int) -> String.Index? {
        var used = 0
        for index in text.indices {
            used += size(of: text[index])
            if used > limit { return index }
        }
        return nil
    }

    /// Unifies line endings, trims each line and collapses runs of blank lines.
    static func normalize(_ raw: String) -> String {
        let unified = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        var blankRun = 0
        for line in unified.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                blankRun += 1
                if blankRun > 1 { continue }
            } else {
                blankRun = 0
            }
            lines.append(trimmed)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Normalizes and truncates at a word boundary, appending "…" when shortened.
    static func fit(_ raw: String, limit: Int = maxCharacters) -> FittedText {
        let clean = normalize(raw)
        guard isTooLong(clean, limit: limit) else { return FittedText(text: clean, wasTruncated: false) }
        let end = cutIndex(in: clean, limit: max(limit - 1, 1)) ?? clean.endIndex
        var cut = String(clean[..<end])
        let budget: Int = cut.count
        if let space = cut.lastIndex(where: { $0 == " " || $0 == "\n" }) {
            let kept: Int = cut.distance(from: cut.startIndex, to: space)
            if kept > budget - 200 { cut = String(cut[..<space]) }
        }
        return FittedText(text: cut + "…", wasTruncated: true)
    }

    /// Plain text from a PDF (PDFKit) or a text file. Returns nil when the file can't be read.
    static func extract(from url: URL) -> String? {
        if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: url) else { return nil }
            // Only the beginning is used, so a long book isn't read to its end.
            var text = ""
            for number in 0..<pdf.pageCount {
                guard let page = pdf.page(at: number)?.string else { continue }
                text += page + "\n"
                if fit(text).wasTruncated { break }
            }
            return text
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        // Windows saves some text files as UTF-16. They start with one of these two marks.
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .isoLatin1)
    }
}
