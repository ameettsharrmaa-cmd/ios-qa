import Foundation

struct WordRecord: Codable, Hashable, Identifiable {
    var conceptID: String
    var languageID: String
    var text: String
    var seen = 0
    var firstSeen: Date
    var known = false
    /// Leitner box, 1 (new) to 5.
    var box = 1
    var due: Date

    var id: String { languageID + "|" + conceptID }
}

struct SavedMix: Codable, Hashable, Identifiable {
    var id = UUID()
    var date: Date
    var sourceID: String
    var targetID: String
    var original: String
    var segments: [MixSegment]
}

struct DayActivity: Codable, Hashable {
    var newWords = 0
    var sentences = 0
    var reviews = 0
    /// Extra new words the learner asked for today.
    var extraNewWords = 0

    var isActive: Bool { sentences > 0 || reviews > 0 }
}

/// Everything Mix & Learn keeps on the device.
struct LearnData: Codable {
    var words: [String: WordRecord] = [:]
    var mixes: [SavedMix] = []        // newest first
    var days: [String: DayActivity] = [:]
    /// The one learning language of the free plan, fixed by the first mixed sentence.
    var freeLanguageID: String?
    /// Nouns from Apple's translation for languages outside the word bank: "language|concept" to word.
    var extraWords: [String: String] = [:]

    static let maximumMixes = 300
}

/// Leitner boxes: a right answer moves a word up, a wrong one sends it back to box 1.
enum ReviewSchedule {
    static let lastBox = 5
    static let days = [1: 0, 2: 1, 3: 3, 4: 7, 5: 16]

    /// Words become due at the start of a day, so they are ready in the morning.
    static func due(box: Int, from date: Date, calendar: Calendar = .current) -> Date {
        let wait = days[box] ?? 0
        guard wait > 0 else { return date }
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: wait, to: start) ?? date
    }

    static func answered(_ word: WordRecord, correct: Bool, at date: Date, calendar: Calendar = .current) -> WordRecord {
        var next = word
        if correct {
            if word.box >= lastBox { next.known = true }
            next.box = min(lastBox, word.box + 1)
        } else {
            next.box = 1
            next.known = false
        }
        next.due = due(box: next.box, from: date, calendar: calendar)
        return next
    }

    /// Days in a row with activity. Today counts once something was done; until then yesterday keeps it alive.
    static func streak(_ days: [String: DayActivity], today: Date, calendar: Calendar = .current) -> Int {
        func active(_ date: Date) -> Bool { days[DayStamp.string(date, calendar)]?.isActive ?? false }
        func before(_ date: Date) -> Date { calendar.date(byAdding: .day, value: -1, to: date) ?? date }
        var day = active(today) ? today : before(today)
        var count = 0
        while active(day), count < 5_000 {
            count += 1
            day = before(day)
        }
        return count
    }
}

struct ReviewCard: Identifiable, Hashable {
    enum Kind: Hashable {
        case match                       // see the word, choose its meaning
        case listen                      // hear the word, choose it
        case gap(before: String, after: String)   // fill the learner's own sentence
    }

    let id: Int
    let word: WordRecord
    let kind: Kind
    let options: [String]
    let answer: String
}

/// Builds the cards for one session. The same words on the same day give the same cards.
enum ReviewBuilder {
    static let sessionSize = 10
    static let optionCount = 4

    static func dueWords(_ data: LearnData, languageID: String, now: Date) -> [WordRecord] {
        data.words.values
            .filter { $0.languageID == languageID && $0.due <= now }
            .sorted { a, b in a.due != b.due ? a.due < b.due : a.conceptID < b.conceptID }
    }

    static func cards(_ data: LearnData, bank: WordBank, sourceID: String, targetID: String, hasVoice: Bool,
                      now: Date) -> [ReviewCard] {
        var cards: [ReviewCard] = []
        for word in dueWords(data, languageID: targetID, now: now) {
            if cards.count == sessionSize { break }
            let turn = cards.count
            if let card = makeCard(turn, word, data, bank, sourceID, targetID, hasVoice) { cards.append(card) }
        }
        return cards
    }

    private static func makeCard(_ turn: Int, _ word: WordRecord, _ data: LearnData, _ bank: WordBank, _ sourceID: String,
                             _ targetID: String, _ hasVoice: Bool) -> ReviewCard? {
        // Take turns between the card types and fall back to matching.
        if turn % 3 == 1, let gap = gapCard(turn, word, data, bank, targetID) { return gap }
        if turn % 3 == 2, hasVoice,
           let options = makeOptions(word, word.text, words(in: targetID, data, bank), bank, turn) {
            return ReviewCard(id: turn, word: word, kind: .listen, options: options, answer: word.text)
        }
        guard let meaning = bank.word(word.conceptID, sourceID)?.text,
              let options = makeOptions(word, meaning, words(in: sourceID, data, bank), bank, turn) else { return nil }
        return ReviewCard(id: turn, word: word, kind: .match, options: options, answer: meaning)
    }

    private static func gapCard(_ turn: Int, _ word: WordRecord, _ data: LearnData, _ bank: WordBank,
                                _ targetID: String) -> ReviewCard? {
        for mix in data.mixes where mix.targetID == targetID {
            guard let index = mix.segments.firstIndex(where: { $0.swap?.conceptID == word.conceptID }),
                  let swap = mix.segments[index].swap, !swap.isPlural else { continue }
            guard let options = makeOptions(word, word.text, words(in: targetID, data, bank), bank, turn) else { return nil }
            let before = mix.segments[..<index].map { $0.text }.joined()
            let after = mix.segments[(index + 1)...].map { $0.text }.joined()
            return ReviewCard(id: turn, word: word, kind: .gap(before: before, after: after), options: options, answer: word.text)
        }
        return nil
    }

    /// Concept id and text for every word known in a language.
    private static func words(in languageID: String, _ data: LearnData, _ bank: WordBank) -> [(id: String, text: String)] {
        if bank.has(languageID) {
            return bank.entries.compactMap { entry in entry.words[languageID].map { (id: entry.id, text: $0.text) } }
        }
        return data.words.values.filter { $0.languageID == languageID }
            .sorted { $0.conceptID < $1.conceptID }
            .map { (id: $0.conceptID, text: $0.text) }
    }

    private static func makeOptions(_ word: WordRecord, _ answer: String, _ pool: [(id: String, text: String)],
                                _ bank: WordBank, _ turn: Int) -> [String]? {
        guard let entry = bank.entry(word.conceptID) else { return nil }
        // Words of the same kind make fair wrong answers. The same topic comes first.
        var near: [String] = []
        var far: [String] = []
        for item in pool where item.id != word.conceptID {
            guard let other = bank.entry(item.id), other.pos == entry.pos, item.text != answer else { continue }
            if other.topic == entry.topic { near.append(item.text) } else { far.append(item.text) }
        }
        let start = seed(word.conceptID) + word.seen
        var wrong: [String] = []
        for list in [near, far] where !list.isEmpty {
            for step in 0..<list.count {
                if wrong.count == optionCount - 1 { break }
                let text = list[(start + step * 7) % list.count]
                if !wrong.contains(text) { wrong.append(text) }
            }
        }
        guard wrong.count >= 2 else { return nil }
        var result = wrong
        result.insert(answer, at: (start + turn) % (wrong.count + 1))
        return result
    }

    private static func seed(_ text: String) -> Int {
        text.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) % 9_973 }
    }
}
