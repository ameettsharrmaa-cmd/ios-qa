import SwiftUI

/// A file type as shown on badges and in the from → to panel. Colours identify the type.
enum FileFormat: String, CaseIterable, Identifiable, Hashable {
    case pdf, image, scan, word, excel, slides, web, text, longImage

    var id: String { rawValue }

    /// Short text on the badge.
    var badge: String {
        switch self {
        case .pdf: return "PDF"
        case .image: return "JPG"
        case .scan: return "SCAN"
        case .word: return "DOCX"
        case .excel: return "XLSX"
        case .slides: return "PPTX"
        case .web: return "WEB"
        case .text: return "TXT"
        case .longImage: return "LONG"
        }
    }

    var name: String {
        switch self {
        case .pdf: return "PDF"
        case .image: return "Photos"
        case .scan: return "Paper"
        case .word: return "Word"
        case .excel: return "Excel"
        case .slides: return "PowerPoint"
        case .web: return "Web page"
        case .text: return "Text"
        case .longImage: return "Long image"
        }
    }

    var icon: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .scan: return "doc.viewfinder"
        case .word: return "doc.text"
        case .excel: return "tablecells"
        case .slides: return "rectangle.on.rectangle"
        case .web: return "globe"
        case .text: return "text.alignleft"
        case .longImage: return "rectangle.split.1x2"
        }
    }

    var tint: Color {
        switch self {
        case .pdf: return Color(red: 0.86, green: 0.22, blue: 0.22)
        case .image, .longImage: return Color(red: 0.51, green: 0.33, blue: 0.85)
        case .scan: return Color(red: 0.30, green: 0.36, blue: 0.75)
        case .word: return Color(red: 0.12, green: 0.36, blue: 0.80)
        case .excel: return Color(red: 0.07, green: 0.52, blue: 0.28)
        case .slides: return Color(red: 0.83, green: 0.36, blue: 0.08)
        case .web: return Color(red: 0.03, green: 0.50, blue: 0.60)
        case .text: return Color(red: 0.36, green: 0.43, blue: 0.53)
        }
    }

    /// The type of a real file, or nil when the extension is not one the app knows.
    static func forExtension(_ ext: String) -> FileFormat? {
        switch ext.lowercased() {
        case "pdf": return .pdf
        case "jpg", "jpeg", "png", "heic": return .image
        case "doc", "docx", "pages", "rtf": return .word
        case "xls", "xlsx", "numbers", "csv": return .excel
        case "ppt", "pptx", "key": return .slides
        case "html", "htm", "xhtml": return .web
        case "txt", "text", "md", "log", "json", "xml": return .text
        default: return nil
        }
    }
}

/// The choice in the home panel. Always a conversion the app can really do.
struct FormatPair: Equatable {
    private(set) var from: FileFormat
    private(set) var to: FileFormat

    static let sources: [FileFormat] = [.image, .scan, .word, .excel, .slides, .web, .text, .pdf]

    static func targets(for source: FileFormat) -> [FileFormat] {
        source == .pdf ? [.word, .text, .image, .longImage] : [.pdf]
    }

    init(from: FileFormat = .image) {
        self.from = from
        self.to = Self.targets(for: from)[0]
    }

    mutating func setFrom(_ source: FileFormat) {
        guard Self.sources.contains(source) else { return }
        from = source
        let targets = Self.targets(for: source)
        if !targets.contains(to) { to = targets[0] }
    }

    mutating func setTo(_ target: FileFormat) {
        if Self.targets(for: from).contains(target) { to = target }
    }

    /// Turns the direction around. When the exact reverse isn't supported (PDF to Excel, for example)
    /// it lands on the closest conversion that is.
    mutating func reverse() {
        if from == .pdf {
            let source: FileFormat = Self.sources.contains(to) ? to : .image
            from = source
            to = .pdf
        } else {
            let old = from
            from = .pdf
            if Self.targets(for: .pdf).contains(old) {
                to = old
            } else {
                to = old == .scan ? .image : .word
            }
        }
    }

    var kind: ConverterKind {
        switch from {
        case .image, .longImage: return .photosToPDF
        case .scan: return .scanToPDF
        case .word, .excel, .slides: return .fileToPDF
        case .web: return .webToPDF
        case .text: return .textToPDF
        case .pdf:
            switch to {
            case .image: return .pdfToImages
            case .longImage: return .pdfToLongImage
            case .text: return .pdfToText
            default: return .pdfToWord
            }
        }
    }
}

extension ConverterKind {
    /// File types drawn on the left of the arrow (the last one is on top).
    var inputs: [FileFormat] {
        switch self {
        case .photosToPDF: return [.image]
        case .scanToPDF: return [.scan]
        case .fileToPDF: return [.slides, .excel, .word]
        case .webToPDF: return [.web]
        case .textToPDF: return [.text]
        case .mergePDF: return [.pdf, .pdf]
        case .pdfToImages, .pdfToText, .pdfToWord, .pdfToLongImage, .compressPDF: return [.pdf]
        }
    }

    /// File type the conversion produces.
    var output: FileFormat {
        switch self {
        case .pdfToImages: return .image
        case .pdfToText: return .text
        case .pdfToWord: return .word
        case .pdfToLongImage: return .longImage
        case .photosToPDF, .scanToPDF, .fileToPDF, .webToPDF, .textToPDF, .mergePDF, .compressPDF: return .pdf
        }
    }
}
