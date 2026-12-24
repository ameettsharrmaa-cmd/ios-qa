import XCTest
import UIKit
import PDFKit
@testable import ChatAI

private func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("chatai-\(UUID().uuidString)", isDirectory: true)
}

final class DailyLimiterTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "chatai-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    // 2023-11-14 22:13:20 UTC and two hours later, 2023-11-15 00:13:20 UTC.
    private let evening = Date(timeIntervalSince1970: 1_700_000_000)
    private let afterMidnight = Date(timeIntervalSince1970: 1_700_007_200)

    func testCountsDownAndBlocksAtLimit() {
        let limiter = DailyLimiter(defaults: freshDefaults(), calendar: calendar("UTC"))
        XCTAssertEqual(limiter.remaining(now: evening), 10)
        for _ in 0..<9 { limiter.record(isPro: false, now: evening) }
        XCTAssertEqual(limiter.remaining(now: evening), 1)
        XCTAssertTrue(limiter.canSend(isPro: false, now: evening))
        limiter.record(isPro: false, now: evening)
        XCTAssertEqual(limiter.remaining(now: evening), 0)
        XCTAssertFalse(limiter.canSend(isPro: false, now: evening))
        XCTAssertTrue(limiter.canSend(isPro: true, now: evening), "Pro is unlimited")
        limiter.record(isPro: false, now: evening)
        XCTAssertEqual(limiter.remaining(now: evening), 0, "Never negative")
    }

    func testResetsAtLocalMidnight() {
        let limiter = DailyLimiter(defaults: freshDefaults(), calendar: calendar("UTC"))
        for _ in 0..<10 { limiter.record(isPro: false, now: evening) }
        XCTAssertFalse(limiter.canSend(isPro: false, now: evening))
        XCTAssertEqual(limiter.used(now: afterMidnight), 0)
        XCTAssertTrue(limiter.canSend(isPro: false, now: afterMidnight))
        limiter.record(isPro: false, now: afterMidnight)
        XCTAssertEqual(limiter.remaining(now: afterMidnight), 9)
    }

    func testMidnightFollowsTheLocalTimeZone() {
        // In India (UTC+5:30) both moments fall on 15 Nov, so the count carries over.
        let limiter = DailyLimiter(defaults: freshDefaults(), calendar: calendar("Asia/Kolkata"))
        for _ in 0..<4 { limiter.record(isPro: false, now: evening) }
        XCTAssertEqual(limiter.used(now: afterMidnight), 4)
    }

    func testProMessagesAreNotCountedAndResetClears() {
        let limiter = DailyLimiter(defaults: freshDefaults(), calendar: calendar("UTC"))
        limiter.record(isPro: true, now: evening)
        XCTAssertEqual(limiter.used(now: evening), 0)
        limiter.record(isPro: false, now: evening)
        XCTAssertEqual(limiter.used(now: evening), 1)
        limiter.reset()
        XCTAssertEqual(limiter.used(now: evening), 0)
    }
}

@MainActor
final class ChatStoreTests: XCTestCase {

    func testSavePersistsAndReloads() {
        let dir = tempDir()
        let store = ChatStore(directory: dir, arguments: [])
        let thread = ChatThread(title: "Trip", messages: [ChatMessage(role: .user, text: "Lisbon ideas")])
        store.save(thread)
        store.save(ChatThread(title: "Empty"))
        XCTAssertEqual(store.threads.count, 1, "Empty chats are not saved")

        let reopened = ChatStore(directory: dir, arguments: [])
        XCTAssertEqual(reopened.threads.count, 1)
        XCTAssertEqual(reopened.threads.first?.id, thread.id)
        XCTAssertEqual(reopened.threads.first?.messages.first?.text, "Lisbon ideas")
    }

    func testSortRenameDelete() {
        let store = ChatStore(directory: tempDir(), arguments: [])
        let old = ChatThread(title: "Old", messages: [ChatMessage(role: .user, text: "a")], updated: Date(timeIntervalSince1970: 100))
        let new = ChatThread(title: "New", messages: [ChatMessage(role: .user, text: "b")], updated: Date(timeIntervalSince1970: 200))
        store.save(old)
        store.save(new)
        XCTAssertEqual(store.threads.map(\.title), ["New", "Old"])

        store.rename(old.id, to: "  Renamed  ")
        XCTAssertEqual(store.thread(old.id)?.title, "Renamed")
        store.rename(old.id, to: "   ")
        XCTAssertEqual(store.thread(old.id)?.title, "Renamed", "Blank names are ignored")

        store.delete(new.id)
        XCTAssertEqual(store.threads.map(\.id), [old.id])
        XCTAssertEqual(ChatStore(directory: store.fileURL.deletingLastPathComponent(), arguments: []).threads.count, 1)
    }

    func testSearchMatchesTitleAndMessages() {
        let a = ChatThread(title: "Weekend trip", messages: [ChatMessage(role: .user, text: "Train to Porto")])
        let b = ChatThread(title: "Email", messages: [ChatMessage(role: .assistant, text: "Subject: Kitchen tap")])
        let all = [a, b]
        XCTAssertEqual(ChatStore.filter(all, query: "").count, 2)
        XCTAssertEqual(ChatStore.filter(all, query: "WEEKEND").map(\.id), [a.id])
        XCTAssertEqual(ChatStore.filter(all, query: "kitchen").map(\.id), [b.id])
        XCTAssertTrue(ChatStore.filter(all, query: "zebra").isEmpty)
    }

    func testDraftsAreNotPersistedAndFitDocuments() {
        let store = ChatStore(directory: tempDir(), arguments: [])
        let long = String(repeating: "word ", count: 3000)
        let id = store.makeDraft(templateID: "summarize", documentTitle: "Notes", documentText: long)
        XCTAssertNil(store.thread(id))
        let draft = store.draft(id)
        XCTAssertEqual(draft?.templateID, "summarize")
        XCTAssertEqual(draft?.documentWasTruncated, true)
        XCTAssertLessThanOrEqual(draft?.documentText?.count ?? 0, DocumentText.maxCharacters)
    }

    func testDamagedFileIsKeptAside() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: dir.appendingPathComponent("chats.json"))
        let store = ChatStore(directory: dir, arguments: [])
        XCTAssertTrue(store.threads.isEmpty)
        store.save(ChatThread(title: "New", messages: [ChatMessage(role: .user, text: "a")]))
        XCTAssertEqual(ChatStore(directory: dir, arguments: []).threads.count, 1)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names.filter { $0.hasPrefix("chats-unreadable") }.count, 1)
    }

    func testSampleAndResetArguments() {
        let dir = tempDir()
        let seeded = ChatStore(directory: dir, arguments: ["-sampleData"])
        XCTAssertEqual(seeded.threads.count, 3)
        let reset = ChatStore(directory: dir, arguments: ["-resetData"])
        XCTAssertTrue(reset.threads.isEmpty)
    }

    func testAutoTitle() {
        XCTAssertEqual(ChatThread.autoTitle(from: "  Plan a trip\nwith details"), "Plan a trip")
        XCTAssertEqual(ChatThread.autoTitle(from: "   "), "New Chat")
        let long = ChatThread.autoTitle(from: "Write a very long message about planning a summer vacation in Portugal")
        XCTAssertTrue(long.hasSuffix("…"))
        XCTAssertLessThanOrEqual(long.count, 41)
    }
}

final class TemplateTests: XCTestCase {

    func testEightAssistantsThreeFree() {
        XCTAssertEqual(AssistantTemplate.all.count, 8)
        XCTAssertEqual(Set(AssistantTemplate.all.map(\.id)).count, 8, "IDs are unique")
        XCTAssertEqual(AssistantTemplate.free.map(\.id), ["email", "summarize", "rewrite"])
        XCTAssertEqual(AssistantTemplate.all.map(\.name), [
            "Email Writer", "Summarize Text", "Rewrite & Fix Grammar", "Translate",
            "Social Caption", "Brainstorm", "Explain Like I'm 5", "Study Helper",
        ])
        for template in AssistantTemplate.all {
            XCTAssertFalse(template.starterPrompt.isEmpty, template.id)
            XCTAssertFalse(template.instructions.isEmpty, template.id)
        }
        XCTAssertFalse(AssistantTemplate.general.isPro)
    }

    func testFeaturedStartersAreEveryFreeOnePlusOnePro() {
        XCTAssertEqual(AssistantTemplate.featured.map(\.id), ["email", "summarize", "rewrite", "translate"])
        XCTAssertEqual(AssistantTemplate.featured.filter(\.isPro).count, 1)
    }

    func testFindFallsBackToGeneral() {
        XCTAssertEqual(AssistantTemplate.find("translate").name, "Translate")
        XCTAssertEqual(AssistantTemplate.find("general").id, "general")
        XCTAssertEqual(AssistantTemplate.find("missing").id, "general")
    }

    func testInstructionsComposeBaseTemplateAndDocument() {
        let study = AssistantTemplate.find("study")
        let plain = InstructionComposer.instructions(for: study)
        XCTAssertTrue(plain.hasPrefix(InstructionComposer.base))
        XCTAssertTrue(plain.contains(study.instructions))
        XCTAssertFalse(plain.contains(InstructionComposer.documentMarker))

        let withDoc = InstructionComposer.instructions(for: study, documentTitle: "Bio notes",
                                                       documentText: "Cells divide by mitosis.", documentWasTruncated: true)
        XCTAssertTrue(withDoc.contains("\(InstructionComposer.documentMarker) \"Bio notes\""))
        XCTAssertTrue(withDoc.contains("Cells divide by mitosis."))
        XCTAssertTrue(withDoc.contains("too long"))
    }

    func testIdentityRulesForAppReview() {
        XCTAssertTrue(InstructionComposer.base.contains("Never claim to be ChatGPT, OpenAI or Siri"))
        for template in AssistantTemplate.all + [AssistantTemplate.general] {
            XCTAssertFalse(template.name.contains("ChatGPT"))
            XCTAssertFalse(template.name.contains("Siri"))
        }
    }

    func testHistorySummaryKeepsRecentTurnsWithinBudget() {
        XCTAssertEqual(InstructionComposer.summary(of: []), "")
        let history = (0..<40).map { i in
            ChatMessage(role: i % 2 == 0 ? .user : .assistant, text: "Message \(i) " + String(repeating: "x", count: 300))
        }
        let summary = InstructionComposer.summary(of: history)
        XCTAssertLessThanOrEqual(summary.count, 1200)
        XCTAssertTrue(summary.contains("Message 39"), "Newest turn is kept")
        XCTAssertFalse(summary.contains("Message 0 "), "Oldest turns are dropped")
        XCTAssertTrue(summary.hasSuffix("…"))
        XCTAssertTrue(InstructionComposer.withHistory("BASE", history: history).hasPrefix("BASE\n\nSummary"))
        XCTAssertEqual(InstructionComposer.withHistory("BASE", history: []), "BASE")
    }
}

final class DocumentTextTests: XCTestCase {

    func testShortTextIsUnchangedButNormalized() {
        let fitted = DocumentText.fit("  Hello\r\n\r\n\r\n\r\nWorld  ")
        XCTAssertEqual(fitted.text, "Hello\n\nWorld")
        XCTAssertFalse(fitted.wasTruncated)
    }

    func testLongTextIsTruncatedAtAWordBoundary() {
        let raw = String(repeating: "alpha beta ", count: 2000)
        let fitted = DocumentText.fit(raw, limit: 500)
        XCTAssertTrue(fitted.wasTruncated)
        XCTAssertLessThanOrEqual(fitted.text.count, 500)
        XCTAssertTrue(fitted.text.hasSuffix("…"))
        let body = String(fitted.text.dropLast())
        XCTAssertTrue(body.hasSuffix("alpha") || body.hasSuffix("beta"), "No half words: \(body.suffix(12))")
    }

    func testDefaultLimit() {
        let fitted = DocumentText.fit(String(repeating: "z", count: 9000))
        XCTAssertEqual(fitted.text.count, DocumentText.maxCharacters)
        XCTAssertTrue(fitted.wasTruncated)
    }

    /// A Chinese character takes about as much room in the model as four Latin letters.
    func testAsianTextIsCutEarlier() {
        let chinese = String(repeating: "文", count: 5000)
        let fitted = DocumentText.fit(chinese)
        XCTAssertTrue(fitted.wasTruncated)
        XCTAssertLessThanOrEqual(fitted.text.count, DocumentText.maxCharacters / 4 + 1)
        XCTAssertFalse(DocumentText.isTooLong(String(repeating: "é", count: DocumentText.maxCharacters)))
        XCTAssertTrue(DocumentText.isTooLong(String(repeating: "é", count: DocumentText.maxCharacters + 1)))
    }

    func testExtractsUTF16Text() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("windows.txt")
        try "Größe: 5 €".write(to: url, atomically: true, encoding: .utf16)
        XCTAssertEqual(DocumentText.extract(from: url), "Größe: 5 €")
    }

    func testExtractsPlainText() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("notes.txt")
        try "Meeting notes: launch on Monday.".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(DocumentText.extract(from: url), "Meeting notes: launch on Monday.")
    }

    func testExtractsPDFText() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("report.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { ctx in
            ctx.beginPage()
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 24)]
            ("Quarterly revenue grew" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: attributes)
        }
        try data.write(to: url)
        let text = try XCTUnwrap(DocumentText.extract(from: url))
        XCTAssertTrue(text.contains("Quarterly"), "PDF text: \(text)")
    }
}

final class DictationTests: XCTestCase {

    func testWordsAreAddedToTypedText() {
        XCTAssertEqual(DictationText.join("Summarize this:\n\n", "hello"), "Summarize this:\n\nhello")
        XCTAssertEqual(DictationText.join("Buy milk", "and bread"), "Buy milk and bread")
        XCTAssertEqual(DictationText.join("", "hello"), "hello")
    }

    func testTextIsKeptWhenTheRecogniserRestarts() {
        var words = DictationText()
        words.update("write a message to")
        words.update("write a message to my landlord")
        words.update("write a message to my landlady")
        XCTAssertEqual(words.text, "write a message to my landlady")
        words.update("about")
        words.update("about the tap")
        XCTAssertEqual(words.text, "write a message to my landlady about the tap")
    }
}

final class MarkdownTests: XCTestCase {

    func testHeadingsAndBullets() {
        XCTAssertEqual(MarkdownRenderer.preprocess("## Plan\n- one\n* two\nplain"), "**Plan**\n• one\n• two\nplain")
    }

    func testInlineMarkdownIsRendered() {
        let rendered = MarkdownRenderer.attributed("**Hi** there\nline two")
        XCTAssertEqual(String(rendered.characters), "Hi there\nline two")
    }

    func testSpeakerStripsMarkers() {
        XCTAssertEqual(Speaker.plainText("**Bold** and `code`\n- item"), "Bold and code\nitem")
    }
}

@MainActor
final class MockEngineFlowTests: XCTestCase {

    private func makeModel(_ engine: MockEngine, thread: ChatThread = ChatThread()) -> (ChatViewModel, ChatStore) {
        let store = ChatStore(directory: tempDir(), arguments: [])
        return (ChatViewModel(thread: thread, store: store, engine: engine), store)
    }

    func testSendStreamsReplyAndSaves() async {
        let engine = MockEngine()
        let (model, store) = makeModel(engine)
        model.send("Plan a trip to Lisbon")
        XCTAssertTrue(model.isStreaming)
        let task = model.currentTask
        await task?.value

        XCTAssertFalse(model.isStreaming)
        XCTAssertEqual(model.thread.messages.map(\.role), [.user, .assistant])
        XCTAssertEqual(model.thread.messages[1].text, MockEngine.reply(to: "Plan a trip to Lisbon", hasDocument: false))
        XCTAssertEqual(model.thread.title, "Plan a trip to Lisbon")
        XCTAssertEqual(store.threads.count, 1)
        XCTAssertEqual(engine.resetCount, 1)
        XCTAssertTrue(engine.lastInstructions.contains(InstructionComposer.base))
        XCTAssertEqual(model.completedReplies, 1)

        model.send("And what to eat?")
        let second = model.currentTask
        await second?.value
        XCTAssertEqual(model.thread.messages.count, 4)
        XCTAssertEqual(engine.resetCount, 1, "The session is reused between turns")
    }

    func testRegenerateReplacesLastReply() async {
        let engine = MockEngine()
        let (model, _) = makeModel(engine)
        model.send("Explain tides")
        let first = model.currentTask
        await first?.value
        model.regenerate()
        let second = model.currentTask
        await second?.value
        XCTAssertEqual(model.thread.messages.count, 2)
        XCTAssertEqual(engine.prompts, ["Explain tides", "Explain tides"])
        XCTAssertEqual(engine.resetCount, 2, "Regenerate starts a fresh session")
    }

    func testDocumentGoesIntoInstructions() async {
        let engine = MockEngine()
        let (model, _) = makeModel(engine)
        model.attachDocument(title: "Report", text: "Revenue grew 12 percent this quarter.")
        model.send("What changed?")
        let task = model.currentTask
        await task?.value
        XCTAssertTrue(engine.lastInstructions.contains("Revenue grew 12 percent"))
        XCTAssertTrue(model.thread.messages.last?.text.hasPrefix("Based on your document") ?? false)
    }

    func testTemplateInstructionsAreUsed() async {
        let engine = MockEngine()
        let (model, _) = makeModel(engine, thread: ChatThread(templateID: "translate"))
        model.send("Hola")
        let task = model.currentTask
        await task?.value
        XCTAssertTrue(engine.lastInstructions.contains(AssistantTemplate.find("translate").instructions))
    }

    func testFailureShowsFriendlyErrorAndDropsReply() async {
        let engine = MockEngine(failure: .contextTooLong)
        let (model, _) = makeModel(engine)
        model.send("Hello")
        let task = model.currentTask
        await task?.value
        XCTAssertEqual(model.thread.messages.map(\.role), [.user])
        XCTAssertEqual(model.errorMessage, ChatEngineError.contextTooLong.friendlyMessage)

        engine.failure = nil
        model.regenerate()
        let retry = model.currentTask
        await retry?.value
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.thread.messages.count, 2)
    }

    func testStopKeepsPartialReply() async throws {
        let engine = MockEngine(wordDelay: 0.05)
        let (model, _) = makeModel(engine)
        model.send("Tell me a story")
        let task = model.currentTask
        try await Task.sleep(nanoseconds: 150_000_000)
        model.stop()
        await task?.value
        XCTAssertFalse(model.isStreaming)
        let full = MockEngine.reply(to: "Tell me a story", hasDocument: false)
        if model.thread.messages.count == 2 {
            XCTAssertLessThan(model.thread.messages[1].text.count, full.count)
        } else {
            XCTAssertEqual(model.thread.messages.count, 1)
        }
    }

    func testQuestionIsSavedBeforeTheAnswer() {
        let (model, store) = makeModel(MockEngine(wordDelay: 0.05))
        model.send("Tell me a story")
        XCTAssertEqual(store.threads.first?.messages.map(\.text), ["Tell me a story"])
        model.leave()
    }

    func testLeavingTheChatKeepsThePartialAnswer() async throws {
        let (model, store) = makeModel(MockEngine(wordDelay: 0.05))
        var counted = 0
        model.onReply = { counted += 1 }
        model.send("Tell me a story")
        let task = model.currentTask
        for _ in 0..<100 where model.thread.messages.last?.text.isEmpty == true {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        model.leave()
        XCTAssertFalse(model.isStreaming)
        await task?.value
        XCTAssertEqual(store.threads.first?.messages.count, 2)
        XCTAssertFalse(store.threads.first?.messages.last?.text.isEmpty ?? true)
        XCTAssertEqual(counted, 1, "Finished once, not again by the cancelled task")
    }

    func testFailedRegenerateKeepsTheOldAnswerAndIsNotCounted() async {
        let engine = MockEngine()
        let (model, _) = makeModel(engine)
        var counted = 0
        model.onReply = { counted += 1 }
        model.send("Explain tides")
        let first = model.currentTask
        await first?.value
        let answer = model.thread.messages.last
        engine.failure = .guardrail
        model.regenerate()
        let second = model.currentTask
        await second?.value
        XCTAssertEqual(model.thread.messages.last, answer)
        XCTAssertEqual(model.errorMessage, ChatEngineError.guardrail.friendlyMessage)
        XCTAssertEqual(counted, 1)
    }

    func testLongMessageIsShortenedForTheModelOnly() async {
        let engine = MockEngine()
        let (model, _) = makeModel(engine)
        let long = String(repeating: "word ", count: 3000).trimmingCharacters(in: .whitespaces)
        model.send(long)
        let task = model.currentTask
        await task?.value
        XCTAssertEqual(model.thread.messages.first?.text, long)
        XCTAssertLessThanOrEqual(engine.prompts.first?.count ?? .max, DocumentText.maxCharacters)
    }

    func testTooLongIsTriedOnceWithHalfTheText() async {
        let engine = MockEngine(failure: .contextTooLong)
        let (model, _) = makeModel(engine)
        model.attachDocument(title: "Report", text: String(repeating: "12 ", count: 3000))
        model.send("What changed?")
        let task = model.currentTask
        await task?.value
        XCTAssertEqual(engine.prompts.count, 2)
        XCTAssertLessThan(engine.lastInstructions.count, DocumentText.maxCharacters / 2 + 1500)
        XCTAssertEqual(model.errorMessage, ChatEngineError.textTooLongMessage)
        XCTAssertTrue(model.needsAnswer)
    }

    func testUnavailableMockReportsReason() {
        let engine = MockEngine(availability: MockEngine.launchAvailability(["-mockUnavailable"]))
        let (model, _) = makeModel(engine)
        XCTAssertEqual(model.availability, .appleIntelligenceNotEnabled)
        XCTAssertFalse(model.availability.isAvailable)
        XCTAssertEqual(AIAvailability.deviceNotEligible.message, "Needs an iPhone with Apple Intelligence: iPhone 15 Pro or newer.")
        XCTAssertTrue(AIAvailability.appleIntelligenceNotEnabled.message.contains("Apple Intelligence & Siri"))
    }
}
