import Foundation
import UIKit
import ImageIO

/// Exports a chat (or a date range of it) to plain text or a paginated PDF of bubbles.
enum ChatExporter {

    /// Messages whose day falls within from…to (inclusive). nil bounds are open.
    static func filter(_ messages: [CVMessage], from: Date?, to: Date?, calendar: Calendar = .current) -> [CVMessage] {
        let start = from.map { calendar.startOfDay(for: $0) }
        let end: Date? = to.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) }
        return messages.filter { m in
            if let start, m.date < start { return false }
            if let end, m.date >= end { return false }
            return true
        }
    }

    static func lineFormatter(timeZone: TimeZone = .current) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd, HH:mm:ss"
        return f
    }

    /// One line per message, `[2024-03-02, 19:01:42] Maya: text`. Chat Vault can import this format again.
    static func text(_ messages: [CVMessage], timeZone: TimeZone = .current) -> String {
        let f = lineFormatter(timeZone: timeZone)
        var out: [String] = []
        out.reserveCapacity(messages.count)
        for m in messages {
            var body = m.text
            if let a = m.attachment {
                let marker = a.fileName.map { "<attached: \($0)>" } ?? omittedMarker(a.kind)
                body = body.isEmpty ? marker : marker + "\n" + body
            }
            let stamp = "[\(f.string(from: m.date))]"
            if let sender = m.sender {
                out.append("\(stamp) \(sender): \(body)")
            } else {
                out.append("\(stamp) \(body)")
            }
        }
        return out.joined(separator: "\n") + (out.isEmpty ? "" : "\n")
    }

    static func omittedMarker(_ kind: CVMediaKind) -> String {
        switch kind {
        case .photo: return "image omitted"
        case .video: return "video omitted"
        case .audio: return "audio omitted"
        case .sticker: return "sticker omitted"
        case .contact: return "Contact card omitted"
        case .document: return "document omitted"
        case .other: return "<Media omitted>"
        }
    }

    /// Splits very long text so every bubble fits on one page: by length, then by number of lines.
    static func chunks(_ text: String, maxLength: Int = 1200, maxLines: Int = 45) -> [String] {
        split(text, maxLength: maxLength).flatMap { piece -> [String] in
            var out: [String] = []
            var current: [String] = []
            var height = 0
            for line in piece.components(separatedBy: "\n") {
                let rows = 1 + line.count / 31 // about 31 wide letters fit next to each other
                if height + rows > maxLines && !current.isEmpty {
                    out.append(current.joined(separator: "\n"))
                    current = []
                    height = 0
                }
                current.append(line)
                height += rows
            }
            out.append(current.joined(separator: "\n"))
            return out
        }
    }

    private static func split(_ text: String, maxLength: Int) -> [String] {
        guard text.count > maxLength else { return [text] }
        var out: [String] = []
        var current = ""
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            if current.count + word.count + 1 > maxLength && !current.isEmpty {
                out.append(current)
                current = ""
            }
            if word.count > maxLength {
                var rest = Substring(word)
                while rest.count > maxLength {
                    out.append(String(rest.prefix(maxLength)))
                    rest = rest.dropFirst(maxLength)
                }
                current = String(rest)
            } else {
                current = current.isEmpty ? String(word) : current + " " + word
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    // MARK: - PDF

    static let pageSize = CGSize(width: 612, height: 792)

    static func pdf(_ messages: [CVMessage], title: String, meName: String?,
                    mediaFolder: URL?, includePhotos: Bool) -> Data {
        var data = Data()
        renderPDF(messages, title: title, meName: meName, mediaFolder: mediaFolder, includePhotos: includePhotos) { renderer, draw in
            data = renderer.pdfData(actions: draw)
        }
        return data
    }

    /// Streams the PDF to `url` page by page. A long chat runs to thousands of pages, and `pdf` keeps the whole
    /// document in memory (then the export copies it again to disk), so the export screen uses this.
    static func writePDF(_ messages: [CVMessage], title: String, meName: String?,
                         mediaFolder: URL?, includePhotos: Bool, to url: URL) throws {
        try renderPDF(messages, title: title, meName: meName, mediaFolder: mediaFolder, includePhotos: includePhotos) { renderer, draw in
            try renderer.writePDF(to: url, withActions: draw)
        }
    }

    private static func renderPDF(_ messages: [CVMessage], title: String, meName: String?,
                                  mediaFolder: URL?, includePhotos: Bool,
                                  output: (UIGraphicsPDFRenderer, (UIGraphicsPDFRendererContext) -> Void) throws -> Void) rethrows {
        let pageRect = CGRect(origin: .zero, size: pageSize)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Chat Vault"]
        // One renderer, one page size (see the CI lessons about beginPage(withBounds:)).
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)

        let margin: CGFloat = 40
        let bottomLimit: CGFloat = pageSize.height - 48
        let maxBubble: CGFloat = 360
        let padding: CGFloat = 9
        let brand = UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1)
        let otherFill = UIColor(white: 0.93, alpha: 1)
        let textFont = UIFont.systemFont(ofSize: 11)
        let nameFont = UIFont.boldSystemFont(ofSize: 9)
        let timeFont = UIFont.systemFont(ofSize: 8)
        let dayFont = UIFont.systemFont(ofSize: 9, weight: .semibold)
        let dayFormatter = DateFormatter()
        dayFormatter.dateStyle = .full
        let timeFormatter = DateFormatter()
        timeFormatter.timeStyle = .short
        let calendar = Calendar.current

        try output(renderer, { ctx in
            var page = 0
            var y: CGFloat = 0

            func newPage() {
                ctx.beginPage()
                page += 1
                y = margin
                let footer = "Page \(page)" as NSString
                footer.draw(at: CGPoint(x: pageSize.width - margin - 40, y: pageSize.height - 30),
                            withAttributes: [.font: timeFont, .foregroundColor: UIColor.gray])
            }

            func ensure(_ height: CGFloat) {
                if y + height > bottomLimit { newPage() }
            }

            newPage()
            (title as NSString).draw(at: CGPoint(x: margin, y: y),
                                     withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20), .foregroundColor: UIColor.black])
            y += 28
            var subtitle = "\(messages.count) messages"
            if let first = messages.first?.date, let last = messages.last?.date {
                let f = DateFormatter()
                f.dateStyle = .medium
                subtitle += " · \(f.string(from: first)) – \(f.string(from: last))"
            }
            subtitle += " · Exported with Chat Vault"
            (subtitle as NSString).draw(at: CGPoint(x: margin, y: y),
                                        withAttributes: [.font: timeFont, .foregroundColor: UIColor.darkGray])
            y += 24

            var lastDay: Date?
            func drawMessage(_ m: CVMessage) {
                let day = calendar.startOfDay(for: m.date)
                if lastDay != day {
                    lastDay = day
                    ensure(26)
                    let label = dayFormatter.string(from: m.date) as NSString
                    let attrs: [NSAttributedString.Key: Any] = [.font: dayFont, .foregroundColor: UIColor.darkGray]
                    let size = label.size(withAttributes: attrs)
                    let pill = CGRect(x: (pageSize.width - size.width) / 2 - 8, y: y, width: size.width + 16, height: size.height + 6)
                    UIColor(white: 0.88, alpha: 1).setFill()
                    UIBezierPath(roundedRect: pill, cornerRadius: pill.height / 2).fill()
                    label.draw(at: CGPoint(x: pill.minX + 8, y: pill.minY + 3), withAttributes: attrs)
                    y += pill.height + 10
                }

                guard let sender = m.sender else {
                    let attrs: [NSAttributedString.Key: Any] = [.font: timeFont, .foregroundColor: UIColor.gray]
                    let text = m.text as NSString
                    let bounds = text.boundingRect(with: CGSize(width: 420, height: 400),
                                                   options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                   attributes: attrs, context: nil)
                    ensure(ceil(bounds.height) + 10)
                    let rect = CGRect(x: (pageSize.width - 420) / 2, y: y, width: 420, height: ceil(bounds.height))
                    let style = NSMutableParagraphStyle()
                    style.alignment = .center
                    var centered = attrs
                    centered[.paragraphStyle] = style
                    text.draw(with: rect, options: [.usesLineFragmentOrigin], attributes: centered, context: nil)
                    y += rect.height + 10
                    return
                }

                let isMe = sender == meName
                let textColor: UIColor = isMe ? .white : .black
                var pieces: [String] = m.text.isEmpty ? [] : chunks(m.text)
                if let a = m.attachment {
                    let label = a.fileName.map { "[\(a.kind.label): \($0)]" } ?? "[\(a.kind.label) not included in the export]"
                    pieces = m.text.isEmpty ? [label] : [label] + pieces
                }

                var photo: UIImage?
                if includePhotos, let a = m.attachment, a.kind == .photo || a.kind == .sticker,
                   let name = a.fileName, let folder = mediaFolder {
                    photo = thumbnail(folder.appendingPathComponent(name), maxPixel: 600)
                    if photo != nil && m.text.isEmpty { pieces = [] }
                }

                if let photo {
                    let w: CGFloat = 220
                    let ratio = photo.size.width > 0 ? photo.size.height / photo.size.width : 1
                    let h = min(w * ratio, 300)
                    ensure(h + 2 * padding + 14)
                    let x = isMe ? pageSize.width - margin - w - 2 * padding : margin
                    let box = CGRect(x: x, y: y, width: w + 2 * padding, height: h + 2 * padding + 12)
                    (isMe ? brand : otherFill).setFill()
                    UIBezierPath(roundedRect: box, cornerRadius: 12).fill()
                    photo.draw(in: CGRect(x: x + padding, y: y + padding, width: w, height: h))
                    let who: String = isMe ? "" : sender + " · "
                    let stamp = (who + timeFormatter.string(from: m.date)) as NSString
                    stamp.draw(at: CGPoint(x: x + padding, y: y + padding + h + 2),
                               withAttributes: [.font: timeFont, .foregroundColor: isMe ? UIColor.white : UIColor.darkGray])
                    y += box.height + 6
                }

                for (index, piece) in pieces.enumerated() {
                    let attrs: [NSAttributedString.Key: Any] = [.font: textFont, .foregroundColor: textColor]
                    let text = piece as NSString
                    let bounds = text.boundingRect(with: CGSize(width: maxBubble - 2 * padding, height: 2000),
                                                   options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                   attributes: attrs, context: nil)
                    let showName = !isMe && index == 0
                    let nameHeight: CGFloat = showName ? 12 : 0
                    let textWidth = max(ceil(bounds.width), 70)
                    let textHeight = ceil(bounds.height)
                    let boxHeight = textHeight + nameHeight + 12 + 2 * padding
                    ensure(boxHeight + 6)
                    let boxWidth = textWidth + 2 * padding
                    let x = isMe ? pageSize.width - margin - boxWidth : margin
                    let box = CGRect(x: x, y: y, width: boxWidth, height: boxHeight)
                    (isMe ? brand : otherFill).setFill()
                    UIBezierPath(roundedRect: box, cornerRadius: 12).fill()
                    var cursor = y + padding
                    if showName {
                        (sender as NSString).draw(at: CGPoint(x: x + padding, y: cursor),
                                                  withAttributes: [.font: nameFont, .foregroundColor: brand])
                        cursor += nameHeight
                    }
                    text.draw(with: CGRect(x: x + padding, y: cursor, width: textWidth, height: textHeight),
                              options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
                    cursor += textHeight + 2
                    let stamp = timeFormatter.string(from: m.date) as NSString
                    let stampAttrs: [NSAttributedString.Key: Any] = [.font: timeFont,
                                                                     .foregroundColor: isMe ? UIColor.white : UIColor.gray]
                    let stampWidth = stamp.size(withAttributes: stampAttrs).width
                    stamp.draw(at: CGPoint(x: box.maxX - padding - stampWidth, y: cursor), withAttributes: stampAttrs)
                    y += boxHeight + 6
                }
            }

            // A pool per message: the strings, attribute dictionaries, paths and photo thumbnails of every
            // bubble are autoreleased and otherwise pile up until the whole PDF is done.
            for m in messages {
                autoreleasepool { drawMessage(m) }
            }
        })
    }

    /// Downsampled image via ImageIO, so large photos don't blow up memory.
    static func thumbnail(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func safeExportName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Chat" : String(cleaned.prefix(60))
    }

    /// Writes the export into a fresh temporary folder and returns the file URL.
    static func writeTemp(_ data: Data, name: String, ext: String) -> URL? {
        guard let url = tempURL(name: name, ext: ext) else { return nil }
        do {
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            return nil
        }
    }

    private static var tempRoot: URL { FileManager.default.temporaryDirectory.appendingPathComponent("exports", isDirectory: true) }

    /// Exports are readable copies of a private chat, so they don't stay behind after sharing.
    static func clearTemp() { try? FileManager.default.removeItem(at: tempRoot) }

    /// A file URL in a fresh temporary folder (the folder is created, the file is not).
    static func tempURL(name: String, ext: String) -> URL? {
        let dir = tempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent(safeExportName(name)).appendingPathExtension(ext)
        } catch {
            return nil
        }
    }
}
