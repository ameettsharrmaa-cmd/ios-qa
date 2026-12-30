import Foundation

struct PptxContent: Equatable {
    var slides: [PptxSlide]
    var totalSlides: Int
}

struct PptxSlide: Equatable {
    var slideNumber: Int
    var title: String
    var content: [String]
}

/// Reads a .pptx the way the Android app does with Apache POI (`core/util/PptxParser.kt`):
/// for every slide the text shapes in order; the first shape whose name contains "Title" is the title,
/// otherwise the first text is. A file that cannot be read gives no slides.
enum PptxParser {
    static func parse(url: URL) -> PptxContent {
        guard let data = try? Data(contentsOf: url) else { return PptxContent(slides: [], totalSlides: 0) }
        return parse(data: data)
    }

    static func parse(data: Data) -> PptxContent {
        guard let entries = try? ZipReader.entries(data),
              let presentationData = entries["ppt/presentation.xml"],
              let presentation = XMLTree.parse(presentationData) else {
            return PptxContent(slides: [], totalSlides: 0)
        }
        let targets = XlsxParser.relationTargets(entries["ppt/_rels/presentation.xml.rels"], folder: "ppt/")
        var slides: [PptxSlide] = []
        for slideId in presentation.child("sldIdLst")?.all("sldId") ?? [] {
            guard let path = targets[slideId.relationId ?? ""],
                  let slideData = entries[path],
                  let root = XMLTree.parse(slideData) else {
                return PptxContent(slides: [], totalSlides: 0)
            }
            slides.append(slide(root, number: slides.count + 1))
        }
        return PptxContent(slides: slides, totalSlides: slides.count)
    }

    private static func slide(_ root: XNode, number: Int) -> PptxSlide {
        var title = ""
        var content: [String] = []
        for shape in root.child("cSld")?.child("spTree")?.all("sp") ?? [] {
            let text = shapeText(shape).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let shapeName = shape.child("nvSpPr")?.child("cNvPr")?.attrs["name"] ?? ""
            if title.isEmpty && shapeName.lowercased().contains("title") {
                title = text
            } else {
                content.append(text)
            }
        }
        if title.isEmpty && !content.isEmpty {
            title = content.removeFirst()
        }
        return PptxSlide(slideNumber: number, title: title, content: content)
    }

    /// The paragraphs of a shape, one per line.
    private static func shapeText(_ shape: XNode) -> String {
        var out = ""
        for paragraph in shape.child("txBody")?.all("p") ?? [] {
            if !out.isEmpty { out += "\n" }
            for part in paragraph.children {
                switch part.name {
                case "r", "fld":
                    out += part.child("t")?.text ?? ""
                case "br":
                    out += "\n"
                default:
                    break
                }
            }
        }
        return out
    }
}
