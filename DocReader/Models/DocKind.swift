import Foundation
import UniformTypeIdentifiers

/// Which viewer opens a document.
enum ViewerKind: String {
    /// PDFKit, with search, bookmarks and read aloud.
    case pdf
    /// The custom reader mode (TXT, RTF, Markdown) with themes, search and read aloud.
    case reader
    /// QuickLook first, with WKWebView as an alternative display mode.
    case quickLook
    /// WKWebView first, with QuickLook as an alternative display mode.
    case web
}

enum DocKind: String, Codable, CaseIterable, Identifiable {
    case pdf, word, spreadsheet, presentation, pages, numbers, keynote, rtf, text, markdown, csv, html, image, unknown

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pdf: return "PDF"
        case .word: return "Word"
        case .spreadsheet: return "Excel"
        case .presentation: return "PowerPoint"
        case .pages: return "Pages"
        case .numbers: return "Numbers"
        case .keynote: return "Keynote"
        case .rtf: return "Rich Text"
        case .text: return "Text"
        case .markdown: return "Markdown"
        case .csv: return "CSV"
        case .html: return "Web Page"
        case .image: return "Image"
        case .unknown: return "Other"
        }
    }

    var viewer: ViewerKind {
        switch self {
        case .pdf: return .pdf
        case .text, .rtf, .markdown: return .reader
        case .html: return .web
        case .word, .spreadsheet, .presentation, .pages, .numbers, .keynote, .csv, .image, .unknown: return .quickLook
        }
    }

    /// PDF and reader-mode documents have text the app can search, speak and bookmark.
    var supportsReadAloud: Bool { viewer == .pdf || viewer == .reader }
    var supportsPosition: Bool { viewer == .pdf || viewer == .reader }

    // MARK: - Detection

    static let extensionMap: [String: DocKind] = {
        var map: [String: DocKind] = [:]
        let groups: [(DocKind, [String])] = [
            (.pdf, ["pdf"]),
            (.word, ["doc", "docx", "docm", "dot", "dotx"]),
            (.spreadsheet, ["xls", "xlsx", "xlsm", "xlt", "xltx"]),
            (.presentation, ["ppt", "pptx", "pptm", "pps", "ppsx"]),
            (.pages, ["pages"]),
            (.numbers, ["numbers"]),
            (.keynote, ["key", "keynote"]),
            (.rtf, ["rtf"]),
            (.text, ["txt", "text", "log"]),
            (.markdown, ["md", "markdown", "mdown"]),
            (.csv, ["csv", "tsv"]),
            (.html, ["html", "htm", "xhtml"]),
            (.image, ["png", "jpg", "jpeg", "heic", "heif", "gif", "tif", "tiff", "bmp", "webp"]),
        ]
        for (kind, exts) in groups { for ext in exts { map[ext] = kind } }
        return map
    }()

    static let identifierMap: [String: DocKind] = [
        "com.adobe.pdf": .pdf,
        "com.microsoft.word.doc": .word,
        "org.openxmlformats.wordprocessingml.document": .word,
        "com.microsoft.excel.xls": .spreadsheet,
        "org.openxmlformats.spreadsheetml.sheet": .spreadsheet,
        "com.microsoft.powerpoint.ppt": .presentation,
        "org.openxmlformats.presentationml.presentation": .presentation,
        "com.apple.iwork.pages.pages": .pages,
        "com.apple.iwork.pages.sffpages": .pages,
        "com.apple.iwork.numbers.numbers": .numbers,
        "com.apple.iwork.numbers.sffnumbers": .numbers,
        "com.apple.iwork.keynote.key": .keynote,
        "com.apple.iwork.keynote.sffkey": .keynote,
        "net.daringfireball.markdown": .markdown,
    ]

    static func detect(fileExtension ext: String) -> DocKind {
        extensionMap[ext.lowercased()] ?? .unknown
    }

    static func detect(type: UTType) -> DocKind {
        if let kind = identifierMap[type.identifier] { return kind }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .rtf) { return .rtf }
        if type.conforms(to: .commaSeparatedText) || type.conforms(to: .tabSeparatedText) { return .csv }
        if type.conforms(to: .html) { return .html }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .spreadsheet) { return .spreadsheet }
        if type.conforms(to: .presentation) { return .presentation }
        if type.conforms(to: .plainText) { return .text }
        if let ext = type.preferredFilenameExtension { return detect(fileExtension: ext) }
        return .unknown
    }

    /// The extension decides first (it is what the user sees); the system type is the fallback.
    static func detect(url: URL) -> DocKind {
        let byExtension = detect(fileExtension: url.pathExtension)
        if byExtension != .unknown { return byExtension }
        if let type = UTType(filenameExtension: url.pathExtension) { return detect(type: type) }
        return .unknown
    }

    /// Content types offered in the Files importer.
    static var importTypes: [UTType] {
        var types: [UTType] = [.pdf, .rtf, .plainText, .commaSeparatedText, .tabSeparatedText, .html,
                               .image, .spreadsheet, .presentation]
        types += identifierMap.keys.sorted().compactMap { UTType($0) }
        return types
    }
}
