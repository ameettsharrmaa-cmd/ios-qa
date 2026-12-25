import Foundation
import ImageIO
import PDFKit
import UIKit

/// A converted book in a staging folder, ready to be moved into the library.
struct EPDraft {
    var directory: URL
    var title: String
    var author = ""
    var kind: EPBookKind
    var language: String?
    var chapters: [EPChapter] = []
    var hasCover = false
    var scanPages = 0
    var skippedFiles = 0
}

/// Turns files into chapters of plain text. Everything here runs off the main thread and stops when its task is cancelled.
enum BookImporter {
    static let coverFile = "cover.jpg"
    static let scanFile = "scan.pdf"
    static let maxTextFileSize = 60_000_000

    static func build(file source: URL, into directory: URL, progress: (Double) -> Void) throws -> EPDraft {
        let name = source.lastPathComponent
        let local = directory.appendingPathComponent("source")
        try copy(source, to: local)
        defer { try? FileManager.default.removeItem(at: local) }
        try Task.checkCancellation()

        let fallback = cleanTitle((name as NSString).deletingPathExtension)
        guard let kind = detectKind(of: local, fileExtension: (name as NSString).pathExtension) else {
            throw EPImportError.unsupported
        }
        var draft: EPDraft
        switch kind {
        case .epub: draft = try buildEpub(local, directory, progress)
        case .pdf: draft = try buildPDF(local, directory, progress)
        case .rtf: draft = try buildRTF(local, directory, fallback)
        case .text, .pasted, .welcome: draft = try buildText(local, directory, fallback)
        }
        if draft.title.isEmpty { draft.title = fallback }
        guard !draft.chapters.isEmpty || draft.scanPages > 0 else { throw EPImportError.empty }
        progress(1)
        return draft
    }

    static func build(text: String, title: String, kind: EPBookKind, into directory: URL) throws -> EPDraft {
        let writer = ChapterWriter(directory: directory)
        try TextBook.write(text, to: writer, fallbackTitle: title)
        var draft = EPDraft(directory: directory, title: cleanTitle(title), kind: kind)
        draft.chapters = try writer.finish()
        draft.language = TextDecoding.language(of: writer.sample)
        guard !draft.chapters.isEmpty else { throw EPImportError.empty }
        return draft
    }

    // MARK: - Kinds

    /// Trusts the first bytes of the file before its name.
    static func detectKind(of url: URL, fileExtension: String) -> EPBookKind? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 1024)) ?? Data()
        return kind(head: head, fileExtension: fileExtension)
    }

    static func kind(head: Data, fileExtension: String) -> EPBookKind? {
        let start = String(decoding: head.prefix(1024), as: UTF8.self)
        if start.contains("%PDF-") { return .pdf }
        if start.hasPrefix("{\\rtf") { return .rtf }
        let ext = fileExtension.lowercased()
        if head.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]) {
            // Word files and the like are ZIP archives too.
            return ext == "epub" || start.contains("application/epub+zip") ? .epub : nil
        }
        return ["txt", "text", "md", "markdown", "log"].contains(ext) ? .text : nil
    }

    private static func copy(_ source: URL, to target: URL) throws {
        var coordinationError: NSError?
        var copyError: Error?
        // Coordinated reading waits for iCloud files to be ready.
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { url in
            do {
                try FileManager.default.copyItem(at: url, to: target)
            } catch {
                copyError = error
            }
        }
        if coordinationError != nil || copyError != nil { throw EPImportError.unreadable }
    }

    // MARK: - EPUB

    private static func buildEpub(_ file: URL, _ directory: URL, _ progress: (Double) -> Void) throws -> EPDraft {
        let book = try EpubParser(url: file)
        let writer = ChapterWriter(directory: directory)
        try book.writeChapters(to: writer) { progress($0 * 0.95) }
        var draft = EPDraft(directory: directory, title: cleanTitle(book.title), author: book.author, kind: .epub)
        draft.chapters = try writer.finish()
        draft.language = book.language ?? TextDecoding.language(of: writer.sample)
        draft.skippedFiles = book.skippedFiles
        if let path = book.coverPath, let data = try? book.archive.data(named: path) {
            draft.hasCover = saveCover(imageData: data, to: directory)
        }
        return draft
    }

    private static func saveCover(imageData: Data, to directory: URL) -> Bool {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 900
        ]
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return false }
        return saveCover(UIImage(cgImage: image), to: directory)
    }

    private static func saveCover(_ image: UIImage, to directory: URL) -> Bool {
        guard let jpeg = image.jpegData(compressionQuality: 0.8) else { return false }
        return (try? jpeg.write(to: directory.appendingPathComponent(coverFile), options: .atomic)) != nil
    }

    // MARK: - PDF

    private static func buildPDF(_ file: URL, _ directory: URL, _ progress: (Double) -> Void) throws -> EPDraft {
        guard let document = PDFDocument(url: file) else { throw EPImportError.damaged }
        if document.isLocked { throw EPImportError.lockedPDF }
        // Listening counts as accessibility, which most protected files still allow.
        if !document.allowsCopying && !document.allowsContentAccessibility { throw EPImportError.lockedPDF }
        guard document.pageCount > 0 else { throw EPImportError.empty }

        let writer = ChapterWriter(directory: directory)
        let blank = try PDFBook.write(document, to: writer, scanned: { _ in nil }, progress: { progress($0 * 0.95) })
        let attributes = document.documentAttributes ?? [:]
        let title = attributes[PDFDocumentAttribute.titleAttribute] as? String ?? ""
        let author = attributes[PDFDocumentAttribute.authorAttribute] as? String ?? ""

        var draft = EPDraft(directory: directory, title: isUsefulTitle(title) ? cleanTitle(title) : "",
                            author: author.trimmingCharacters(in: .whitespacesAndNewlines), kind: .pdf)
        draft.chapters = try writer.finish()
        draft.language = TextDecoding.language(of: writer.sample)
        // A few empty pages are normal; many mean the pages are pictures.
        if draft.chapters.isEmpty || blank * 5 >= document.pageCount { draft.scanPages = blank }
        if draft.scanPages > 0 {
            let kept = directory.appendingPathComponent(scanFile)
            do {
                try FileManager.default.copyItem(at: file, to: kept)
            } catch {
                throw EPImportError.unreadable
            }
        }
        if let page = document.page(at: 0) {
            draft.hasCover = autoreleasepool {
                saveCover(page.thumbnail(of: CGSize(width: 600, height: 900), for: .cropBox), to: directory)
            }
        }
        return draft
    }

    /// PDF programs often leave "Microsoft Word - draft3.doc" as the title.
    static func isUsefulTitle(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.count < 3 || t.hasPrefix("untitled") || t.hasPrefix("microsoft word") { return false }
        return ![".doc", ".docx", ".indd", ".qxd", ".tex", ".dvi", ".pdf"].contains { t.hasSuffix($0) }
    }

    // MARK: - Text

    private static func buildText(_ file: URL, _ directory: URL, _ title: String) throws -> EPDraft {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxTextFileSize else { throw EPImportError.tooLarge }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw EPImportError.unreadable }
        // Binary files renamed to .txt.
        let head = [UInt8](data.prefix(2_000))
        let isUTF16 = head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF])
        if !isUTF16, head.contains(0) { throw EPImportError.unsupported }
        guard let text = TextDecoding.string(data) else { throw EPImportError.damaged }
        return try build(text: text, title: title, kind: .text, into: directory)
    }

    private static func buildRTF(_ file: URL, _ directory: URL, _ title: String) throws -> EPDraft {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxTextFileSize else { throw EPImportError.tooLarge }
        guard let data = try? Data(contentsOf: file) else { throw EPImportError.unreadable }
        guard let rich = try? NSAttributedString(data: data,
                                                 options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                 documentAttributes: nil) else { throw EPImportError.damaged }
        let plain = rich.string.replacingOccurrences(of: "\u{FFFC}", with: "")
        return try build(text: plain, title: title, kind: .rtf, into: directory)
    }

    static func cleanTitle(_ raw: String) -> String {
        let words = raw.replacingOccurrences(of: "_", with: " ").split(whereSeparator: { $0.isWhitespace })
        return String(words.joined(separator: " ").prefix(150))
    }
}

/// Plain text to chapters. Pure apart from the writer; unit-tested.
enum TextBook {
    static func write(_ text: String, to writer: ChapterWriter, fallbackTitle: String) throws {
        let wrapped = isHardWrapped(text)
        var paragraph = ""
        var pendingHeading: String?
        var failure: Error?

        func emit() throws {
            guard !paragraph.isEmpty else { return }
            let line = paragraph
            paragraph = ""
            if isChapterHeading(line) {
                // Two headings in a row (a printed list of contents): keep the first as normal text.
                if let earlier = pendingHeading { try body(earlier) }
                pendingHeading = line
                return
            }
            if let heading = pendingHeading {
                try writer.begin(heading)
                try writer.append(heading)
                pendingHeading = nil
            }
            try body(line)
        }
        func body(_ line: String) throws {
            if !writer.hasOpenChapter { try writer.begin(fallbackTitle.isEmpty ? "Start" : fallbackTitle) }
            try writer.append(line)
        }

        text.enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            do {
                if trimmed.isEmpty {
                    try emit()
                } else if wrapped {
                    paragraph += paragraph.isEmpty ? trimmed : " " + trimmed
                } else {
                    try emit()
                    paragraph = trimmed
                    try emit()
                }
            } catch {
                failure = error
                stop = true
            }
        }
        if let failure { throw failure }
        try emit()
        if let heading = pendingHeading { try body(heading) }
    }

    /// Old e-texts break every line at about 70 characters and separate paragraphs with an empty line.
    static func isHardWrapped(_ text: String) -> Bool {
        var lines = 0
        var blanks = 0
        var longest = 0
        var characters = 0
        text.enumerateLines { line, stop in
            let count = line.count
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                blanks += 1
            } else {
                lines += 1
                characters += count
                longest = max(longest, count)
            }
            if lines + blanks >= 1_500 { stop = true }
        }
        guard lines >= 4, blanks > 0 else { return false }
        return longest <= 100 && characters / lines >= 35
    }

    private static let numberWords: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen",
        "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty",
        "first", "second", "third", "fourth", "fifth", "last"
    ]
    private static let soloHeadings: Set<String> = [
        "prologue", "epilogue", "introduction", "preface", "foreword", "afterword", "conclusion", "acknowledgements",
        "acknowledgments"
    ]

    /// "Chapter 4", "CHAPTER IV. The Storm", "Part Two: Home", "Prologue".
    static func isChapterHeading(_ line: String) -> Bool {
        guard line.count <= 80 else { return false }
        let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".:,-–—"))
        let words = line.lowercased().components(separatedBy: separators).filter { !$0.isEmpty }
        guard let first = words.first else { return false }
        if words.count == 1 { return soloHeadings.contains(first) }
        guard first == "chapter" || first == "part" || first == "book" else { return false }
        let second = words[1]
        let isNumber = second.allSatisfy { $0.isNumber }
        let isRoman = second.allSatisfy { "ivxlc".contains($0) }
        guard isNumber || isRoman || numberWords.contains(second) else { return false }
        // "Part one of the plan was simple." is a sentence, not a heading.
        return words.count == 2 || !(line.hasSuffix(".") || line.hasSuffix(","))
    }
}

/// PDF pages to chapters, from the document's outline or in groups of pages.
enum PDFBook {
    static let pagesPerSection = 10

    /// `scanned` supplies recognized text for a page without a text layer. Returns how many pages had no text at all.
    static func write(_ document: PDFDocument, to writer: ChapterWriter, scanned: (Int) -> String?,
                      progress: (Double) -> Void) throws -> Int {
        let count = document.pageCount
        let outline = outlineTitles(document)
        var blank = 0
        for index in 0..<count {
            try Task.checkCancellation()
            try autoreleasepool { () throws -> Void in
                if let title = heading(for: index, count: count, outline: outline) { try writer.begin(title) }
                var text = PDFPageText.clean(document.page(at: index)?.string ?? "")
                if !PDFPageText.hasWords(text) { text = scanned(index) ?? "" }
                if PDFPageText.hasWords(text) {
                    try writer.append(text)
                } else {
                    blank += 1
                }
            }
            progress(Double(index + 1) / Double(count))
        }
        return blank
    }

    static func heading(for index: Int, count: Int, outline: [Int: String]) -> String? {
        if outline.count >= 2 {
            if let title = outline[index] { return title }
            return index == 0 ? "Opening pages" : nil
        }
        guard index % pagesPerSection == 0 else { return nil }
        let last = min(index + pagesPerSection, count)
        return last == index + 1 ? "Page \(last)" : "Pages \(index + 1)–\(last)"
    }

    private static func outlineTitles(_ document: PDFDocument) -> [Int: String] {
        guard let root = document.outlineRoot else { return [:] }
        var titles: [Int: String] = [:]
        for i in 0..<root.numberOfChildren {
            guard let item = root.child(at: i), let label = item.label, !label.isEmpty,
                  let page = item.destination?.page else { continue }
            let index = document.index(for: page)
            guard index != NSNotFound, index >= 0 else { continue }
            if let earlier = titles[index] {
                titles[index] = earlier + " · " + label
            } else {
                titles[index] = label
            }
        }
        return titles
    }
}
