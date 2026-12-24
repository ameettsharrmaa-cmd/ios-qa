import XCTest
@testable import VoxNote

final class FormatTests: XCTestCase {
    func testDuration() {
        XCTAssertEqual(Format.duration(0), "0:00")
        XCTAssertEqual(Format.duration(65.9), "1:05")
        XCTAssertEqual(Format.duration(3725), "1:02:05")
        XCTAssertEqual(Format.duration(-4), "0:00")
    }

    func testWordCountAndSearch() {
        XCTAssertEqual(Format.wordCount("  one two\nthree "), 3)
        let r = Recording(title: "Team standup", fileName: "a.m4a", transcript: "The pricing page needs copy")
        XCTAssertTrue(Format.matches(r, query: ""))
        XCTAssertTrue(Format.matches(r, query: "STANDUP"))
        XCTAssertTrue(Format.matches(r, query: "pricing"))
        XCTAssertFalse(Format.matches(r, query: "invoice"))
    }

    func testMeterLevel() {
        XCTAssertEqual(AudioEngine.normalized(power: -160), 0)
        XCTAssertEqual(AudioEngine.normalized(power: -25), 0.5, accuracy: 0.001)
        XCTAssertEqual(AudioEngine.normalized(power: 3), 1)
    }

    func testTranscriptQuota() {
        let defaults = UserDefaults(suiteName: "TranscriptQuotaTests")!
        defaults.removePersistentDomain(forName: "TranscriptQuotaTests")
        let q = TranscriptQuota(defaults: defaults)
        for _ in 0..<TranscriptQuota.freeLimit {
            XCTAssertTrue(q.canUse(isPro: false))
            q.record(isPro: false)
        }
        XCTAssertFalse(q.canUse(isPro: false))
        XCTAssertTrue(q.canUse(isPro: true))
    }
}

@MainActor
final class RecordingStoreTests: XCTestCase {
    /// The list can't be read while the phone is locked. A recording made then must not replace the old ones.
    @MainActor
    func testUnreadableListIsNotOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        func record(_ store: RecordingStore, _ title: String) {
            let url = store.newFileURL(ext: "caf")
            RecordingStore.writeTone(to: url, seconds: 1, frequency: 440)
            store.add(fileURL: url, title: title)
        }
        record(RecordingStore(directory: dir), "Old")
        let list = dir.appendingPathComponent("recordings.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: list)

        let store = RecordingStore(directory: dir)
        XCTAssertTrue(store.recordings.isEmpty)
        record(store, "New")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: list)
        store.openIfBlocked()
        XCTAssertEqual(Set(store.recordings.map(\.title)), ["Old", "New"])
        XCTAssertEqual(RecordingStore(directory: dir).recordings.count, 2)
    }

    func testAddUpdateDeletePersist() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vox-\(UUID().uuidString)")
        let store = RecordingStore(directory: dir)
        let file = store.newFileURL(ext: "caf")
        RecordingStore.writeTone(to: file, seconds: 2, frequency: 440)
        var r = store.add(fileURL: file, title: "Tone")
        XCTAssertEqual(r.duration, 2, accuracy: 0.1)
        r.transcript = "hello world"
        store.update(r)

        let reloaded = RecordingStore(directory: dir)
        XCTAssertEqual(reloaded.recordings.first?.wordCount, 2)
        reloaded.delete(r)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(RecordingStore(directory: dir).recordings.isEmpty)
    }
}

final class SpeechLanguageTests: XCTestCase {
    private let all = ["de-DE", "en-GB", "en-IN", "en-US", "es-ES", "es-MX", "hi-IN", "pt-BR", "zh-CN", "zh-TW"]

    func testStartsWithThePhonesLanguage() {
        XCTAssertEqual(SpeechLanguage.ranked(all, for: ["hi-IN", "en-IN"]).prefix(2), ["hi-IN", "en-IN"])
        XCTAssertEqual(SpeechLanguage.ranked(all, for: ["en-GB"]).first, "en-GB")
        XCTAssertEqual(SpeechLanguage.ranked(all, for: ["en-DE"]).first, "en-US", "Region not offered: the usual one")
        XCTAssertEqual(SpeechLanguage.ranked(all, for: ["zh-Hans-CN"]).first, "zh-CN")
        XCTAssertEqual(SpeechLanguage.ranked(all, for: ["zh-Hant-US"]).first, "zh-TW")
        XCTAssertTrue(SpeechLanguage.ranked(all, for: ["ta-IN"]).isEmpty)
        XCTAssertEqual(SpeechLanguage.space("hi-IN"), " ")
        XCTAssertEqual(SpeechLanguage.space("ja-JP"), "")
    }
}

final class NotesTests: XCTestCase {
    func testNotesKeepWhatWasWrittenMeanwhile() {
        var before = Recording(title: "Call", fileName: "a.m4a")
        before.todos = [TodoItem(text: "Old"), TodoItem(text: "Call Sam")]
        var now = before
        now.todos?[1].done = true
        now.todos?.append(TodoItem(text: "Book the room"))
        let result = NotesResult(summary: "New.", todos: ["Ship", "call sam"], source: .keySentences)
        WorkCenter.apply(result, to: &now, startedFrom: before)
        XCTAssertEqual(now.todos?.map(\.text), ["Ship", "Call Sam", "Book the room"])
        XCTAssertEqual(now.summary, "New.")

        now.summary = "Written by hand."
        WorkCenter.apply(result, to: &now, startedFrom: before)
        XCTAssertEqual(now.summary, "Written by hand.")
    }

    private let standup = "Quick update from the design team. The onboarding screens are done and handed off. Next we're testing the checkout flow with five customers on Thursday. Blocker: we still need final copy for the pricing page."

    func testKeySentencesAreCopiedNotWritten() {
        let notes = KeySentences.make(standup)
        XCTAssertEqual(notes.source, .keySentences)
        XCTAssertFalse(notes.summary.isEmpty)
        for line in notes.summary.components(separatedBy: "\n") { XCTAssertTrue(standup.contains(line), line) }
        XCTAssertEqual(notes.todos, ["Blocker: we still need final copy for the pricing page."])
        XCTAssertEqual(notes, KeySentences.make(standup))
    }

    func testTaskCues() {
        XCTAssertEqual(KeySentences.tasks(["Don’t forget the milk.", "Do we need to go?", "The mustard is yellow.", "It rained."]),
                       ["Don’t forget the milk."])
    }

    func testChunksKeepEveryWord() {
        let long = Array(repeating: standup, count: 200).joined(separator: " ")
        let chunks = TextSplit.chunks(long, limit: 6_000)
        XCTAssertGreaterThan(chunks.count, 5)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 6_000 })
        XCTAssertEqual(chunks.map(Format.wordCount).reduce(0, +), Format.wordCount(long))
        let noPunctuation = Array(repeating: "word", count: 5_000).joined(separator: " ")
        XCTAssertTrue(TextSplit.chunks(noPunctuation, limit: 1_000).allSatisfy { $0.count <= 1_000 })
        XCTAssertTrue(TextSplit.chunks("", limit: 100).isEmpty)
    }

    func testParser() {
        let parsed = NotesParser.parse("**SUMMARY:** Design is done.\nTesting is on Thursday.\nTODO: Write the copy\n- Call Sam\nTODO: write the copy\nTODO: none")
        XCTAssertEqual(parsed.summary, "Design is done. Testing is on Thursday.")
        XCTAssertEqual(parsed.todos, ["Write the copy", "Call Sam"])
    }

    func testGroundingRejectsInventions() {
        let source = Grounding(standup)
        XCTAssertTrue(source.supports("Test the checkout flow with 5 customers"))
        XCTAssertTrue(source.supports("Write final copy for the pricing page"))
        XCTAssertFalse(source.supports("Test the checkout flow with 12 customers"))
        XCTAssertFalse(source.supports("Send the pricing copy to Maria"))
        XCTAssertFalse(source.supports("Book flights and arrange hotel rooms"))
    }

    func testNotesQuota() {
        let defaults = UserDefaults(suiteName: "NotesQuotaTests")!
        defaults.removePersistentDomain(forName: "NotesQuotaTests")
        let q = NotesQuota(defaults: defaults)
        q.record(isPro: true)
        XCTAssertEqual(q.remaining, 3)
        for _ in 0..<3 { q.record(isPro: false) }
        XCTAssertFalse(q.canUse(isPro: false))
        XCTAssertTrue(q.canUse(isPro: true))
        XCTAssertEqual(TranscriptQuota(defaults: defaults).remaining, 3)
    }

    func testNotesText() {
        var r = Recording(title: "Call", fileName: "a.m4a")
        r.summary = "All good."
        r.todos = [TodoItem(text: "Pay", done: true), TodoItem(text: "Ship")]
        XCTAssertEqual(Format.notesText(r), "Call\n\nAll good.\n\n[x] Pay\n[ ] Ship")
    }
}

final class TimedTextTests: XCTestCase {
    private func words(_ list: [(String, Double)]) -> [TimedWord] {
        list.map { TimedWord(text: $0.0, start: $0.1, duration: 0.3) }
    }

    func testLines() {
        let w = words([("Design", 0), ("is", 0.4), ("done.", 0.8), ("Next", 5), ("testing", 5.4), ("later", 12)])
        let lines = TimedText.lines(from: w)
        XCTAssertEqual(lines?.map(\.text), ["Design is done.", "Next testing", "later"])
        XCTAssertEqual(lines?.map(\.start), [0, 5, 12])
        XCTAssertNil(TimedText.lines(from: words([("No", 0), ("times", 0)])))
        XCTAssertNil(TimedText.lines(from: []))
    }

    func testIndexAtTime() {
        let lines = [TranscriptLine(start: 1, text: "a"), TranscriptLine(start: 5, text: "b")]
        XCTAssertNil(TimedText.index(at: 0, in: lines))
        XCTAssertEqual(TimedText.index(at: 4.9, in: lines), 0)
        XCTAssertEqual(TimedText.index(at: 5, in: lines), 1)
        XCTAssertEqual(TimedText.index(at: 99, in: lines), 1)
    }

    func testMerge() {
        let first = words([("a", 0), ("b", 1)])
        XCTAssertEqual(TimedText.merge(first, with: words([("c", 3)])).map(\.text), ["a", "b", "c"])
        XCTAssertEqual(TimedText.merge(first, with: words([("A", 0), ("B", 1), ("c", 3)])).map(\.text), ["A", "B", "c"])
        XCTAssertEqual(TimedText.merge(first, with: []), first)
    }

    func testCaptionKeepsTextWhenRecogniserRestarts() {
        var c = CaptionAssembler()
        c.update("we are testing the checkout flow")
        c.update("we are testing the checkout flow today")
        XCTAssertEqual(c.text, "we are testing the checkout flow today")
        c.update("next")
        c.update("next we ship")
        XCTAssertEqual(c.text, "we are testing the checkout flow today next we ship")
        c.commit()
        XCTAssertEqual(c.current, "")
        for _ in 0..<200 { c.update("many many words here to say"); c.commit() }
        XCTAssertLessThanOrEqual(c.tail.count, 401)
    }

    func testBars() {
        XCTAssertEqual(Format.bars([0, 1, 0, 0.5], count: 2), [1, 0.5])
        XCTAssertEqual(Format.bars([0.5], count: 3), [0.5, 0.5, 0.5])
        XCTAssertEqual(Format.bars([], count: 2).count, 2)
    }
}

@MainActor
final class FolderAndRecorderTests: XCTestCase {
    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("vox-\(UUID().uuidString)")
    }

    /// recordings.json exactly as version 1.0 wrote it.
    func testOldIndexLoads() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        RecordingStore.writeTone(to: dir.appendingPathComponent("rec-1.caf"), seconds: 1, frequency: 440)
        let json = """
        [{"id":"5B2C5E0A-8D0B-4C0E-9A55-0F5B1D1C2A33","title":"Old one","fileName":"rec-1.caf","createdAt":770000000,"duration":1,"transcript":"hello there","imported":false}]
        """
        try Data(json.utf8).write(to: dir.appendingPathComponent("recordings.json"))
        let store = RecordingStore(directory: dir)
        XCTAssertEqual(store.recordings.first?.title, "Old one")
        XCTAssertEqual(store.recordings.first?.spokenText, "hello there")
        XCTAssertNil(store.recordings.first?.lines)
        XCTAssertNil(store.recordings.first?.folderID)
    }

    func testFolders() {
        let dir = tempDir()
        let store = RecordingStore(directory: dir)
        let file = store.newFileURL(ext: "caf")
        RecordingStore.writeTone(to: file, seconds: 1, frequency: 440)
        let r = store.add(fileURL: file, title: "Tone")
        let work = store.addFolder("  Work ")
        XCTAssertEqual(work?.name, "Work")
        XCTAssertNil(store.addFolder("work"))
        XCTAssertNil(store.addFolder("  "))
        store.move(r.id, to: work?.id)

        let reloaded = RecordingStore(directory: dir)
        XCTAssertEqual(reloaded.folders.map(\.name), ["Work"])
        guard let id = reloaded.folders.first?.id else { return XCTFail("no folder") }
        XCTAssertEqual(reloaded.items(in: id).count, 1)
        reloaded.renameFolder(id, to: "WORK")
        XCTAssertEqual(reloaded.folder(id)?.name, "WORK")
        reloaded.deleteFolder(id)

        let last = RecordingStore(directory: dir)
        XCTAssertTrue(last.folders.isEmpty)
        XCTAssertEqual(last.recordings.count, 1)
        XCTAssertNil(last.recordings.first?.folderID)
    }

    /// Record, pause, phone call, go on, save: one file with all the audio.
    func testInterruptedRecordingIsJoined() async throws {
        let store = RecordingStore(directory: tempDir())
        let recorder = VoiceRecorder(mock: true)
        try recorder.start(in: store.workDir, liveText: false)
        try await Task.sleep(nanoseconds: 700_000_000)
        recorder.pause()
        let paused = recorder.elapsed
        XCTAssertGreaterThan(paused, 0.3)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(recorder.elapsed, paused)
        recorder.resume()
        XCTAssertEqual(recorder.phase, .recording)
        try await Task.sleep(nanoseconds: 300_000_000)
        recorder.interruptionBegan()
        XCTAssertEqual(recorder.phase, .paused)
        XCTAssertNotNil(recorder.notice)
        recorder.resume()
        try await Task.sleep(nanoseconds: 500_000_000)
        let files = await recorder.stop(target: store.newFileURL())
        XCTAssertEqual(files.count, 1)
        guard let file = files.first else { return }
        XCTAssertEqual(store.add(fileURL: file).duration, recorder.elapsed, accuracy: 0.3)
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertTrue(RecordingParts.unfinished(in: store.workDir).isEmpty)
        XCTAssertTrue(WaveformReader.levels(of: file).contains { $0 > 0.2 })
    }

    /// The app is closed during a call: the audio so far comes back at the next launch.
    func testUnsavedRecordingIsRecovered() async throws {
        let dir = tempDir()
        let recorder = VoiceRecorder(mock: true)
        try recorder.start(in: RecordingStore(directory: dir).workDir, liveText: false)
        try await Task.sleep(nanoseconds: 700_000_000)
        recorder.interruptionBegan()

        let store = RecordingStore(directory: dir)
        await store.recoverUnfinished()
        XCTAssertEqual(store.recordings.first?.title, "Recovered recording")
        XCTAssertGreaterThan(store.recordings.first?.duration ?? 0, 0.3)
        await store.recoverUnfinished()
        XCTAssertEqual(RecordingStore(directory: dir).recordings.count, 1)
    }

    /// The list couldn't be saved after a recording: the audio file is found again.
    func testFileMissingFromTheListComesBack() async throws {
        let dir = tempDir()
        let store = RecordingStore(directory: dir)
        let file = store.newFileURL(ext: "caf")
        RecordingStore.writeTone(to: file, seconds: 1, frequency: 440)
        try Data("broken".utf8).write(to: store.newFileURL())
        await store.recoverUnfinished()
        XCTAssertEqual(store.recordings.map(\.fileName), [file.lastPathComponent])

        let again = RecordingStore(directory: dir)
        await again.recoverUnfinished()
        XCTAssertEqual(again.recordings.count, 1)
    }

    func testImportOfABrokenFileLeavesNothing() throws {
        let store = RecordingStore(directory: tempDir())
        let broken = tempDir().appendingPathExtension("m4a")
        try Data("broken".utf8).write(to: broken)
        XCTAssertNil(store.importFile(broken))
        XCTAssertTrue(store.recordings.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.dir.path)
        XCTAssertTrue(names.filter { $0.hasPrefix("rec-") }.isEmpty)
    }

    /// Phone locked: recording goes on, and a new part in the middle loses nothing.
    func testRecordingGoesOnInBackground() async throws {
        let store = RecordingStore(directory: tempDir())
        let recorder = VoiceRecorder(mock: true)
        try recorder.start(in: store.workDir, liveText: false)
        try await Task.sleep(nanoseconds: 500_000_000)
        recorder.enteredBackground()
        XCTAssertEqual(recorder.phase, .recording)
        XCTAssertNil(recorder.notice)
        recorder.startNextPart()
        XCTAssertEqual(RecordingParts.unfinished(in: store.workDir).first?.count, 2)
        try await Task.sleep(nanoseconds: 500_000_000)
        recorder.enteredForeground()
        let files = await recorder.stop(target: store.newFileURL())
        XCTAssertEqual(files.count, 1)
        XCTAssertGreaterThan(recorder.elapsed, 0.6)
        guard let file = files.first else { return }
        XCTAssertEqual(store.add(fileURL: file).duration, recorder.elapsed, accuracy: 0.3)
    }

    func testBackgroundModeIsDeclared() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        XCTAssertEqual(modes, ["audio"])
    }

    func testDiscardLeavesNothing() async throws {
        let store = RecordingStore(directory: tempDir())
        let recorder = VoiceRecorder(mock: true)
        try recorder.start(in: store.workDir, liveText: true)
        try await Task.sleep(nanoseconds: 300_000_000)
        recorder.cancel()
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertTrue(RecordingParts.unfinished(in: store.workDir).isEmpty)
    }
}
