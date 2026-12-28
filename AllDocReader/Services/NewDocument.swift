import Foundation

/// Blank files for "New Word", "New Excel" and "New Slides", made by the app's own writers.
enum NewDocument {
    enum Kind {
        case word, excel, slides
    }

    static func fileName(_ kind: Kind) -> String {
        switch kind {
        case .word: return "New document.docx"
        case .excel: return "New spreadsheet.xlsx"
        case .slides: return "New presentation.pptx"
        }
    }

    /// Word: one empty paragraph. Excel: one empty sheet. Slides: one slide with an empty title and text box.
    static func data(_ kind: Kind) -> Data {
        switch kind {
        case .word: return DocxBuilder.build([])
        case .excel: return XlsxBuilder.build(sheets: [(name: "Sheet1", rows: [])])
        case .slides: return PptxBuilder.build(slides: [(title: "", body: [])])
        }
    }

    /// A blank presentation in the colours of a theme: "New presentation.pptx".
    static func createDeck(_ theme: DeckTheme) throws -> URL {
        let url = AppPaths.uniqueURL(in: AppPaths.exportsDir, name: fileName(.slides))
        try PptxBuilder.build(slides: [(title: "", body: [])], theme: theme).write(to: url, options: .atomic)
        return url
    }

    /// Writes a blank file into the generated-files folder: "New document.docx", then "New document (1).docx" …
    static func create(_ kind: Kind) throws -> URL {
        let url = AppPaths.uniqueURL(in: AppPaths.exportsDir, name: fileName(kind))
        try data(kind).write(to: url, options: .atomic)
        return url
    }
}
