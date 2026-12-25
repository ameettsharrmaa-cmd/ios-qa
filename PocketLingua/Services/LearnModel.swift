import SwiftUI

enum MixFailure: LocalizedError, Equatable {
    case empty
    case dailyLimit
    case languageLocked
    case levelLocked
    case packNeeded(String)
    case noWordBank

    var errorDescription: String? {
        switch self {
        case .empty: return "Say or type a sentence first."
        case .dailyLimit: return "You've mixed today's \(FreePlan.dailyMixes) free sentences."
        case .languageLocked: return "The free plan has one learning language."
        case .levelLocked: return "\"Most\" is part of Pro."
        case .packNeeded(let name): return "\(name) needs its iOS language pack first."
        case .noWordBank: return "The word list couldn't be opened. Please reinstall the app."
        }
    }

    var needsPro: Bool { self == .dailyLimit || self == .languageLocked || self == .levelLocked }
}

/// Mix & Learn: the mixing settings, the words met so far and the review.
@MainActor
final class LearnModel: ObservableObject {
    @Published private(set) var speakID: String
    @Published private(set) var learnID: String
    @Published private(set) var level: MixLevel
    @Published private(set) var data = LearnData()
    @Published private(set) var remainingToday: Int

    static let newWordsDefault = 5

    let bank: WordBank?
    private let app: AppModel
    private let pro: ProStore
    private let quota: DailyQuota
    private let defaults: UserDefaults
    private let fileURL: URL
    private let classify: MixEngine.Classifier?
    /// The sentence on screen: changing its level is not a new sentence.
    private var lastSentence = ""
    private var countedWords: Set<String> = []
    /// The saved progress exists but can't be read yet, so it must not be replaced.
    private var isLocked = false

    private enum Key {
        static let speak = "mixSpeak"
        static let learn = "mixLearn"
        static let level = "mixLevel"
    }

    init(app: AppModel, pro: ProStore, defaults: UserDefaults = .standard, directory: URL? = nil) {
        self.app = app
        self.pro = pro
        self.defaults = defaults
        bank = WordBank.bundled()
        // The tagger's models may be missing in the simulator, so UI tests run without it.
        classify = AppFlags.mockTranslation ? nil : MixEngine.tagWords
        let quota = DailyQuota(name: "mix", limit: FreePlan.dailyMixes, defaults: defaults)
        self.quota = quota
        let folder = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PocketLinguaLearn", isDirectory: true)
        fileURL = folder.appendingPathComponent("learning.json")

        if AppFlags.resetData {
            for key in [Key.speak, Key.learn, Key.level, SettingsKey.newWords] { defaults.removeObject(forKey: key) }
            quota.reset()
            if directory == nil { try? FileManager.default.removeItem(at: folder) }
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        remainingToday = quota.remaining()

        let columns = bank?.languages ?? ["en"]
        let device = AppFlags.mockTranslation ? "en" : (Locale.preferredLanguages.first ?? "en")
        let speak = defaults.string(forKey: Key.speak) ?? LanguageMatch.best(device, in: columns) ?? "en"
        speakID = speak
        learnID = defaults.string(forKey: Key.learn) ?? (speak == "es" ? "en" : "es")
        level = MixLevel(rawValue: defaults.integer(forKey: Key.level)) ?? .few
        load()
        if AppFlags.sampleData && data.words.isEmpty { addSamples() }
    }

    // MARK: Languages

    var speakLanguages: [Lang] { (bank?.languages ?? []).map { Lang(id: $0) }.sorted { $0.name < $1.name } }

    /// Languages outside the word bank, where iOS can translate single nouns.
    var extraLanguages: [Lang] {
        let codes = Set((bank?.languages ?? []).map { LanguageMatch.parts($0).code })
        return app.languages.filter { !codes.contains(LanguageMatch.parts($0.id).code) }
    }

    func isInBank(_ id: String) -> Bool { bank?.has(id) ?? false }

    func setSpeak(_ id: String) {
        if id == learnID { learnID = speakID }
        speakID = id
        saveLanguages()
    }

    /// Returns false when the language needs Pro.
    func setLearn(_ id: String) -> Bool {
        guard isUnlocked(id) else { return false }
        if id == speakID {
            speakID = isInBank(learnID) ? learnID : (id == "en" ? "es" : "en")
        }
        learnID = id
        saveLanguages()
        return true
    }

    func isUnlocked(_ id: String) -> Bool { pro.isPro || data.freeLanguageID == nil || data.freeLanguageID == id }

    private func saveLanguages() {
        defaults.set(speakID, forKey: Key.speak)
        defaults.set(learnID, forKey: Key.learn)
        lastSentence = ""
    }

    func setLevel(_ new: MixLevel) -> Bool {
        guard new != .most || pro.isPro else { return false }
        level = new
        defaults.set(new.rawValue, forKey: Key.level)
        return true
    }

    // MARK: Mixing

    var today: DayActivity { data.days[DayStamp.string(Date())] ?? DayActivity() }
    var streak: Int { ReviewSchedule.streak(data.days, today: Date()) }

    private var newWordsPerDay: Int {
        let saved = defaults.integer(forKey: SettingsKey.newWords)
        return saved > 0 ? saved : Self.newWordsDefault
    }

    private var memory: MixMemory {
        var memory = MixMemory()
        for word in data.words.values where word.languageID == learnID {
            memory.met.insert(word.conceptID)
            if word.known { memory.known.insert(word.conceptID) }
        }
        memory.newWordsAllowed = max(0, newWordsPerDay + today.extraNewWords - today.newWords)
        return memory
    }

    /// Mixes a sentence and saves the words in it. Mixing the same sentence at another level is free.
    func mix(_ text: String) async throws -> MixResult {
        let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sentence.contains(where: { $0.isLetter }) else { throw MixFailure.empty }
        guard let bank else { throw MixFailure.noWordBank }
        refreshQuota()
        guard isUnlocked(learnID) else { throw MixFailure.languageLocked }
        guard level != .most || pro.isPro else { throw MixFailure.levelLocked }
        let source = speakID
        let target = learnID
        let id = source + "|" + target + "|" + sentence
        let isNew = id != lastSentence
        guard pro.isPro || !isNew || remainingToday > 0 else { throw MixFailure.dailyLimit }

        var extra: [String: String] = [:]
        if !isInBank(target) { extra = try await extraNouns(in: sentence, source: source, target: target, bank: bank) }
        let result = MixEngine.mix(sentence, source: source, target: target, level: level, memory: memory, bank: bank,
                                   extra: extra, classify: classify)
        guard !result.swaps.isEmpty else { return result }

        if isNew {
            lastSentence = id
            countedWords = []
            if !pro.isPro {
                quota.record()
                refreshQuota()
                if data.freeLanguageID == nil { data.freeLanguageID = target }
            }
            change { $0.sentences += 1 }
        }
        remember(result, target: target)
        let saved = SavedMix(date: Date(), sourceID: source, targetID: target, original: sentence, segments: result.segments)
        data.mixes.removeAll { $0.original == sentence && $0.targetID == target && $0.sourceID == source }
        data.mixes.insert(saved, at: 0)
        if data.mixes.count > LearnData.maximumMixes { data.mixes.removeLast(data.mixes.count - LearnData.maximumMixes) }
        save()
        return result
    }

    private func remember(_ result: MixResult, target: String) {
        for swap in result.swaps where !countedWords.contains(swap.conceptID) {
            countedWords.insert(swap.conceptID)
            let key = target + "|" + swap.conceptID
            if var word = data.words[key] {
                word.seen += 1
                data.words[key] = word
            } else {
                let base = word(swap.conceptID, target)?.text ?? swap.shown
                data.words[key] = WordRecord(conceptID: swap.conceptID, languageID: target, text: base, seen: 1,
                                             firstSeen: Date(), due: Date())
                change { $0.newWords += 1 }
            }
        }
    }

    /// Single nouns from Apple's engine, only when its pack is already installed.
    private func extraNouns(in text: String, source: String, target: String, bank: WordBank) async throws -> [String: String] {
        guard let from = LanguageMatch.best(source, in: app.languages.map { $0.id }),
              await app.status(from: from, to: target) == .installed else {
            throw MixFailure.packNeeded(LanguageNames.name(target))
        }
        var found: [String: String] = [:]
        var ids: [String] = []
        var words: [String] = []
        for match in MixEngine.matches(in: text, source: source, bank: bank, classify: classify)
        where match.entry.pos == .noun && !match.isPlural {
            let id = match.entry.id
            if let saved = data.extraWords[target + "|" + id] {
                found[id] = saved
            } else if let word = match.entry.words[source]?.text, !ids.contains(id) {
                ids.append(id)
                words.append(word)
            }
        }
        guard !words.isEmpty else { return found }
        let output = try await app.engine.translate(words, from: from, to: target)
        for (id, word) in zip(ids, output) {
            let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            found[id] = clean
            data.extraWords[target + "|" + id] = clean
        }
        return found
    }

    /// The bank's cell, or one made from an iOS translation.
    func word(_ conceptID: String, _ languageID: String) -> BankWord? {
        if let word = bank?.word(conceptID, languageID) { return word }
        guard let text = data.extraWords[languageID + "|" + conceptID] else { return nil }
        return BankWord(forms: [text])
    }

    func record(_ conceptID: String) -> WordRecord? { data.words[learnID + "|" + conceptID] }

    /// A few easy pairs to show when nothing in the sentence could be swapped.
    struct Suggestion: Identifiable {
        let id: String
        let source: String
        let target: String
    }

    var suggestions: [Suggestion] {
        ["water", "friend", "house", "food", "today", "book", "tea"].compactMap { id in
            guard let source = bank?.word(id, speakID)?.text, let target = word(id, learnID)?.text else { return nil }
            return Suggestion(id: id, source: source, target: target)
        }
    }

    func allowMoreNewWords() {
        change { $0.extraNewWords += Self.newWordsDefault }
        save()
    }

    func refreshQuota() { remainingToday = quota.remaining() }

    private func change(_ edit: (inout DayActivity) -> Void) {
        let key = DayStamp.string(Date())
        var day = data.days[key] ?? DayActivity()
        edit(&day)
        data.days[key] = day
    }

    // MARK: Words and review

    var words: [WordRecord] {
        data.words.values.filter { $0.languageID == learnID }
            .sorted { a, b in a.firstSeen != b.firstSeen ? a.firstSeen > b.firstSeen : a.conceptID < b.conceptID }
    }

    var dueCount: Int { ReviewBuilder.dueWords(data, languageID: learnID, now: Date()).count }

    func setKnown(_ conceptID: String, _ known: Bool) {
        let key = learnID + "|" + conceptID
        guard var word = data.words[key] else { return }
        word.known = known
        word.box = known ? ReviewSchedule.lastBox : 1
        word.due = ReviewSchedule.due(box: word.box, from: Date())
        data.words[key] = word
        save()
    }

    func reviewCards(hasVoice: Bool) -> [ReviewCard] {
        guard let bank else { return [] }
        return ReviewBuilder.cards(data, bank: bank, sourceID: speakID, targetID: learnID, hasVoice: hasVoice, now: Date())
    }

    func answer(_ card: ReviewCard, correct: Bool) {
        guard let word = data.words[card.word.id] else { return }
        data.words[card.word.id] = ReviewSchedule.answered(word, correct: correct, at: Date())
        change { $0.reviews += 1 }
        save()
    }

    /// Forgets words, sentences and streak. The free language stays as it is.
    func resetProgress() {
        let language = data.freeLanguageID
        data = LearnData()
        data.freeLanguageID = language
        lastSentence = ""
        save()
    }

    // MARK: Storage

    /// iOS can start the app while the iPhone is locked. Call this once files can be read again.
    func reloadIfLocked() {
        if isLocked { load() }
    }

    private func load() {
        switch SavedFile<LearnData>(fileURL) {
        case .missing: isLocked = false
        case .locked: isLocked = true
        case .loaded(let saved):
            isLocked = false
            data = saved
        }
    }

    private func save() {
        if isLocked { return load() } // the saved progress is worth more than one change
        guard let raw = try? JSONEncoder().encode(data) else { return }
        try? raw.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }

    /// `-sampleData`: a few Spanish words that are due, for UI tests.
    private func addSamples() {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        for id in ["house", "dog", "bread", "today"] {
            guard let word = bank?.word(id, "es") else { continue }
            let record = WordRecord(conceptID: id, languageID: "es", text: word.text, seen: 1, firstSeen: yesterday, due: yesterday)
            data.words[record.id] = record
        }
        data.days[DayStamp.string(yesterday)] = DayActivity(newWords: 4, sentences: 2, reviews: 0)
        save()
    }
}
