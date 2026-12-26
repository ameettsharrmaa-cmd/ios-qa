import XCTest
@testable import ManifestAloud

@MainActor
final class ManifestAloudTests: XCTestCase {
    private var folder: URL!
    private var store: EntryStore!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ma-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = EntryStore(folder: folder, inMemory: true)
    }

    override func tearDown() async throws {
        store = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeFile(_ name: String, bytes: Int, in directory: URL? = nil) throws -> URL {
        let url = (directory ?? folder).appendingPathComponent(name)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    // MARK: Store (the original repository tests, plus the rest of its interface)

    func testSaveWrittenThenReadBack() {
        XCTAssertTrue(store.isUsable)
        XCTAssertTrue(store.saveWritten(name: "Morning", text: "I am calm and capable."))
        XCTAssertEqual(store.entries.count, 1)
        let entry = store.entries[0]
        XCTAssertEqual(entry.name, "Morning")
        XCTAssertEqual(entry.type, .written)
        XCTAssertEqual(entry.text, "I am calm and capable.")
        XCTAssertEqual(entry.wordCount, 5)
        XCTAssertNil(entry.audioPath)
        XCTAssertEqual(entry.durationMs, 0)
        XCTAssertFalse(entry.loopEnabled)
        XCTAssertEqual(store.count(), 1)
    }

    func testSaveVoiceMovesAudioIntoManagedStorage() throws {
        let source = try makeFile("clip.m4a", bytes: 2048)
        XCTAssertTrue(store.saveVoice(name: "Affirmation 1", source: source, durationMs: 12345))
        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(entry.type, .voice)
        XCTAssertEqual(entry.durationMs, 12345)
        let path = try XCTUnwrap(entry.audioPath)
        XCTAssertEqual(URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path,
                       store.audioDir.standardizedFileURL.path)
        XCTAssertEqual(URL(fileURLWithPath: path).lastPathComponent, "\(entry.id).m4a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "The temporary file is moved away")
        XCTAssertEqual(store.onDeviceBytes(), 2048)
    }

    func testSaveVoiceWithoutFileFails() {
        let missing = folder.appendingPathComponent("nothing.m4a")
        XCTAssertFalse(store.saveVoice(name: "Lost", source: missing, durationMs: 100))
        XCTAssertEqual(store.count(), 0)
    }

    func testDeleteRemovesRowAndAudioFile() throws {
        let source = try makeFile("gone.m4a", bytes: 512)
        store.saveVoice(name: "To delete", source: source, durationMs: 1000)
        let entry = try XCTUnwrap(store.entries.first)
        let path = try XCTUnwrap(entry.audioPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        XCTAssertTrue(store.delete(entry))
        XCTAssertEqual(store.count(), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.onDeviceBytes(), 0)
    }

    func testFilterByType() throws {
        store.saveWritten(name: "W", text: "one two three")
        store.saveDump(name: "D", text: "anything at all")
        let audio = try makeFile("v.m4a", bytes: 3, in: store.audioDir)
        store.saveVoice(name: "V", source: audio, durationMs: 500)
        XCTAssertEqual(store.entries(of: nil).count, 3)
        XCTAssertEqual(store.entries(of: .voice).map(\.name), ["V"])
        XCTAssertEqual(store.entries(of: .written).map(\.name), ["W"])
        XCTAssertEqual(store.entries(of: .dump).map(\.name), ["D"])
        XCTAssertTrue(store.entries(of: .dump)[0].isEditableText)
        XCTAssertFalse(store.entries(of: .voice)[0].isEditableText)
    }

    func testLoopAndTranscriptPersist() throws {
        let audio = try makeFile("loop.m4a", bytes: 1)
        store.saveVoice(name: "V", source: audio, durationMs: 100)
        var entry = try XCTUnwrap(store.entries.first)
        XCTAssertFalse(entry.loopEnabled)
        XCTAssertNil(entry.transcript)
        XCTAssertTrue(store.setLoop(entry, enabled: true))
        XCTAssertTrue(store.setTranscript(entry, transcript: "transcribed words"))
        entry = try XCTUnwrap(store.entry(id: entry.id))
        XCTAssertTrue(entry.loopEnabled)
        XCTAssertEqual(entry.transcript, "transcribed words")
        XCTAssertTrue(store.setLoop(entry, enabled: false))
        XCTAssertFalse(try XCTUnwrap(store.entry(id: entry.id)).loopEnabled)
    }

    func testUpdateContentKeepsTypeAndDate() throws {
        store.clock = { 1_000 }
        store.saveDump(name: "Old", text: "old words")
        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertTrue(store.updateContent(entry, name: "New", text: "new words here"))
        let changed = try XCTUnwrap(store.entry(id: entry.id))
        XCTAssertEqual(changed.name, "New")
        XCTAssertEqual(changed.text, "new words here")
        XCTAssertEqual(changed.type, .dump)
        XCTAssertEqual(changed.createdAt, 1_000)
        XCTAssertTrue(store.updateContent(changed, name: "Only name"))
        XCTAssertEqual(store.entry(id: entry.id)?.name, "Only name")
        XCTAssertEqual(store.entry(id: entry.id)?.text, "new words here")
    }

    func testNewestFirst() {
        var now = 100
        store.clock = { now }
        store.saveWritten(name: "first", text: "a")
        now = 300
        store.saveWritten(name: "third", text: "c")
        now = 200
        store.saveWritten(name: "second", text: "b")
        XCTAssertEqual(store.entries.map(\.name), ["third", "second", "first"])
        // Same moment: the one saved last comes first.
        store.saveWritten(name: "second again", text: "d")
        XCTAssertEqual(store.entries.map(\.name), ["third", "second again", "second", "first"])
    }

    func testDatabaseFileSurvivesReopen() throws {
        let home = folder.appendingPathComponent("disk")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var first: EntryStore? = EntryStore(folder: home)
        first?.saveWritten(name: "Kept", text: "still here after a restart")
        let audio = try makeFile("keep.m4a", bytes: 64)
        first?.saveVoice(name: "Voice kept", source: audio, durationMs: 4000, transcript: "hello")
        first = nil
        let second = EntryStore(folder: home)
        XCTAssertEqual(second.count(), 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("affirmations.db").path))
        let voice = try XCTUnwrap(second.entries(of: .voice).first)
        XCTAssertEqual(voice.transcript, "hello")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(voice.audioPath)))
    }

    func testTextWithQuotesAndEmoji() throws {
        let text = "It's \"mine\"; DROP TABLE entries; -- \u{1F331} नमस्ते"
        store.saveWritten(name: "O'Brien", text: text)
        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(entry.name, "O'Brien")
        XCTAssertEqual(entry.text, text)
        XCTAssertEqual(store.count(), 1)
    }

    func testSampleDataIsFiveEntries() {
        SampleData.fill(store)
        XCTAssertEqual(store.count(), 5)
        XCTAssertEqual(store.entries(of: .voice).count, 2)
        XCTAssertEqual(store.entries(of: .written).count, 2)
        XCTAssertEqual(store.entries(of: .dump).count, 1)
        XCTAssertEqual(store.entries.first?.name, "Morning money affirmation")
        XCTAssertGreaterThan(store.onDeviceBytes(), 100_000)
    }

    // MARK: Model and formats

    func testWordCount() {
        XCTAssertEqual(Entry.wordCount(of: ""), 0)
        XCTAssertEqual(Entry.wordCount(of: "   \n "), 0)
        XCTAssertEqual(Entry.wordCount(of: "one"), 1)
        XCTAssertEqual(Entry.wordCount(of: "  I am calm\nand   capable \t"), 5)
        XCTAssertEqual(Entry.wordsLabel(1), "1 word")
        XCTAssertEqual(Entry.wordsLabel(0), "0 words")
        XCTAssertEqual(Entry.wordsLabel(5), "5 words")
    }

    func testDuration() {
        XCTAssertEqual(Format.duration(0), "0:00")
        XCTAssertEqual(Format.duration(499), "0:00")
        XCTAssertEqual(Format.duration(500), "0:01")
        XCTAssertEqual(Format.duration(59_000), "0:59")
        XCTAssertEqual(Format.duration(61_000), "1:01")
        XCTAssertEqual(Format.duration(600_000), "10:00")
        XCTAssertEqual(Format.duration(3_600_000), "1:00:00")
        XCTAssertEqual(Format.duration(3_725_000), "1:02:05")
    }

    func testDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        // 2 June 2026, 12:00 UTC
        XCTAssertEqual(Format.date(1_780_401_600_000, calendar: calendar), "Jun 2, 2026")
        XCTAssertEqual(Format.date(0, calendar: calendar), "Jan 1, 1970")
        // 31 December 2026, 23:00 UTC is already 1 January in Tokyo.
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        XCTAssertEqual(Format.date(1_798_758_000_000, calendar: calendar), "Jan 1, 2027")
    }

    func testBytes() {
        XCTAssertEqual(Format.bytes(0), "0 B")
        XCTAssertEqual(Format.bytes(1023), "1023 B")
        XCTAssertEqual(Format.bytes(1024), "1.0 KB")
        XCTAssertEqual(Format.bytes(1536), "1.5 KB")
        XCTAssertEqual(Format.bytes(10_240), "10 KB")
        XCTAssertEqual(Format.bytes(1_468_006), "1.4 MB")
    }

    func testSubtitles() {
        let created = Format.nowMillis()
        let date = Format.date(created)
        let voice = Entry(id: "a", name: "V", type: .voice, text: nil, audioPath: nil, transcript: nil,
                          durationMs: 65_000, createdAt: created, loopEnabled: false)
        XCTAssertEqual(voice.subtitle, "1:05  ·  \(date)")
        let written = Entry(id: "b", name: "W", type: .written, text: "just one", audioPath: nil, transcript: nil,
                            durationMs: 0, createdAt: created, loopEnabled: false)
        XCTAssertEqual(written.subtitle, "2 words  ·  \(date)")
        let dump = Entry(id: "c", name: "D", type: .dump, text: "many words in here", audioPath: nil, transcript: nil,
                         durationMs: 0, createdAt: created, loopEnabled: false)
        XCTAssertEqual(dump.subtitle, date, "Dumps show the date only")
    }

    func testLibraryHasTenPerTopic() {
        XCTAssertEqual(AffirmationLibrary.categories, ["Money", "Wealth", "Health", "Love", "Abundance", "Property"])
        XCTAssertEqual(AffirmationLibrary.ideas.count, 60)
        for category in AffirmationLibrary.categories {
            XCTAssertEqual(AffirmationLibrary.ideas(for: category).count, 10, category)
            XCTAssertNotEqual(AffirmationLibrary.icon(for: category), "sparkles", category)
        }
        XCTAssertEqual(Set(AffirmationLibrary.ideas.map(\.text)).count, 60, "No affirmation twice")
        XCTAssertEqual(AffirmationLibrary.ideas(for: "Money").first?.text,
                       "Money flows to me easily, and I welcome it with open hands.")
    }

    func testCreateChoices() {
        XCTAssertEqual(CreateChoice.allCases.map(\.title), ["Record voice", "Write text", "Dictate", "Dump"])
        XCTAssertEqual(CreateChoice.voice.route, .record)
        XCTAssertEqual(CreateChoice.dictate.route, .dictate)
        XCTAssertEqual(CreateChoice.dump.route, .write(kind: .dump, existingID: nil, initialText: nil))
        XCTAssertEqual(CreateChoice.written.route, .write(kind: .written, existingID: nil, initialText: nil))
    }

    // MARK: Pro

    func testPlansMatchTheProductIDs() {
        XCTAssertEqual(PlanInfo.samples.map(\.id), ProStore.productIDs)
        XCTAssertEqual(PlanInfo.samples.map(\.title), ["Weekly", "Monthly", "Yearly", "Lifetime"])
        XCTAssertEqual(PlanInfo.samples.map(\.price), ["$4.99", "$9.99", "$29.99", "$49.99"])
        XCTAssertEqual(PlanInfo.samples.filter { $0.trial != nil }.map(\.id), ["manifestaloud_pro_weekly"])
        XCTAssertEqual(Set(ProStore.productIDs).count, 4)
    }

    func testFreeTierRecordingLimit() {
        XCTAssertEqual(ProStore.freeRecordings, 3)
        XCTAssertTrue(ProStore.canRecord(isPro: false, voiceCount: 0))
        XCTAssertTrue(ProStore.canRecord(isPro: false, voiceCount: 2))
        XCTAssertFalse(ProStore.canRecord(isPro: false, voiceCount: 3))
        XCTAssertFalse(ProStore.canRecord(isPro: false, voiceCount: 10))
        XCTAssertTrue(ProStore.canRecord(isPro: true, voiceCount: 10))
    }

    func testRestoreMessages() {
        XCTAssertEqual(ProStore.restoreResult(isPro: true), "Pro is active on this iPhone.")
        XCTAssertEqual(ProStore.restoreResult(isPro: false), "No purchase was found for this Apple ID.")
    }

    // MARK: Events

    func testFirstEntryEventOnlyOnce() throws {
        let suite = "ma-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let analytics = Analytics(defaults: defaults)
        analytics.logWrittenSaved()
        analytics.logFirstEntrySaved()
        analytics.logDumpSaved()
        analytics.logFirstEntrySaved()
        XCTAssertEqual(analytics.recent.map(\.name), ["written_saved", "tutorial_complete", "dump_saved"])
        // A later launch does not send it again.
        let later = Analytics(defaults: defaults)
        later.logFirstEntrySaved()
        XCTAssertTrue(later.recent.isEmpty)
    }

    func testEventNamesAndParameters() throws {
        let suite = "ma-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let analytics = Analytics(defaults: defaults)
        analytics.logRecordingSaved(durationMs: 4200)
        analytics.logDictationCompleted()
        analytics.logAffirmationRead(topic: "Health")
        analytics.logLoopStarted()
        XCTAssertEqual(analytics.recent, [
            AnalyticsEvent(name: "recording_saved", parameters: ["duration_ms": "4200"]),
            AnalyticsEvent(name: "dictation_completed", parameters: [:]),
            AnalyticsEvent(name: "affirmation_read", parameters: ["topic": "Health"]),
            AnalyticsEvent(name: "loop_started", parameters: [:]),
        ])
    }

    // MARK: Audio and speech helpers (the microphone and the recogniser themselves are not tested here)

    func testToneFileIsAValidWav() {
        let data = ToneWriter.wav(seconds: 1)
        XCTAssertEqual(data.count, 44 + 16_000)
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: data.subdata(in: 8..<12), as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: data.subdata(in: 36..<40), as: UTF8.self), "data")
    }

    func testMockRecorderWritesAFile() async throws {
        let recorder = VoiceRecorder(mock: true)
        // The mock asks for no permission and uses no microphone.
        await recorder.setup()
        XCTAssertEqual(recorder.stage, .recording)
        recorder.togglePause()
        XCTAssertTrue(recorder.paused)
        recorder.togglePause()
        XCTAssertFalse(recorder.paused)
        let result = try XCTUnwrap(recorder.stop())
        XCTAssertEqual(recorder.stage, .finishing)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.url.path))
        XCTAssertEqual(result.url.pathExtension, "wav")
        XCTAssertNil(recorder.stop(), "A second stop does nothing")
        try? FileManager.default.removeItem(at: result.url)
    }

    func testDictationJoin() {
        XCTAssertEqual(DictationController.join("", ""), "")
        XCTAssertEqual(DictationController.join("I am calm", ""), "I am calm")
        XCTAssertEqual(DictationController.join("  ", "and ready "), "and ready")
        XCTAssertEqual(DictationController.join("I am calm ", " and ready"), "I am calm and ready")
    }

    func testStopWithNothingHeardGoesBackToIdle() {
        let dictation = DictationController(mock: true)
        XCTAssertEqual(dictation.stage, .preparing)
        XCTAssertEqual(dictation.stop(), "")
        XCTAssertEqual(dictation.display, "")
    }

    func testMockDictationFeedsTheSentence() async throws {
        let dictation = DictationController(mock: true)
        await dictation.setup()
        XCTAssertEqual(dictation.stage, .idle)
        dictation.start()
        XCTAssertEqual(dictation.stage, .listening)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertEqual(dictation.display, DictationController.mockSentence)
        XCTAssertEqual(dictation.stop(), DictationController.mockSentence)
    }

    func testSleepTimerCountsDownAndSwitchesOff() {
        let playback = AudioPlayback()
        XCTAssertNil(playback.sleepRemaining)
        playback.startSleep(seconds: 3)
        XCTAssertEqual(playback.sleepRemaining, 3)
        playback.tickSleep()
        XCTAssertEqual(playback.sleepRemaining, 2)
        playback.tickSleep()
        XCTAssertEqual(playback.sleepRemaining, 1)
        playback.tickSleep()
        XCTAssertNil(playback.sleepRemaining, "At zero the timer is off")
        XCTAssertFalse(playback.playing)
        playback.startSleep(seconds: 300)
        playback.cancelSleep()
        XCTAssertNil(playback.sleepRemaining)
    }

    func testPlaybackReportsMissingFile() {
        let playback = AudioPlayback()
        playback.load(path: nil, loop: false)
        XCTAssertFalse(playback.loaded)
        XCTAssertNotNil(playback.loadError)
        let other = AudioPlayback()
        other.load(path: folder.appendingPathComponent("no-such-file.m4a").path, loop: true)
        XCTAssertFalse(other.loaded)
        XCTAssertNotNil(other.loadError)
    }

    func testPlaybackLoadsAGeneratedTone() throws {
        let url = folder.appendingPathComponent("tone.wav")
        try ToneWriter.wav(seconds: 2).write(to: url)
        let playback = AudioPlayback()
        playback.load(path: url.path, loop: false)
        XCTAssertTrue(playback.loaded, playback.loadError ?? "")
        XCTAssertTrue(abs(playback.durationMs - 2000) <= 50, "\(playback.durationMs)")
        playback.seek(toMs: 1000)
        XCTAssertEqual(playback.positionMs, 1000)
        playback.stop()
    }
}
