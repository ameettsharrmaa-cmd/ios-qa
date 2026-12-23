import Foundation

/// One spoken word, the space before it, and whether the tidy version left it out.
struct MarkedWord: Equatable {
    let gap: String
    let text: String
    let dropped: Bool
}

/// Works out which spoken words disappeared, so screens can cross them out. Pure logic, tested.
enum MessyMarkup {
    /// Longer texts are shown without marks: comparing them word by word would be slow.
    static let maxWords = 300

    static func normalize(_ word: String) -> String {
        String(word.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// Marks hesitations ("um", "uh") while the person is still talking.
    static func live(_ text: String) -> [MarkedWord] {
        split(text).map { part in
            MarkedWord(gap: part.gap, text: part.word,
                       dropped: TextCleaner.isHesitation(String(part.word.filter { $0.isLetter || $0.isNumber })))
        }
    }

    /// Marks every spoken word that isn't in the tidy text, keeping the longest common run of words.
    static func compare(raw: String, polished: String) -> [MarkedWord] {
        let parts = split(raw)
        let b: [String] = split(polished).map { normalize($0.word) }.filter { !$0.isEmpty }
        guard parts.count <= maxWords, b.count <= maxWords else {
            return [MarkedWord(gap: "", text: raw, dropped: false)]
        }
        let a: [String] = parts.map { normalize($0.word) }
        let n = a.count
        let m = b.count

        // common[i][j]: longest common subsequence of a[i...] and b[j...].
        var common: [[Int]] = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                if a[i] == b[j] {
                    common[i][j] = common[i + 1][j + 1] + 1
                } else {
                    common[i][j] = max(common[i + 1][j], common[i][j + 1])
                }
            }
        }

        var out: [MarkedWord] = []
        var j = 0
        for i in 0..<n {
            var kept = a[i].isEmpty // bare punctuation is never crossed out
            if !kept {
                while j < m && a[i] != b[j] && common[i][j + 1] > common[i + 1][j] { j += 1 }
                if j < m && a[i] == b[j] {
                    kept = true
                    j += 1
                }
            }
            out.append(MarkedWord(gap: parts[i].gap, text: parts[i].word, dropped: !kept))
        }
        return out
    }

    static func droppedCount(_ words: [MarkedWord]) -> Int {
        words.filter { $0.dropped }.count
    }

    private static func split(_ text: String) -> [(gap: String, word: String)] {
        var out: [(gap: String, word: String)] = []
        var gap = ""
        var word = ""
        for ch in text {
            if ch.isWhitespace {
                if !word.isEmpty {
                    out.append((gap: gap, word: word))
                    gap = ""
                    word = ""
                }
                gap.append(ch)
            } else {
                word.append(ch)
            }
        }
        if !word.isEmpty { out.append((gap: gap, word: word)) }
        return out
    }
}
