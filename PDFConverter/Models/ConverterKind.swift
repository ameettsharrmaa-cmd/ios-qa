import Foundation

enum ConverterGroup: String, CaseIterable, Identifiable {
    case toPDF = "Convert to PDF"
    case fromPDF = "Convert from PDF"
    case tools = "PDF Tools"

    var id: String { rawValue }
    var kinds: [ConverterKind] { ConverterKind.allCases.filter { $0.group == self } }
}

enum ConverterKind: String, CaseIterable, Identifiable, Codable {
    case photosToPDF, scanToPDF, fileToPDF, webToPDF, textToPDF
    case pdfToImages, pdfToText, pdfToWord, pdfToLongImage
    case mergePDF, compressPDF

    var id: String { rawValue }

    var group: ConverterGroup {
        switch self {
        case .photosToPDF, .scanToPDF, .fileToPDF, .webToPDF, .textToPDF: return .toPDF
        case .pdfToImages, .pdfToText, .pdfToWord, .pdfToLongImage: return .fromPDF
        case .mergePDF, .compressPDF: return .tools
        }
    }

    var title: String {
        switch self {
        case .photosToPDF: return "Photos to PDF"
        case .scanToPDF: return "Scan to PDF"
        case .fileToPDF: return "Documents to PDF"
        case .webToPDF: return "Web Page to PDF"
        case .textToPDF: return "Text to PDF"
        case .pdfToImages: return "PDF to Images"
        case .pdfToText: return "PDF to Text"
        case .pdfToWord: return "PDF to Word"
        case .pdfToLongImage: return "PDF to Long Image"
        case .mergePDF: return "Merge PDFs"
        case .compressPDF: return "Compress PDF"
        }
    }

    var subtitle: String {
        switch self {
        case .photosToPDF: return "JPG, PNG, HEIC from your library"
        case .scanToPDF: return "Camera with edge detection"
        case .fileToPDF: return "Word, Excel, PowerPoint, Pages, RTF, TXT, HTML"
        case .webToPDF: return "Save any web page as a PDF"
        case .textToPDF: return "Type or paste notes"
        case .pdfToImages: return "JPG or PNG at the DPI you choose"
        case .pdfToText: return "Plain text, OCR for scans"
        case .pdfToWord: return "Editable .docx document"
        case .pdfToLongImage: return "All pages in one tall image"
        case .mergePDF: return "Combine files in any order"
        case .compressPDF: return "Shrink files for email"
        }
    }

    /// Images-to-PDF is unlimited on the free plan (with a watermark); everything else uses the daily allowance.
    var countsTowardLimit: Bool {
        switch self {
        case .photosToPDF, .scanToPDF: return false
        default: return true
        }
    }

    /// Converters that can process many input files in one go (Pro).
    var supportsBatch: Bool {
        switch self {
        case .fileToPDF, .pdfToImages, .pdfToText, .pdfToWord, .pdfToLongImage, .compressPDF: return true
        default: return false
        }
    }

    /// Converters whose input is a PDF (used for "Open in" PDF routing).
    static let pdfInputKinds: [ConverterKind] = [.pdfToWord, .pdfToText, .pdfToImages, .pdfToLongImage, .compressPDF, .mergePDF]
}
