import PDFKit
import UIKit

/// A blank of a form that has no fillable fields: a label such as "Name:" with room for an answer.
struct FormBlank: Identifiable, Equatable {
    let id: Int
    let pageIndex: Int
    /// What the form calls it, as "Full name".
    let label: String
    let kind: AutoFill.Kind
    /// Where the answer starts, as the top left corner in page coordinates.
    let point: CGPoint
    let fontSize: CGFloat
}

/// Fills forms that are only print or a scan: finds the labels, and writes the saved details next to them.
/// Everything is read on this iPhone; nothing is sent anywhere.
enum SmartFill {

    struct Line: Equatable {
        let text: String
        /// In page coordinates.
        let box: CGRect
    }

    struct Label: Equatable {
        let text: String
        /// How many characters of the line come before the answer.
        let answerOffset: Int
    }

    /// The labels of one line that still wait for an answer: "Name: ____   Date: ____" has two.
    /// A label whose answer is already there, as in "Date: 4 May", is left out. Pure, tested.
    static func labels(in line: String) -> [Label] {
        guard let pattern = try? NSRegularExpression(pattern: "([A-Za-z][A-Za-z0-9 .,'/()&-]*?)\\s*(:|_{3,}|\\.{5,})") else { return [] }
        let whole = line as NSString
        let matches = pattern.matches(in: line, range: NSRange(location: 0, length: whole.length))
        var found: [Label] = []
        for (index, match) in matches.enumerated() {
            let name = whole.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let mark = whole.substring(with: match.range(at: 2))
            guard !name.isEmpty, name.split(separator: " ").count <= 5, AutoFill.kind(ofField: name) != nil else { continue }
            // After a colon the answer starts behind it; a row of lines or dots is itself the room for the answer.
            let offset = mark == ":" ? match.range(at: 2).location + 1 : match.range(at: 2).location
            let next = index + 1 < matches.count ? matches[index + 1].range.location : whole.length
            let after = whole.substring(with: NSRange(location: match.range.location + match.range.length, length: max(0, next - match.range.location - match.range.length)))
            let written = after.filter { !"_. \t".contains($0) }
            guard written.isEmpty else { continue }
            found.append(Label(text: name, answerOffset: offset))
        }
        return found
    }

    /// How far into the line its first `count` characters reach, in the line's own width. Pure, tested.
    static func reach(of count: Int, in line: Line) -> CGFloat {
        let text = line.text as NSString
        guard text.length > 0, line.box.width > 0 else { return 0 }
        let font = UIFont.systemFont(ofSize: 12)
        let full: CGFloat = text.size(withAttributes: [.font: font]).width
        let part: CGFloat = text.substring(to: min(max(count, 0), text.length)).size(withAttributes: [.font: font]).width
        return full > 0 ? line.box.width * part / full : 0
    }

    /// The blanks in the lines of one page. Pure, tested.
    static func blanks(in lines: [Line], pageIndex: Int, firstID: Int = 0) -> [FormBlank] {
        var out: [FormBlank] = []
        for line in lines where line.box.height > 1 {
            for label in labels(in: line.text) {
                guard let kind = AutoFill.kind(ofField: label.text) else { continue }
                let size: CGFloat = min(14, max(8, Annotations.fontSize(forLineHeight: line.box.height)))
                let x: CGFloat = line.box.minX + reach(of: label.answerOffset, in: line) + 5
                out.append(FormBlank(id: firstID + out.count, pageIndex: pageIndex, label: label.text, kind: kind,
                                     point: CGPoint(x: x, y: line.box.maxY + 3), fontSize: size))
            }
        }
        return out
    }

    /// The lines of a page: its own text, or for a scan the text read from its picture.
    static func lines(of page: PDFPage) async -> [Line] {
        let box = page.bounds(for: .mediaBox)
        var out: [Line] = []
        for selection in page.selection(for: box)?.selectionsByLine() ?? [] {
            let text = (selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let bounds = selection.bounds(for: page)
            if !text.isEmpty, bounds.width > 1, bounds.height > 1 { out.append(Line(text: text, box: bounds)) }
        }
        guard out.isEmpty, box.width > 1, box.height > 1 else { return out }
        let factor: CGFloat = min(3, max(1, 2000 / max(box.width, box.height)))
        guard let image = page.thumbnail(of: CGSize(width: box.width * factor, height: box.height * factor), for: .mediaBox).cgImage else { return [] }
        for read in await TextEditing.readLines(in: image) {
            out.append(Line(text: read.text, box: CGRect(x: box.minX + read.box.minX * box.width, y: box.minY + read.box.minY * box.height,
                                                         width: read.box.width * box.width, height: read.box.height * box.height)))
        }
        return out
    }

    /// Every blank of the document. Turned pages are left out.
    static func blanks(in doc: PDFDocument) async -> [FormBlank] {
        var out: [FormBlank] = []
        for index in 0..<doc.pageCount {
            guard let page = doc.page(at: index), Annotations.turn(of: page) == 0 else { continue }
            out += blanks(in: await lines(of: page), pageIndex: index, firstID: out.count)
        }
        return out
    }

    /// Writes the answers onto the pages. Returns how many were written.
    @discardableResult
    static func write(_ answers: [(blank: FormBlank, text: String)], into doc: PDFDocument) -> Int {
        var count = 0
        for answer in answers {
            guard let page = doc.page(at: answer.blank.pageIndex) else { continue }
            if Annotations.addTextBox(answer.text, at: answer.blank.point, on: page, color: UIColor(white: 0.05, alpha: 1),
                                      fontSize: answer.blank.fontSize) != nil { count += 1 }
        }
        return count
    }

    /// Keeps an answer the user typed for a detail that was not saved yet, so the next form has it.
    static func remember(_ text: String, as kind: AutoFill.Kind, in details: inout MyDetails) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        switch kind {
        case .firstName: if details.firstName.isEmpty { details.firstName = value }
        case .lastName: if details.lastName.isEmpty { details.lastName = value }
        case .fullName:
            if details.firstName.isEmpty && details.lastName.isEmpty {
                let parts = value.split(separator: " ").map(String.init)
                details.firstName = parts.first ?? ""
                details.lastName = parts.dropFirst().joined(separator: " ")
            }
        case .email: if details.email.isEmpty { details.email = value }
        case .phone: if details.phone.isEmpty { details.phone = value }
        case .street: if details.street.isEmpty { details.street = value }
        case .city: if details.city.isEmpty { details.city = value }
        case .state: if details.state.isEmpty { details.state = value }
        case .zip: if details.zip.isEmpty { details.zip = value }
        case .country: if details.country.isEmpty { details.country = value }
        case .birthDate: if details.birthDate.isEmpty { details.birthDate = value }
        case .company: if details.company.isEmpty { details.company = value }
        case .today: break
        }
    }
}
