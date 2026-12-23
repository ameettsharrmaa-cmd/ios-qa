import XCTest
@testable import PocketLingua

final class ReviewTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }
    /// 9 Nov 2001, 21:46:40 UTC
    private let start = Date(timeIntervalSince1970: 1_005_342_400)

    private func word(_ id: String, box: Int = 1) -> WordRecord {
        WordRecord(conceptID: id, languageID: "es", text: id, seen: 1, firstSeen: start, box: box, due: start)
    }

    func testRightAnswersMoveUpAndWrongOnesGoBack() {
        let second = ReviewSchedule.answered(word("house"), correct: true, at: start, calendar: calendar)
        XCTAssertEqual(second.box, 2)
        XCTAssertGreaterThan(second.due, start)
        XCTAssertLessThan(second.due.timeIntervalSince(start), 86_400) // ready when the next day starts
        let fourth = ReviewSchedule.answered(word("house", box: 3), correct: true, at: start, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: fourth.due).day, 7)
        let known = ReviewSchedule.answered(word("house", box: 5), correct: true, at: start, calendar: calendar)
        XCTAssertTrue(known.known)
        XCTAssertEqual(known.box, 5)
        let back = ReviewSchedule.answered(known, correct: false, at: start, calendar: calendar)
        XCTAssertEqual(back.box, 1)
        XCTAssertFalse(back.known)
        XCTAssertEqual(back.due, start)
    }

    func testStreakOverDays() {
        let day: TimeInterval = 86_400
        var days: [String: DayActivity] = [:]
        for back in 1...3 {
            days[DayStamp.string(start.addingTimeInterval(-day * Double(back)), calendar)] = DayActivity(sentences: 1)
        }
        XCTAssertEqual(ReviewSchedule.streak(days, today: start, calendar: calendar), 3) // not broken yet
        days[DayStamp.string(start, calendar)] = DayActivity(reviews: 2)
        XCTAssertEqual(ReviewSchedule.streak(days, today: start, calendar: calendar), 4)
        XCTAssertEqual(ReviewSchedule.streak(days, today: start.addingTimeInterval(day * 2), calendar: calendar), 0)
        XCTAssertEqual(ReviewSchedule.streak([:], today: start, calendar: calendar), 0)
    }

    func testCardsUseTheLearnersSentence() throws {
        let bank = try XCTUnwrap(WordBank.bundled())
        var data = LearnData()
        for id in ["house", "water", "dog"] {
            let text = try XCTUnwrap(bank.word(id, "es")).text
            let record = WordRecord(conceptID: id, languageID: "es", text: text, seen: 1, firstSeen: start, due: start)
            data.words[record.id] = record
        }
        let mix = MixEngine.mix("I drink water", source: "en", target: "es", level: .few, memory: MixMemory(), bank: bank)
        data.mixes = [SavedMix(date: start, sourceID: "en", targetID: "es", original: "I drink water", segments: mix.segments)]
        let cards = ReviewBuilder.cards(data, bank: bank, sourceID: "en", targetID: "es", hasVoice: true, now: start)
        XCTAssertEqual(cards.count, 3)
        for card in cards {
            XCTAssertTrue(card.options.contains(card.answer))
            XCTAssertEqual(Set(card.options).count, card.options.count)
            XCTAssertGreaterThanOrEqual(card.options.count, 3)
        }
        XCTAssertEqual(cards, ReviewBuilder.cards(data, bank: bank, sourceID: "en", targetID: "es", hasVoice: true, now: start))
        // Due words come in id order: dog (match), house (no sentence yet, so match), water (listen).
        XCTAssertEqual(cards.map { $0.kind }, [.match, .match, .listen])

        data.words["es|dog"] = nil
        let gap = ReviewBuilder.cards(data, bank: bank, sourceID: "en", targetID: "es", hasVoice: false, now: start)
        XCTAssertEqual(gap.last?.kind, .gap(before: "I drink ", after: ""))
        XCTAssertEqual(gap.last?.answer, "agua")
    }

    func testLearningDataSurvivesSaving() throws {
        var data = LearnData()
        data.words["es|house"] = word("house")
        data.days["2026-1-1"] = DayActivity(newWords: 2)
        let copy = try JSONDecoder().decode(LearnData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(copy.words, data.words)
        XCTAssertEqual(copy.days, data.days)
    }
}

final class TranslatorLogicTests: XCTestCase {
    private let supported = ["ar", "de", "en", "en-GB", "es", "fr", "hi", "pt", "zh", "zh-TW"]

    func testDailyQuotaStartsAgainNextDay() throws {
        let name = "quota-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let quota = DailyQuota(name: "a", limit: 3, defaults: defaults)
        let other = DailyQuota(name: "b", limit: 3, defaults: defaults)
        let today = Date(timeIntervalSince1970: 1_800_000_000)
        for _ in 0..<4 { quota.record(on: today) }
        XCTAssertEqual(quota.remaining(on: today), 0)
        XCTAssertEqual(other.remaining(on: today), 3)
        XCTAssertEqual(quota.remaining(on: today.addingTimeInterval(86_400)), 3)
        defaults.removePersistentDomain(forName: name)
    }

    func testLanguageMatching() {
        XCTAssertEqual(LanguageMatch.best("en-US", in: supported), "en")
        XCTAssertEqual(LanguageMatch.best("en-GB", in: supported), "en-GB")
        XCTAssertEqual(LanguageMatch.best("pt-BR", in: supported), "pt")
        XCTAssertEqual(LanguageMatch.best("zh-Hant", in: supported), "zh-TW")
        XCTAssertEqual(LanguageMatch.best("zh-Hans", in: supported), "zh")
        XCTAssertNil(LanguageMatch.best("pa", in: supported), "Punjabi must never fall back to Hindi")
    }

    func testPairSwapping() {
        XCTAssertEqual(LanguagePair(source: "en", target: "es").swapped(detected: nil, fallback: "fr"), LanguagePair(source: "es", target: "en"))
        XCTAssertEqual(LanguagePair(source: nil, target: "es").swapped(detected: "de", fallback: "en"), LanguagePair(source: "es", target: "de"))
        XCTAssertEqual(LanguagePair(source: nil, target: "es").swapped(detected: nil, fallback: "en"), LanguagePair(source: "es", target: "en"))
        XCTAssertEqual(LanguagePair(source: "en", target: "es").settingSource("es", fallback: "fr"), LanguagePair(source: "es", target: "en"))
        XCTAssertEqual(LanguagePair(source: "en", target: "es").settingTarget("en"), LanguagePair(source: "es", target: "en"))
    }

    func testDetection() {
        XCTAssertEqual(LanguageDetector.detect("¿Dónde está la estación de tren más cercana?", supported: supported), "es")
        XCTAssertNil(LanguageDetector.detect("12345", supported: supported))
    }

    func testTranscriptKeepsEarlierSentences() {
        var joiner = TranscriptJoiner()
        joiner.update("Good", endsUtterance: false)
        joiner.update("Good morning.", endsUtterance: true)
        joiner.update("How are", endsUtterance: false)
        XCTAssertEqual(joiner.text, "Good morning. How are")
        joiner.update("Good morning. How are you?", endsUtterance: true)
        XCTAssertEqual(joiner.text, "Good morning. How are you?")
    }

    func testPhotoLinesWithoutLettersAreDropped() {
        XCTAssertEqual(PhotoTextReader.usefulLines([" Bread ", "3.50", "—", "पानी"]), ["Bread", "पानी"])
    }

    func testSpeechLevel() {
        XCTAssertEqual(SpeechListener.normalized(rms: 0), 0)
        XCTAssertEqual(SpeechListener.normalized(rms: 1), 1, accuracy: 0.001)
    }

    @MainActor func testHistoryLimitHidesButKeeps() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(directory: folder)
        for i in 0..<25 {
            store.add(TranslationEntry(kind: .text, sourceID: "en", targetID: "es", sourceText: "\(i)", targetText: "\(i)"))
        }
        XCTAssertEqual(store.visible(isPro: false).count, 20)
        XCTAssertEqual(store.visible(isPro: false).first?.sourceText, "24")
        XCTAssertEqual(store.hiddenCount(isPro: false), 5)
        store.toggleFavorite(try XCTUnwrap(store.entries.last).id)
        let reloaded = HistoryStore(directory: folder)
        XCTAssertEqual(reloaded.visible(isPro: true).count, 25)
        reloaded.clearHistory()
        XCTAssertEqual(reloaded.entries.map { $0.sourceText }, ["0"])
    }

    /// A file that can't be read (the iPhone is locked) must survive new translations and new progress.
    @MainActor func testLockedFilesAreNotReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func allowReading(_ allowed: Bool, _ name: String) throws {
            try FileManager.default.setAttributes([.posixPermissions: allowed ? 0o600 : 0],
                                                  ofItemAtPath: folder.appendingPathComponent(name).path)
        }
        func entry(_ text: String) -> TranslationEntry {
            TranslationEntry(kind: .text, sourceID: "en", targetID: "es", sourceText: text, targetText: text)
        }

        HistoryStore(directory: folder).add(entry("old"))
        try allowReading(false, "history.json")
        let store = HistoryStore(directory: folder)
        store.add(entry("new"))
        XCTAssertEqual(store.entries.map { $0.sourceText }, ["new"])
        try allowReading(true, "history.json")
        store.reloadIfLocked()
        XCTAssertEqual(store.entries.map { $0.sourceText }, ["new", "old"])
        XCTAssertEqual(HistoryStore(directory: folder).entries.count, 2)

        var data = LearnData()
        data.words["es|house"] = WordRecord(conceptID: "house", languageID: "es", text: "casa", seen: 1,
                                            firstSeen: Date(), due: Date())
        try JSONEncoder().encode(data).write(to: folder.appendingPathComponent("learning.json"))
        try allowReading(false, "learning.json")
        let pro = ProStore()
        let learn = LearnModel(app: AppModel(history: store, pro: pro), pro: pro, directory: folder)
        learn.resetProgress()
        XCTAssertTrue(learn.data.words.isEmpty)
        try allowReading(true, "learning.json")
        learn.reloadIfLocked()
        XCTAssertEqual(learn.data.words.count, 1)
    }

    @MainActor func testUnreadableHistoryIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appendingPathComponent("history.json"))
        XCTAssertTrue(HistoryStore(directory: folder).entries.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("history-unreadable-") }, "\(names)")
    }

    @MainActor func testMockEngineIsOffWithoutItsFlag() {
        XCTAssertFalse(AppFlags.mockTranslation)
        let model = AppModel(history: HistoryStore(directory: FileManager.default.temporaryDirectory), pro: ProStore())
        XCTAssertNotNil(model.appleEngine)
    }
}
