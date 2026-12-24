import Foundation

enum EPImportError: Error, Equatable {
    case unsupported
    case protectedBook
    case lockedPDF
    case damaged
    case empty
    case tooLarge
    case unreadable

    var title: String {
        switch self {
        case .unsupported: return "This file type isn't supported"
        case .protectedBook: return "This book is copy-protected"
        case .lockedPDF: return "This PDF is locked"
        case .damaged: return "This file seems damaged"
        case .empty: return "No text found"
        case .tooLarge: return "This file is too large"
        case .unreadable: return "The file couldn't be opened"
        }
    }

    var message: String {
        switch self {
        case .unsupported: return "EarPages reads PDF, EPUB, TXT and RTF files."
        case .protectedBook:
            return "Its publisher or store locked it (DRM), so only the store's own app can open it. Books without copy protection work fine."
        case .lockedPDF: return "It needs a password or doesn't allow its text to be read. If it's yours, save a copy without the password and add that."
        case .damaged: return "Try downloading it again, then add the new copy."
        case .empty: return "There are no words in this file for a voice to read."
        case .tooLarge: return "Try splitting it into smaller files."
        case .unreadable: return "If it's in iCloud, wait until it has finished downloading and try again."
        }
    }
}

/// Writes a book's text to disk chapter by chapter, so a whole book never has to be in memory.
/// Very long chapters are split into parts.
final class ChapterWriter {
    static let partLimit = 40_000
    static let totalLimit = 60_000_000

    private(set) var chapters: [EPChapter] = []
    /// The first text of the book, for language detection.
    private(set) var sample = ""

    private let directory: URL
    private let prefix: String
    private var title: String?
    private var part = 1
    private var buffer = ""
    private var bufferLength = 0
    private var total = 0

    init(directory: URL, prefix: String = "c") {
        self.directory = directory
        self.prefix = prefix
    }

    var hasOpenChapter: Bool { title != nil }

    /// Starts a new chapter. A chapter that never gets any text is dropped.
    func begin(_ newTitle: String) throws {
        try flush()
        let words = newTitle.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        title = words.isEmpty ? "Untitled" : String(words.prefix(120))
        part = 1
    }

    /// Adds text with paragraphs separated by newlines.
    func append(_ text: String) throws {
        if title == nil { try begin("Start") }
        for line in text.split(whereSeparator: { $0.isNewline }) {
            try Task.checkCancellation()
            let paragraph = line.trimmingCharacters(in: .whitespaces)
            guard !paragraph.isEmpty else { continue }
            let ns = paragraph as NSString
            if ns.length <= Self.partLimit {
                try add(paragraph, ns.length)
            } else {
                for range in SentenceSplitter.pieces(ns, NSRange(location: 0, length: ns.length), limit: Self.partLimit) {
                    try add(ns.substring(with: range), range.length)
                }
            }
        }
    }

    func finish() throws -> [EPChapter] {
        try flush()
        title = nil
        return chapters
    }

    private func add(_ paragraph: String, _ length: Int) throws {
        if bufferLength > 0, bufferLength + length + 1 > Self.partLimit { try flush() }
        if bufferLength > 0 {
            buffer += "\n"
            bufferLength += 1
        }
        buffer += paragraph
        bufferLength += length
        total += length
        guard total <= Self.totalLimit else { throw EPImportError.tooLarge }
        if sample.utf8.count < 2_000 { sample += String(paragraph.prefix(1_000)) + "\n" }
    }

    private func flush() throws {
        guard bufferLength > 0, let title else { return }
        let file = "\(prefix)\(chapters.count).txt"
        try Data(buffer.utf8).write(to: directory.appendingPathComponent(file), options: .atomic)
        chapters.append(EPChapter(title: part == 1 ? title : "\(title) · \(part)", file: file, length: bufferLength))
        part += 1
        buffer = ""
        bufferLength = 0
    }
}
