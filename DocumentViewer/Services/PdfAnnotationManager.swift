import Foundation
import PDFKit
import UIKit

/// Port of `core/util/PdfAnnotationManager.kt` (pdfbox on Android, PDFKit here).
/// Both functions read a PDF, add one thing to a page and write the result to another file.
/// `false` when the file cannot be read, is locked, has no such page or cannot be written.
enum PdfAnnotationManager {
    /// Red 12 pt Helvetica text with its baseline start at (x, y), in page points from the bottom left.
    static func addTextAnnotation(inputURL: URL, outputURL: URL, pageNumber: Int, text: String, x: CGFloat, y: CGFloat) -> Bool {
        guard let document = PDFDocument(url: inputURL), !document.isLocked,
              pageNumber >= 0, pageNumber < document.pageCount,
              let page = document.page(at: pageNumber) else { return false }
        let font = UIFont(name: "Helvetica", size: 12) ?? UIFont.systemFont(ofSize: 12)
        let width: CGFloat = max((text as NSString).size(withAttributes: [.font: font]).width + 8, 20)
        let bounds = CGRect(x: x, y: y - 4, width: width, height: 18)
        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = text
        annotation.font = font
        annotation.fontColor = UIColor.red
        annotation.color = UIColor.clear
        page.addAnnotation(annotation)
        return document.write(to: outputURL)
    }

    /// A yellow highlight over the rectangle (x, y, width, height), in page points from the bottom left.
    static func addHighlight(inputURL: URL, outputURL: URL, pageNumber: Int, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> Bool {
        guard let document = PDFDocument(url: inputURL), !document.isLocked,
              pageNumber >= 0, pageNumber < document.pageCount,
              let page = document.page(at: pageNumber) else { return false }
        let bounds = CGRect(x: x, y: y, width: width, height: height)
        let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
        annotation.color = UIColor(red: 1, green: 1, blue: 0, alpha: 1)
        page.addAnnotation(annotation)
        return document.write(to: outputURL)
    }
}
