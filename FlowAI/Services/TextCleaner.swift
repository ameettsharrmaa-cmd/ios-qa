import Foundation
import NaturalLanguage

/// A word or a punctuation mark from a transcript.
struct FlowToken: Equatable {
    var text: String
    var isPunct: Bool

    var lower: String { text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") }
    var isSentenceEnd: Bool { isPunct && (text == "." || text == "!" || text == "?") }

    static func word(_ s: String) -> FlowToken { FlowToken(text: s, isPunct: false) }
    static func punct(_ s: String) -> FlowToken { FlowToken(text: s, isPunct: true) }
}

/// Deterministic, rule-based dictation cleaner. Used when Apple Intelligence is unavailable,
/// with `-mockAI`, and as the fallback when the model fails. Pure and fully unit-tested.
enum TextCleaner {

    static let punctuation: Set<Character> = [".", ",", "!", "?", ";", ":"]
    static let hesitations: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "er", "erm", "ah", "hmm", "mhm"]
    /// Real words in German, Portuguese and other languages ("er kommt um acht").
    static let englishOnlyHesitations: Set<String> = ["um", "er", "ah"]
    /// "<wrong> no wait <right>" style self-corrections.
    static let correctionMarkers: [[String]] = [["no", "wait"], ["wait", "no"], ["no", "sorry"], ["or", "rather"], ["sorry", "i", "mean"]]
    static let allowedRepeats: Set<String> = ["that", "had", "very", "really", "so", "no", "bye", "ha",
                                              "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

    // MARK: - Public API

    /// Removes fillers and stutters, applies self-corrections, fixes punctuation and
    /// capitalisation, and turns spoken enumerations ("first … second …") into a numbered list.
    /// Pasted text keeps its lines and paragraphs.
    static func clean(_ text: String) -> String { clean(text) { $0 } }

    /// `change` rewrites the words of each line first (contractions and slang).
    static func clean(_ text: String, change: ([FlowToken]) -> [FlowToken]) -> String {
        let english = isEnglish(text)
        let lines = joinWrappedLines(text)
        guard lines.count > 1 else { return cleanLine(change(tokenize(text)), english: english) }
        var out: [String] = []
        for line in lines {
            if line.isEmpty {
                if let last = out.last, !last.isEmpty { out.append("") }
                continue
            }
            var neat = cleanLine(change(tokenize(line)), english: english)
            if neat.isEmpty { continue }
            // Titles, list items and "Hi Sam," don't get a full stop.
            if let end = line.last, !".!?".contains(end), neat.hasSuffix(".") {
                neat.removeLast()
                if punctuation.contains(end) { neat.append(end) }
            }
            out.append(neat)
        }
        while out.last?.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }

    /// Trimmed lines. A long line that goes on in lowercase was only wrapped, so it is joined again.
    static func joinWrappedLines(_ text: String) -> [String] {
        var out: [String] = []
        for part in text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }) {
            let line = part.trimmingCharacters(in: .whitespaces)
            if let last = out.last, last.count >= 40, let end = last.last, !".!?:".contains(end),
               line.first?.isLowercase == true {
                out[out.count - 1] = last + " " + line
            } else {
                out.append(line)
            }
        }
        while out.first?.isEmpty == true { out.removeFirst() }
        while out.last?.isEmpty == true { out.removeLast() }
        return out
    }

    /// Short texts are hard to tell apart, so only a clear answer for a longer one counts as another language.
    static func isEnglish(_ text: String) -> Bool {
        guard text.split(whereSeparator: { $0.isWhitespace }).count >= 5 else { return true }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1000)))
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value > 0.8 else { return true }
        return best.key == .english
    }

    private static func cleanLine(_ tokens: [FlowToken], english: Bool) -> String {
        var t = removeHesitations(tokens, english: english)
        t = normalizePunctuation(t)
        t = applySelfCorrections(t)
        t = removePhraseFillers(t)
        // Many languages repeat words on purpose (Hindi "धीरे धीरे").
        if english { t = removeStutters(t) }
        t = normalizePunctuation(t)
        guard t.contains(where: { !$0.isPunct }) else { return "" }
        if let list = formatEnumeration(t) { return list }
        return renderSentences(t)
    }

    /// Rule-based version of each output style.
    static func apply(_ style: FlowStyle, to text: String) -> String {
        switch style {
        case .clean: return clean(text)
        case .formal: return clean(text, change: formalize)
        case .casual: return clean(text, change: casualize)
        case .email: return emailize(text)
        case .bullets: return bulletize(clean(text))
        case .message: return messageize(text)
        }
    }

    // MARK: - Tokens

    static func tokenize(_ s: String) -> [FlowToken] {
        var out: [FlowToken] = []
        for chunk in s.split(whereSeparator: { $0.isWhitespace }) {
            var word: Substring = chunk
            var leading: [FlowToken] = []
            while let f = word.first, punctuation.contains(f) {
                leading.append(.punct(String(f)))
                word = word.dropFirst()
            }
            var trailing: [FlowToken] = []
            while let l = word.last, punctuation.contains(l) {
                trailing.insert(.punct(String(l)), at: 0)
                word = word.dropLast()
            }
            out.append(contentsOf: leading)
            if !word.isEmpty { out.append(.word(String(word))) }
            out.append(contentsOf: trailing)
        }
        return out
    }

    static func render(_ tokens: [FlowToken]) -> String {
        var s = ""
        for t in tokens {
            if t.isPunct {
                s += t.text
            } else {
                if !s.isEmpty { s += " " }
                s += t.text
            }
        }
        return s
    }

    static func renderSentences(_ tokens: [FlowToken]) -> String {
        render(ensureEnding(capitalize(tokens)))
    }

    // MARK: - Cleanup passes

    /// Words in capitals are abbreviations: "take him to the ER".
    static func isHesitation(_ word: String, english: Bool = true) -> Bool {
        let lower = word.lowercased()
        guard hesitations.contains(lower), word != word.uppercased() else { return false }
        return english || !englishOnlyHesitations.contains(lower)
    }

    static func removeHesitations(_ tokens: [FlowToken], english: Bool = true) -> [FlowToken] {
        tokens.filter { $0.isPunct || !isHesitation($0.text, english: english) }
    }

    static func strength(_ p: String) -> Int {
        switch p {
        case ".", "!", "?": return 2
        case ";", ":": return 1
        default: return 0
        }
    }

    /// Drops leading punctuation and collapses runs (", ." → ".").
    static func normalizePunctuation(_ tokens: [FlowToken]) -> [FlowToken] {
        var out: [FlowToken] = []
        for tok in tokens {
            if tok.isPunct {
                guard let last = out.last else { continue }
                if last.isPunct {
                    if strength(tok.text) > strength(last.text) { out[out.count - 1] = tok }
                    continue
                }
            }
            out.append(tok)
        }
        return out
    }

    /// Matches consecutive words (commas allowed between them). Returns the index after the last word.
    static func matchWords(_ words: [String], in t: [FlowToken], at i: Int) -> Int? {
        var idx = i
        for (n, w) in words.enumerated() {
            if n > 0 {
                while idx < t.count && t[idx].isPunct && t[idx].text == "," { idx += 1 }
            }
            guard idx < t.count, !t[idx].isPunct, t[idx].lower == w else { return nil }
            idx += 1
        }
        return idx
    }

    static func applySelfCorrections(_ input: [FlowToken]) -> [FlowToken] {
        var t = input
        var passes = 0
        while passes < 50, let range = findCorrection(in: t) {
            t.removeSubrange(range)
            t = normalizePunctuation(t)
            passes += 1
        }
        return t
    }

    /// The token range to delete for the first self-correction found, if any.
    static func findCorrection(in t: [FlowToken]) -> Range<Int>? {
        for i in t.indices where !t[i].isPunct {
            // "scratch that" drops the sentence so far.
            if let end = matchWords(["scratch", "that"], in: t, at: i) {
                var start = i
                while start > 0 && !t[start - 1].isSentenceEnd { start -= 1 }
                var stop = end
                while stop < t.count && t[stop].isPunct { stop += 1 }
                return start..<stop
            }

            var markerEnd: Int?
            for m in correctionMarkers {
                if let e = matchWords(m, in: t, at: i) { markerEnd = e; break }
            }
            // "Tuesday, I mean Wednesday": only with a comma before and a word right after.
            if markerEnd == nil, let e = matchWords(["i", "mean"], in: t, at: i),
               i > 0, t[i - 1].text == ",", e < t.count, !t[e].isPunct {
                markerEnd = e
            }
            guard let end = markerEnd else { continue }

            var before: [Int] = []
            var k = i - 1
            while k >= 0 && !t[k].isSentenceEnd {
                if !t[k].isPunct { before.insert(k, at: 0) }
                k -= 1
            }
            var after: [Int] = []
            var a = end
            while a < t.count && !t[a].isSentenceEnd && after.count < 3 {
                if !t[a].isPunct { after.append(a) }
                a += 1
            }
            guard !before.isEmpty, !after.isEmpty else { continue }

            // "5 pm no wait 6 pm" replaces two words: the repeated unit tells how many.
            var count = 1
            let lastBefore = t[before[before.count - 1]].lower
            if after.count > 1 {
                for j in 1..<after.count where t[after[j]].lower == lastBefore {
                    count = j + 1
                    break
                }
            }
            count = min(count, before.count)
            let start = before[before.count - count]
            var stop = end
            while stop < t.count && t[stop].isPunct && !t[stop].isSentenceEnd { stop += 1 }
            return start..<stop
        }
        return nil
    }

    static func removePhraseFillers(_ input: [FlowToken]) -> [FlowToken] {
        var t = input
        let questionWords: Set<String> = ["do", "did", "does", "don't", "didn't", "if", "would", "you'd", "what"]
        var i = 0
        while i < t.count {
            if t[i].isPunct { i += 1; continue }
            let w = t[i].lower
            let prev: FlowToken? = i > 0 ? t[i - 1] : nil
            let atStart = prev == nil || prev?.isSentenceEnd == true
            var removeLen = 0
            var dropPrevComma = false

            if (w == "like" || w == "basically"), i + 1 < t.count, t[i + 1].text == "," {
                removeLen = 2
                dropPrevComma = true
            } else if w == "you", i + 1 < t.count, t[i + 1].lower == "know" {
                let next: FlowToken? = i + 2 < t.count ? t[i + 2] : nil
                let prevWord: String = (prev != nil && prev?.isPunct == false) ? (prev?.lower ?? "") : ""
                let endsHere = next == nil || (next?.isPunct == true && next?.text != "?")
                if endsHere && !questionWords.contains(prevWord) {
                    removeLen = next?.text == "," ? 3 : 2
                    dropPrevComma = true
                }
            } else if w == "i", i + 2 < t.count, t[i + 1].lower == "mean", t[i + 2].text == "," {
                if atStart || prev?.text == "," { removeLen = 3 }
            }

            if removeLen > 0 {
                var start = i
                if dropPrevComma, let p = prev, p.text == "," { start = i - 1 }
                let end = min(t.count, i + removeLen)
                t.removeSubrange(start..<end)
                i = start
                continue
            }
            i += 1
        }
        return t
    }

    static func removeStutters(_ tokens: [FlowToken]) -> [FlowToken] {
        var out: [FlowToken] = []
        for tok in tokens {
            if !tok.isPunct, let last = out.last, !last.isPunct,
               last.lower == tok.lower, !allowedRepeats.contains(tok.lower),
               !tok.text.contains(where: { $0.isNumber }) { // "555 555 1234"
                continue
            }
            out.append(tok)
        }
        return out
    }

    // MARK: - Capitalisation

    static func upperFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.uppercased() + String(s.dropFirst())
    }

    static func fixPronounI(_ s: String) -> String {
        let l = s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        if l == "i" { return "I" }
        if l.hasPrefix("i'") && l.count <= 4 { return "I" + String(s.dropFirst()) }
        return s
    }

    static func capitalize(_ tokens: [FlowToken]) -> [FlowToken] {
        var out = tokens
        var startOfSentence = true
        for i in out.indices {
            if out[i].isPunct {
                if out[i].isSentenceEnd { startOfSentence = true }
                continue
            }
            out[i].text = fixPronounI(out[i].text)
            if startOfSentence {
                out[i].text = upperFirst(out[i].text)
                startOfSentence = false
            }
        }
        return out
    }

    static func ensureEnding(_ tokens: [FlowToken]) -> [FlowToken] {
        var t = tokens
        guard let last = t.last else { return t }
        if !last.isPunct {
            t.append(.punct("."))
        } else if !last.isSentenceEnd {
            t[t.count - 1] = .punct(".")
        }
        return t
    }

    static func trimPunct(_ tokens: [FlowToken]) -> [FlowToken] {
        var t = tokens
        while let f = t.first, f.isPunct { t.removeFirst() }
        while let l = t.last, l.isPunct { t.removeLast() }
        return t
    }

    // MARK: - Lists

    static let ordinalWords: [String: Int] = [
        "first": 1, "firstly": 1, "second": 2, "secondly": 2, "third": 3, "thirdly": 3,
        "fourth": 4, "fifth": 5, "sixth": 6,
    ]
    static let numberWords: [String: Int] = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6]
    static let finalWords: Set<String> = ["lastly", "finally"]
    static let finalRank = 99
    static let listBlockers: Set<String> = [
        "at", "the", "a", "an", "my", "your", "our", "his", "her", "their", "its", "this", "that",
        "for", "in", "on", "of", "to", "every", "each", "per", "one", "just", "is", "was", "be",
        "came", "come", "finished", "place",
    ]

    struct ListMarker: Equatable {
        let start: Int   // includes a leading "and"/"then"
        let end: Int     // index after the marker word(s)
        let rank: Int
    }

    static func findListMarkers(_ t: [FlowToken]) -> [ListMarker] {
        var markers: [ListMarker] = []
        var i = 0
        while i < t.count {
            if t[i].isPunct { i += 1; continue }
            var start = i
            var clauseStart = i == 0 || t[i - 1].isPunct
            if !clauseStart, t[i - 1].lower == "and" || t[i - 1].lower == "then" {
                clauseStart = true
                start = i - 1
            }
            // Speech often has no commas: "I need first milk second eggs". Accept unless the
            // previous word makes it an adjective ("at first", "the second", "my third").
            if !clauseStart && !listBlockers.contains(t[i - 1].lower) { clauseStart = true }
            guard clauseStart else { i += 1; continue }
            let w = t[i].lower
            var rank: Int?
            var end = i + 1
            if let r = ordinalWords[w] {
                rank = r
            } else if finalWords.contains(w) {
                rank = finalRank
            } else if w == "number", i + 1 < t.count, let r = numberWords[t[i + 1].lower] {
                rank = r
                end = i + 2
            }
            if let rank, end < t.count {
                markers.append(ListMarker(start: start, end: end, rank: rank))
                i = end
                continue
            }
            i += 1
        }
        return markers
    }

    /// "I need three things first milk second eggs" → "I need three things:\n1. Milk\n2. Eggs".
    static func formatEnumeration(_ t: [FlowToken]) -> String? {
        let markers = findListMarkers(t)
        guard markers.count >= 2, markers[0].rank == 1 else { return nil }
        var items: [ListMarker] = []
        var expected = 1
        for m in markers {
            if m.rank == expected {
                items.append(m)
                expected += 1
            } else if m.rank == finalRank {
                items.append(m)
                break
            } else {
                break
            }
        }
        guard items.count >= 2 else { return nil }

        var lines: [String] = []
        var outro: [FlowToken] = []
        for (n, m) in items.enumerated() {
            let stop = n + 1 < items.count ? items[n + 1].start : t.count
            guard m.end <= stop else { return nil }
            var body = Array(t[m.end..<stop])
            if n == items.count - 1, let endIdx = body.firstIndex(where: { $0.isSentenceEnd }) {
                outro = Array(body[(endIdx + 1)...])
                body = Array(body[..<endIdx])
            }
            body = trimPunct(body)
            if n == 0, body.count >= 2, body[0].lower == "of", body[1].lower == "all" {
                body.removeFirst(2)
                body = trimPunct(body)
            }
            guard !body.isEmpty else { return nil }
            lines.append("\(n + 1). " + render(capitalize(body)))
        }

        var parts: [String] = []
        var intro = Array(t[0..<items[0].start])
        while let f = intro.first, f.isPunct { intro.removeFirst() }
        if intro.contains(where: { !$0.isPunct }) {
            intro = capitalize(intro)
            if let last = intro.last, last.isPunct {
                if !last.isSentenceEnd { intro[intro.count - 1] = .punct(":") }
            } else {
                intro.append(.punct(":"))
            }
            parts.append(render(intro))
        }
        parts.append(lines.joined(separator: "\n"))
        var text = parts.joined(separator: "\n")
        let outroTrimmed = trimPunct(outro)
        if !outroTrimmed.isEmpty {
            text += "\n\n" + renderSentences(outroTrimmed)
        }
        return text
    }

    // MARK: - Styles

    static let formalMap: [String: String] = [
        "don't": "do not", "can't": "cannot", "won't": "will not", "i'm": "I am", "it's": "it is",
        "that's": "that is", "we're": "we are", "they're": "they are", "you're": "you are",
        "isn't": "is not", "aren't": "are not", "wasn't": "was not", "weren't": "were not",
        "didn't": "did not", "doesn't": "does not", "haven't": "have not", "hasn't": "has not",
        "couldn't": "could not", "wouldn't": "would not", "shouldn't": "should not",
        "i've": "I have", "we've": "we have", "i'll": "I will", "we'll": "we will", "you'll": "you will",
        "let's": "let us", "gonna": "going to", "wanna": "want to", "gotta": "have to",
        "kinda": "somewhat", "yeah": "yes", "yep": "yes", "nope": "no", "hey": "hello", "thanks": "thank you",
    ]

    static let casualPairs: [String: String] = [
        "do not": "don't", "does not": "doesn't", "did not": "didn't", "is not": "isn't",
        "are not": "aren't", "was not": "wasn't", "will not": "won't", "can not": "can't",
        "i am": "I'm", "it is": "it's", "that is": "that's", "we are": "we're", "they are": "they're",
        "you are": "you're", "i will": "I'll", "we will": "we'll", "let us": "let's",
    ]

    static func formalize(_ tokens: [FlowToken]) -> [FlowToken] {
        tokens.map { tok in
            guard !tok.isPunct, let rep = formalMap[tok.lower] else { return tok }
            let upper = tok.text.first?.isUppercase == true
            return .word(upper ? upperFirst(rep) : rep)
        }
    }

    static func casualize(_ tokens: [FlowToken]) -> [FlowToken] {
        var out: [FlowToken] = []
        var i = 0
        while i < tokens.count {
            let tok = tokens[i]
            // Contract only mid-sentence ("What it is." stays).
            if !tok.isPunct, i + 2 < tokens.count, !tokens[i + 1].isPunct, !tokens[i + 2].isPunct,
               let rep = casualPairs[tok.lower + " " + tokens[i + 1].lower] {
                let upper = tok.text.first?.isUppercase == true
                out.append(.word(upper ? upperFirst(rep) : rep))
                i += 2
                continue
            }
            if !tok.isPunct, tok.lower == "cannot" {
                out.append(.word(tok.text.first?.isUppercase == true ? "Can't" : "can't"))
                i += 1
                continue
            }
            out.append(tok)
            i += 1
        }
        return out
    }

    /// Splits tokens into rendered sentences (each keeps its end mark).
    static func sentences(_ tokens: [FlowToken]) -> [String] {
        var result: [String] = []
        var current: [FlowToken] = []
        for tok in tokens {
            current.append(tok)
            if tok.isSentenceEnd {
                if current.contains(where: { !$0.isPunct }) { result.append(render(current)) }
                current = []
            }
        }
        if current.contains(where: { !$0.isPunct }) { result.append(render(current)) }
        return result
    }

    static func dropFinalPeriod(_ s: String) -> String {
        s.hasSuffix(".") ? String(s.dropLast()) : s
    }

    static func bulletize(_ cleaned: String) -> String {
        var out: [String] = []
        for line in cleaned.split(separator: "\n", omittingEmptySubsequences: true) {
            let s = String(line)
            if let r = s.range(of: #"^(\d+\.|[-*•]) "#, options: .regularExpression) {
                out.append("• " + String(s[r.upperBound...]))
            } else if s.hasSuffix(":") {
                out.append(s)
            } else {
                for sentence in sentences(tokenize(s)) {
                    out.append("• " + dropFinalPeriod(sentence))
                }
            }
        }
        return out.joined(separator: "\n")
    }

    static let greetings: [String: String] = ["hi": "Hi", "hey": "Hi", "hello": "Hello", "dear": "Dear"]
    static let signOffs = ["thanks", "thank you", "best", "regards", "cheers", "talk soon", "kind regards"]

    static func emailize(_ raw: String) -> String {
        // The greeting is in the first line; pasted text can have more.
        let lines = joinWrappedLines(raw)
        var tokens = removeHesitations(tokenize(lines.first ?? ""), english: isEnglish(raw))
        while let f = tokens.first, f.isPunct { tokens.removeFirst() }
        var greeting = "Hi,"
        if let first = tokens.first, let g = greetings[first.lower] {
            var nameWords: [String] = []
            var idx = 1
            while idx < tokens.count, nameWords.count < 2, !tokens[idx].isPunct,
                  tokens[idx].text.first?.isUppercase == true {
                nameWords.append(tokens[idx].text)
                idx += 1
            }
            while idx < tokens.count, tokens[idx].isPunct { idx += 1 }
            greeting = ([g] + nameWords).joined(separator: " ") + ","
            tokens = Array(tokens[idx...])
        }
        let body = clean(([render(tokens)] + lines.dropFirst()).joined(separator: "\n"))
        guard !body.isEmpty else { return greeting }

        var paragraphs: [String] = []
        var signOff = "Best regards"
        if body.contains("\n") {
            paragraphs.append(body)
            // Pasted emails often end with their own "Thanks," and a name.
            let ending = body.split(separator: "\n").suffix(2).map { $0.lowercased() }
            if ending.contains(where: { line in signOffs.contains { line.hasPrefix($0) } }) { signOff = "" }
        } else {
            var list = sentences(tokenize(body))
            if let last = list.last {
                let l = last.lowercased()
                if signOffs.contains(where: { l.hasPrefix($0) }) && list.count > 1 {
                    signOff = dropFinalPeriod(last)
                    list.removeLast()
                }
            }
            var group: [String] = []
            for s in list {
                group.append(s)
                if group.count == 3 { paragraphs.append(group.joined(separator: " ")); group = [] }
            }
            if !group.isEmpty { paragraphs.append(group.joined(separator: " ")) }
        }
        return ([greeting] + paragraphs + [signOff]).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func messageize(_ raw: String) -> String {
        let text = clean(raw, change: casualize)
        guard !text.contains("\n") else { return text }
        return dropFinalPeriod(text)
    }
}
