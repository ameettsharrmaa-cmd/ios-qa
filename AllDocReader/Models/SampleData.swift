import SwiftUI

/// The sample content of the Android `SampleData.kt`.
enum DocType {
    case docx, pdf, xlsx, pptx, txt

    var label: String {
        switch self {
        case .docx: return "Word"
        case .pdf: return "PDF"
        case .xlsx: return "Excel"
        case .pptx: return "Slides"
        case .txt: return "Text"
        }
    }

    var ext: String {
        switch self {
        case .docx: return "docx"
        case .pdf: return "pdf"
        case .xlsx: return "xlsx"
        case .pptx: return "pptx"
        case .txt: return "txt"
        }
    }
}

struct SampleDoc: Equatable {
    let name: String
    let type: DocType
    let size: String
    let modified: String
    var starred: Bool = false
}

struct ToolItem: Identifiable, Equatable {
    let label: String
    let icon: String
    let fill: Color
    let tint: Color
    var isNew: Bool = false

    var id: String { label }
}

enum SampleData {
    /// Realistic sample files of the first draft's Home screen.
    static let sampleFiles: [SampleDoc] = [
        SampleDoc(name: "Welcome — Read me first.docx", type: .docx, size: "18 KB", modified: "Just now", starred: true),
        SampleDoc(name: "Marketing Plan 2026.docx", type: .docx, size: "42 KB", modified: "Today, 10:24"),
        SampleDoc(name: "B2B Project Proposal.pdf", type: .pdf, size: "1.2 MB", modified: "Yesterday"),
        SampleDoc(name: "Tenancy Contract.pdf", type: .pdf, size: "640 KB", modified: "2 days ago"),
        SampleDoc(name: "Monthly Budget.xlsx", type: .xlsx, size: "24 KB", modified: "3 days ago", starred: true),
        SampleDoc(name: "Sales Report Q1.xlsx", type: .xlsx, size: "31 KB", modified: "Last week"),
        SampleDoc(name: "Pitch Deck.pptx", type: .pptx, size: "3.4 MB", modified: "Last week"),
        SampleDoc(name: "Meeting Notes.txt", type: .txt, size: "2 KB", modified: "12 May"),
    ]

    /// The body shown in the sample Word editor, written so a new user understands the app itself.
    static let welcomeDocTitle = "Welcome to All Doc Reader 👋"
    static let welcomeDocParagraphs: [String] = [
        "This is a Word document. Tap any text to start editing — your cursor appears and the keyboard slides up.",
        "Use the toolbar at the bottom to make text Bold, Italic, or Underlined, change the heading level, or pick a color.",
        "Tap the search icon at the top to Find any word inside this document. Tap the three dots to Save, Share, or Convert to PDF.",
        "Everything here is sample content. Open your own files from the Home screen, or create a new one with the + button.",
    ]

    /// Sample spreadsheet content.
    static let sampleSheetHeader: [String] = ["Item", "Qty", "Price", "Total"]
    static let sampleSheetRows: [[String]] = [
        ["Rent", "1", "1200", "1200"],
        ["Groceries", "4", "75", "300"],
        ["Internet", "1", "40", "40"],
        ["Transport", "20", "3", "60"],
        ["Total", "", "", "1600"],
    ]

    /// The tools of the Tools grid. `label` is the stable English key.
    static let sampleTools: [ToolItem] = [
        ToolItem(label: "Scan", icon: "scan", fill: Pal.fillBlue, tint: Pal.docxBlue, isNew: true),
        ToolItem(label: "Word → PDF", icon: "pdf", fill: Pal.fillBlue, tint: Pal.docxBlue, isNew: true),
        ToolItem(label: "Image → PDF", icon: "image", fill: Pal.fillTeal, tint: Pal.xlsxGreen, isNew: true),
        ToolItem(label: "PDF → Word", icon: "word", fill: Pal.fillCoral, tint: Pal.pdfRed),
        ToolItem(label: "Excel → PDF", icon: "excel", fill: Pal.fillTeal, tint: Pal.xlsxGreen),
        ToolItem(label: "PPT → PDF", icon: "ppt", fill: Pal.fillCoral, tint: Pal.pptxOrange),
        ToolItem(label: "Sign", icon: "sign", fill: Pal.fillTeal, tint: Pal.xlsxGreen),
        ToolItem(label: "Merge files", icon: "merge", fill: Pal.fillPurple, tint: Color(hex: 0x534AB7)),
        ToolItem(label: "Compress PDF", icon: "compress", fill: Pal.fillAmber, tint: Color(hex: 0xBA7517)),
        ToolItem(label: "Split PDF", icon: "split", fill: Pal.fillPink, tint: Color(hex: 0xD4537E)),
    ]

    /// Android string name of a tool title.
    static func toolTitleKey(_ label: String) -> String {
        switch label {
        case "Scan": return "tool_scan"
        case "Word → PDF": return "tool_word_pdf"
        case "Image → PDF": return "tool_image_pdf"
        case "PDF → Word": return "tool_pdf_word"
        case "Excel → PDF": return "tool_excel_pdf"
        case "PPT → PDF": return "tool_ppt_pdf"
        case "Sign": return "tool_sign"
        case "Merge files": return "tool_merge"
        case "Compress PDF": return "tool_compress"
        case "Split PDF": return "tool_split"
        default: return "tools_title"
        }
    }

    /// SF Symbol closest to the Material icon of a tool.
    static func toolSymbol(_ name: String) -> String {
        switch name {
        case "pdf": return "doc.richtext.fill"
        case "image": return "photo.fill"
        case "excel": return "tablecells"
        case "ppt": return "play.rectangle.fill"
        case "word": return "doc.text.fill"
        case "merge": return "arrow.triangle.merge"
        case "compress": return "arrow.down.right.and.arrow.up.left"
        case "sign": return "signature"
        case "stamp": return "checkmark.seal.fill"
        case "scan": return "doc.viewfinder"
        case "split": return "arrow.triangle.branch"
        default: return "wrench.and.screwdriver.fill"
        }
    }
}
