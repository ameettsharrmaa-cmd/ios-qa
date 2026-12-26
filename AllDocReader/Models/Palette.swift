import SwiftUI
import UIKit

/// The colours of the Android theme (ui/theme/Color.kt).
enum Pal {
    static let docxBlue = Color(hex: 0x1A56DB)
    static let docxBlueDark = Color(hex: 0x12409E)
    static let pdfRed = Color(hex: 0xD83933)
    static let xlsxGreen = Color(hex: 0x1D9E75)
    static let pptxOrange = Color(hex: 0xD85A30)

    static let surfaceWhite = Color(hex: 0xFFFFFF)
    static let surfaceGray = Color(hex: 0xF5F5F4)
    static let borderGray = Color(hex: 0xE5E5E5)
    static let textPrimary = Color(hex: 0x1C1C1A)
    static let textSecondary = Color(hex: 0x6B6B66)
    static let textHint = Color(hex: 0x9A9A94)

    static let fillBlue = Color(hex: 0xE6F1FB)
    static let fillAmber = Color(hex: 0xFAEEDA)
    static let fillPink = Color(hex: 0xFBEAF0)
    static let fillPurple = Color(hex: 0xEEEDFE)
    static let fillTeal = Color(hex: 0xE1F5EE)
    static let fillCoral = Color(hex: 0xFAECE7)

    static let highlight = Color(hex: 0xFFF3B0)
    static let selectionBlue = Color(hex: 0xDBEAFE)

    static func color(for format: DocFormat) -> Color {
        switch format {
        case .pdf: return pdfRed
        case .docx: return docxBlue
        case .xlsx: return xlsxGreen
        case .pptx: return pptxOrange
        case .txt, .unknown: return textSecondary
        }
    }

    /// SF Symbol closest to the Material icon of each format.
    static func icon(for format: DocFormat) -> String {
        switch format {
        case .pdf: return "doc.richtext.fill"
        case .docx: return "doc.text.fill"
        case .xlsx: return "tablecells"
        case .pptx: return "play.rectangle.fill"
        case .txt: return "doc.plaintext.fill"
        case .unknown: return "doc.fill"
        }
    }

    /// "#RRGGBB" without the hash, or nil when the text is not a colour.
    static func color(hexString: String) -> Color? {
        let text = hexString.trimmingCharacters(in: .whitespaces)
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return Color(hex: value)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
