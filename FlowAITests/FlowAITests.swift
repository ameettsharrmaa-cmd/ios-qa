import XCTest
@testable import FlowAI

final class TextCleanerFillerTests: XCTestCase {

    func testRemovesHesitations() {
        XCTAssertEqual(TextCleaner.clean("um hello uh world"), "Hello world.")
        XCTAssertEqual(TextCleaner.clean("um uh"), "")
        XCTAssertEqual(TextCleaner.clean(""), "")
    }

    func testRemovesLikeOnlyAsFiller() {
        XCTAssertEqual(TextCleaner.clean("I wanted to, like, follow up"), "I wanted to follow up.")
        XCTAssertEqual(TextCleaner.clean("I like pizza"), "I like pizza.")
        XCTAssertEqual(TextCleaner.clean("basically, it works"), "It works.")
    }

    func testRemovesYouKnowAndIMean() {
        XCTAssertEqual(TextCleaner.clean("it was fun you know."), "It was fun.")
        XCTAssertEqual(TextCleaner.clean("you know, I think it works"), "I think it works.")
        XCTAssertEqual(TextCleaner.clean("do you know the way"), "Do you know the way.")
        XCTAssertEqual(TextCleaner.clean("I mean, it's fine"), "It's fine.")
        XCTAssertEqual(TextCleaner.clean("It's fine, I mean, whatever"), "It's fine, whatever.")
        XCTAssertEqual(TextCleaner.clean("I think I mean it"), "I think I mean it.")
    }

    func testRemovesStutters() {
        XCTAssertEqual(TextCleaner.clean("I I think the the plan works"), "I think the plan works.")
        XCTAssertEqual(TextCleaner.clean("that that is fine"), "That that is fine.")
    }

    func testKeepsRealWordsAndNumbers() {
        XCTAssertEqual(TextCleaner.clean("the screw is 5 mm long"), "The screw is 5 mm long.")
        XCTAssertEqual(TextCleaner.clean("er take him to the ER now"), "Take him to the ER now.")
        XCTAssertEqual(TextCleaner.clean("call 555 555 1234 today"), "Call 555 555 1234 today.")
        XCTAssertEqual(TextCleaner.clean("dial five five one two"), "Dial five five one two.")
    }

    func testOtherLanguagesKeepTheirWords() {
        let german = "Ich glaube, er kommt heute um acht Uhr nach Hause und möchte mit uns essen."
        XCTAssertEqual(TextCleaner.clean(german), german)
    }

    func testPastedTextKeepsItsLines() {
        XCTAssertEqual(TextCleaner.clean("Shopping list\n- um milk\n- eggs\n\n\nsee you you there."),
                       "Shopping list\n- milk\n- eggs\n\nSee you there.")
        XCTAssertEqual(TextCleaner.clean("this line is long enough to be wrapped by an\nemail program."),
                       "This line is long enough to be wrapped by an email program.")
        XCTAssertEqual(TextCleaner.apply(.email, to: "Hi Sam,\n\nthe report is ready.\n\nThanks,\nAmit"),
                       "Hi Sam,\n\nThe report is ready.\n\nThanks,\nAmit")
    }
}

final class TranscriptJoinerTests: XCTestCase {
    func testKeepsWhatWasSaidBeforeAPause() {
        var joiner = TranscriptJoiner()
        joiner.update("Good", endsUtterance: false)
        joiner.update("Good morning.", endsUtterance: true)
        joiner.update("How are", endsUtterance: false)
        XCTAssertEqual(joiner.text, "Good morning. How are")
        joiner.update("Good morning. How are you?", endsUtterance: true)
        XCTAssertEqual(joiner.text, "Good morning. How are you?")
    }
}

final class TextImportTests: XCTestCase {
    @MainActor
    func testReadsUTF16AndRefusesBinaryFiles() throws {
        XCTAssertEqual(PolishTextView.readText(Data("Grüße".utf8)), "Grüße")
        XCTAssertEqual(PolishTextView.readText(try XCTUnwrap("Grüße".data(using: .utf16))), "Grüße")
        XCTAssertEqual(PolishTextView.readText(Data([0x47, 0x72, 0xFC])), "Grü")
        XCTAssertNil(PolishTextView.readText(Data([0x00, 0xFF, 0x00, 0xFE])))
    }
}

@MainActor
final class DictationControllerTests: XCTestCase {

    private var suite = ""
    private var dir: URL!

    override func setUp() async throws {
        suite = "flowai-controller-\(UUID().uuidString)"
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    }

    override func tearDown() async throws {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    private func context(usedWords: Int) throws -> PolishContext {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        UsageStore.seedUsed(usedWords, defaults: defaults)
        return PolishContext(isPro: false, terms: [], polisher: FlowPolisher(),
                             history: FlowHistoryStore(directory: dir), usage: UsageStore(defaults: defaults))
    }

    func testWeeklyLimitKeepsTheRawText() async throws {
        let c = try context(usedWords: WordAllowance.weeklyLimit)
        let dictation = DictationController(mockSpeech: true)
        let raw = "um call Sam no wait Kim"
        let outcome = await dictation.polish(raw: raw, style: .clean, context: c, replacing: nil)
        XCTAssertEqual(outcome, .limitReached)
        XCTAssertEqual(c.history.entries.map(\.polished), [raw], "Saved, but not polished")
        XCTAssertEqual(c.history.entries.first?.isRaw, true)

        // Asking again doesn't save it twice, and an edit is stored.
        _ = await dictation.polish(raw: raw, style: .clean, context: c, replacing: c.history.entries.first)
        XCTAssertEqual(c.history.entries.count, 1)
        dictation.saveEdit("Call Kim", history: c.history)
        XCTAssertEqual(c.history.entries.first?.polished, "Call Kim")
        XCTAssertEqual(dictation.editedText, "Call Kim")
    }

    func testStartIsIgnoredWhileListening() async {
        let dictation = DictationController(mockSpeech: true)
        _ = await dictation.start(contextualStrings: [])
        let started = dictation.startedAt
        XCTAssertEqual(dictation.phase, .listening)
        _ = await dictation.start(contextualStrings: [])
        XCTAssertEqual(dictation.startedAt, started)
        dictation.cancel()
        XCTAssertEqual(dictation.phase, .idle)
    }
}

final class TextCleanerCorrectionTests: XCTestCase {

    func testNoWaitReplacesPreviousWord() {
        XCTAssertEqual(TextCleaner.clean("meet me at 5 no wait 6"), "Meet me at 6.")
    }

    func testMultiWordCorrectionUsesRepeatedUnit() {
        XCTAssertEqual(TextCleaner.clean("call me at 5 pm no wait 6 pm tonight"), "Call me at 6 pm tonight.")
    }

    func testIMeanWithCommaIsACorrection() {
        XCTAssertEqual(TextCleaner.clean("let's go on Tuesday, I mean Wednesday"), "Let's go on Wednesday.")
    }

    func testScratchThatDropsTheSentence() {
        XCTAssertEqual(TextCleaner.clean("Buy milk. Call Bob scratch that. Email Bob."), "Buy milk. Email Bob.")
    }

    func testCorrectionInsideLongerText() {
        XCTAssertEqual(TextCleaner.clean("um hey can you send me the report by friday no wait thursday"),
                       "Hey can you send me the report by thursday.")
    }
}

final class TextCleanerFormattingTests: XCTestCase {

    func testCapitalisationAndPronounI() {
        XCTAssertEqual(TextCleaner.clean("i think i'm ready"), "I think I'm ready.")
        XCTAssertEqual(TextCleaner.clean("what time is it?"), "What time is it?")
    }

    func testPunctuationSpacingAndEnding() {
        XCTAssertEqual(TextCleaner.clean("hello , world ,. how are you"), "Hello, world. How are you.")
        XCTAssertEqual(TextCleaner.clean("the end,"), "The end.")
    }

    func testSpokenListBecomesNumberedList() {
        XCTAssertEqual(TextCleaner.clean("I need three things first milk second eggs and third bread"),
                       "I need three things:\n1. Milk\n2. Eggs\n3. Bread")
        XCTAssertEqual(TextCleaner.clean("number one call mom number two pay rent"), "1. Call mom\n2. Pay rent")
        XCTAssertEqual(TextCleaner.clean("first of all, pack. secondly, leave. Thanks."), "1. Pack\n2. Leave\n\nThanks.")
    }

    func testOrdinalsThatAreNotListsStay() {
        XCTAssertEqual(TextCleaner.clean("at first it was hard"), "At first it was hard.")
        XCTAssertEqual(TextCleaner.clean("for the first time I came second"), "For the first time I came second.")
    }

    func testMockTranscriptEndToEnd() {
        XCTAssertEqual(TextCleaner.clean(LiveTranscriber.mockTranscript),
                       "So I wanted to follow up on the launch. Let's meet at 6 on Thursday.\n1. Book the room\n2. Send the invites\n3. Order lunch")
    }
}

final class TextCleanerStyleTests: XCTestCase {

    func testFormalExpandsContractionsAndSlang() {
        XCTAssertEqual(TextCleaner.apply(.formal, to: "hey I'm gonna be late and I can't make it"),
                       "Hello I am going to be late and I cannot make it.")
    }

    func testCasualContracts() {
        XCTAssertEqual(TextCleaner.apply(.casual, to: "I am sure that it is not going to work. I do not know."),
                       "I'm sure that it's not going to work. I don't know.")
    }

    func testBullets() {
        XCTAssertEqual(TextCleaner.apply(.bullets, to: "we need milk. we need eggs too."), "• We need milk\n• We need eggs too")
        XCTAssertEqual(TextCleaner.apply(.bullets, to: "I need three things first milk second eggs and third bread"),
                       "I need three things:\n• Milk\n• Eggs\n• Bread")
    }

    func testEmailGreetingAndSignOff() {
        XCTAssertEqual(TextCleaner.apply(.email, to: "hi Sarah um the report is ready. I'll send it Friday. thanks"),
                       "Hi Sarah,\n\nThe report is ready. I'll send it Friday.\n\nThanks")
        XCTAssertEqual(TextCleaner.apply(.email, to: "the report is ready"), "Hi,\n\nThe report is ready.\n\nBest regards")
    }

    func testMessageIsCasualWithoutFinalPeriod() {
        XCTAssertEqual(TextCleaner.apply(.message, to: "I am running late. I will be there at 6."),
                       "I'm running late. I'll be there at 6")
    }

    func testOnlyCleanIsFree() {
        XCTAssertFalse(FlowStyle.clean.isPro)
        XCTAssertEqual(FlowStyle.allCases.filter(\.isPro).count, 5)
    }
}

final class MessyMarkupTests: XCTestCase {

    private func dropped(_ words: [MarkedWord]) -> [String] { words.filter { $0.dropped }.map { $0.text } }

    func testMarksFillersCorrectionsAndStutters() {
        let raw = "um meet me at 5 no wait 6 at the the cafe"
        XCTAssertEqual(dropped(MessyMarkup.compare(raw: raw, polished: "Meet me at 6 at the cafe.")),
                       ["um", "5", "no", "wait", "the"])
    }

    func testCaseAndPunctuationDoNotCount() {
        let marks = MessyMarkup.compare(raw: "hey sam, it's fine", polished: "Hey Sam. Its fine!")
        XCTAssertEqual(MessyMarkup.droppedCount(marks), 0)
    }

    func testKeepsTheTextExactly() {
        let raw = "first line\n\nuh second  line"
        for marks in [MessyMarkup.compare(raw: raw, polished: "Second line."), MessyMarkup.live(raw)] {
            XCTAssertEqual(marks.map { $0.gap + $0.text }.joined(), raw)
        }
    }

    func testLiveMarksOnlyHesitations() {
        XCTAssertEqual(dropped(MessyMarkup.live("Um, I like, uh, this")), ["Um,", "uh,"])
    }

    func testEmptyAndVeryLongText() {
        XCTAssertEqual(MessyMarkup.compare(raw: "", polished: "Hi"), [])
        XCTAssertEqual(dropped(MessyMarkup.compare(raw: "um uh", polished: "")), ["um", "uh"])
        let long = Array(repeating: "um", count: MessyMarkup.maxWords + 1).joined(separator: " ")
        XCTAssertEqual(MessyMarkup.compare(raw: long, polished: "x"), [MarkedWord(gap: "", text: long, dropped: false)])
    }

    func testHomeExampleReadsWellInEveryStyle() {
        XCTAssertEqual(NeatExample.neat(.clean), "Hi Sam I am running late. Let's meet at 6. Bring the slides.")
        for style in FlowStyle.allCases {
            XCTAssertTrue(NeatExample.neat(style).contains("6"), style.title)
            XCTAssertFalse(NeatExample.neat(style).contains("no wait"), style.title)
        }
    }
}

final class WordAllowanceTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2 // Monday
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testCountWords() {
        XCTAssertEqual(WordAllowance.countWords("Hello, world."), 2)
        XCTAssertEqual(WordAllowance.countWords("• Milk\n• Eggs\n1. Bread"), 4)
        XCTAssertEqual(WordAllowance.countWords("   "), 0)
        XCTAssertEqual(WordAllowance.countWords("Meet at 6 pm — thanks!"), 5)
    }

    func testRecordsWithinAWeekAndResetsNextWeek() {
        let monday = date(2026, 12, 14)
        let sunday = date(2026, 12, 20, 22)
        let nextMonday = date(2026, 12, 21, 1)
        var a = WordAllowance(weekStart: WordAllowance.weekStart(for: monday, calendar: calendar))
        a.record(1500, now: monday, calendar: calendar)
        a.record(400, now: sunday, calendar: calendar)
        XCTAssertEqual(a.usedWords(now: sunday, calendar: calendar), 1900)
        XCTAssertEqual(a.remaining(now: sunday, calendar: calendar), 100)
        XCTAssertFalse(a.isExhausted(now: sunday, calendar: calendar))
        a.record(100, now: sunday, calendar: calendar)
        XCTAssertTrue(a.isExhausted(now: sunday, calendar: calendar))

        XCTAssertEqual(a.usedWords(now: nextMonday, calendar: calendar), 0)
        XCTAssertFalse(a.isExhausted(now: nextMonday, calendar: calendar))
        XCTAssertEqual(a.resetDate(now: sunday, calendar: calendar), date(2026, 12, 21, 0))
        a.record(10, now: nextMonday, calendar: calendar)
        XCTAssertEqual(a.used, 10)
        XCTAssertEqual(a.weekStart, date(2026, 12, 21, 0))
    }

    func testNegativeWordsIgnored() {
        var a = WordAllowance(weekStart: WordAllowance.weekStart(for: date(2026, 12, 14), calendar: calendar))
        a.record(-5, now: date(2026, 12, 15), calendar: calendar)
        XCTAssertEqual(a.used, 0)
    }
}

final class PersonalDictionaryTests: XCTestCase {

    func testReplacesVariantsAndFixesCase() {
        let terms = [DictionaryTerm(term: "Anaya", soundsLike: ["a naya", "ananya"]),
                     DictionaryTerm(term: "Kubernetes", soundsLike: ["cooper netties"])]
        XCTAssertEqual(PersonalDictionary.apply(terms, to: "Tell ananya about cooper  netties and anaya."),
                       "Tell Anaya about Kubernetes and Anaya.")
        XCTAssertEqual(PersonalDictionary.apply(terms, to: "A naya called."), "Anaya called.")
    }

    func testWholeWordsOnly() {
        let terms = [DictionaryTerm(term: "Al", soundsLike: [])]
        XCTAssertEqual(PersonalDictionary.apply(terms, to: "al said it's all fine"), "Al said it's all fine")
    }

    func testSpecialCharactersAreLiteral() {
        let terms = [DictionaryTerm(term: "C++", soundsLike: ["c plus plus"]), DictionaryTerm(term: "$Dollar", soundsLike: ["dollar"])]
        XCTAssertEqual(PersonalDictionary.apply(terms, to: "I write c plus plus"), "I write C++")
        XCTAssertEqual(PersonalDictionary.apply(terms, to: "one dollar"), "one $Dollar")
    }

    func testParseVariantsAndContextualStrings() {
        XCTAssertEqual(PersonalDictionary.parseVariants(" a naya, ,ananya "), ["a naya", "ananya"])
        XCTAssertEqual(PersonalDictionary.contextualStrings([DictionaryTerm(term: " Anaya "), DictionaryTerm(term: "  ")]), ["Anaya"])
    }

    @MainActor
    func testDictionaryStorePersists() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flowai-dict-\(UUID().uuidString)")
        let store = DictionaryStore(directory: dir)
        store.add(term: "Zed", soundsLike: "zedd")
        store.add(term: "anaya", soundsLike: "")
        store.add(term: "Anaya", soundsLike: "a naya")
        XCTAssertEqual(store.terms.map(\.term), ["Anaya", "Zed"])
        let reopened = DictionaryStore(directory: dir)
        XCTAssertEqual(reopened.terms.first?.soundsLike, ["a naya"])
        reopened.delete(reopened.terms[0].id)
        XCTAssertEqual(DictionaryStore(directory: dir).terms.map(\.term), ["Zed"])
    }
}

@MainActor
final class HistoryStoreTests: XCTestCase {

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("flowai-history-\(UUID().uuidString)")
    }

    func testAddUpdateDeleteAndReload() {
        let dir = tempDir()
        let store = FlowHistoryStore(directory: dir)
        XCTAssertTrue(store.entries.isEmpty)
        let older = DictationEntry(created: Date(timeIntervalSince1970: 1_000), raw: "a", polished: "A.", style: .clean, words: 1)
        let newer = DictationEntry(created: Date(timeIntervalSince1970: 2_000), raw: "b", polished: "B.", style: .email, words: 1)
        store.add(older)
        store.add(newer)
        XCTAssertEqual(store.latest(1).map(\.id), [newer.id])
        XCTAssertEqual(store.latest(5).count, 2)
        XCTAssertEqual(store.latest(-1).count, 0)

        var edited = older
        edited.polished = "Edited."
        store.update(edited)
        let reopened = FlowHistoryStore(directory: dir)
        XCTAssertEqual(reopened.entries.map(\.id), [newer.id, older.id])
        XCTAssertEqual(reopened.entry(older.id)?.polished, "Edited.")
        XCTAssertEqual(reopened.entry(newer.id)?.style, .email)

        reopened.delete(newer.id)
        XCTAssertEqual(FlowHistoryStore(directory: dir).entries.count, 1)
        reopened.clear()
        XCTAssertTrue(FlowHistoryStore(directory: dir).entries.isEmpty)
    }

    func testKeyboardReaderSeesSameFile() {
        let dir = tempDir()
        let store = FlowHistoryStore(directory: dir)
        store.add(DictationEntry(raw: "x", polished: "Shared text.", style: .clean, words: 2))
        let read = FlowHistoryStore.readEntries(from: FlowHistoryStore.fileURL(in: dir))
        XCTAssertEqual(read.first?.polished, "Shared text.")
    }

    func testCapsEntryCount() {
        let store = FlowHistoryStore(directory: tempDir())
        for i in 0..<(FlowHistoryStore.maxEntries + 5) {
            store.add(DictationEntry(created: Date(timeIntervalSince1970: Double(i)), raw: "r", polished: "p", style: .clean, words: 1))
        }
        XCTAssertEqual(store.entries.count, FlowHistoryStore.maxEntries)
    }

    /// Files that can't be read (yet) must survive the next dictation.
    func testLockedAndUnreadableFilesAreKept() throws {
        let dir = tempDir()
        let file = FlowHistoryStore.fileURL(in: dir)
        FlowHistoryStore(directory: dir).add(DictationEntry(raw: "old", polished: "Old.", style: .clean, words: 1))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let store = FlowHistoryStore(directory: dir)
        store.add(DictationEntry(raw: "new", polished: "New.", style: .clean, words: 1))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        store.reloadIfLocked()
        XCTAssertEqual(store.entries.map(\.raw), ["new", "old"])
        XCTAssertEqual(FlowHistoryStore(directory: dir).entries.count, 2)

        try Data("not json".utf8).write(to: file)
        XCTAssertTrue(FlowHistoryStore(directory: dir).entries.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("history-unreadable-") }, "\(names)")
    }

    func testMissingFileReadsEmpty() {
        XCTAssertTrue(FlowHistoryStore.readEntries(from: tempDir().appendingPathComponent("none.json")).isEmpty)
    }
}

final class AudioLevelTests: XCTestCase {
    func testNormalizedDecibels() {
        XCTAssertEqual(LiveTranscriber.normalized(db: -80), 0)
        XCTAssertEqual(LiveTranscriber.normalized(db: 0), 1)
        XCTAssertEqual(LiveTranscriber.normalized(db: -25), 0.5, accuracy: 0.001)
    }
}
