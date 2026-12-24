import Foundation

/// Turns tapped pages into the text `PDFOps.parsePageRange` understands. Pages are zero-based. Pure, tested.
enum PageRangeText {
    /// [0, 1, 3] → "1-2, 4". Keeps the given order; only rising neighbours are joined.
    static func string(from pages: [Int]) -> String {
        var runs: [(first: Int, last: Int)] = []
        for page in pages {
            if let run = runs.last, page == run.last + 1 {
                runs[runs.count - 1] = (first: run.first, last: page)
            } else {
                runs.append((first: page, last: page))
            }
        }
        return runs.map { run in
            run.first == run.last ? "\(run.first + 1)" : "\(run.first + 1)-\(run.last + 1)"
        }
        .joined(separator: ", ")
    }

    /// Adds or removes one page and returns the new text in page order.
    static func toggling(_ page: Int, in pages: [Int]) -> String {
        let next = pages.contains(page) ? pages.filter { $0 != page } : (pages + [page]).sorted()
        return string(from: next)
    }
}
