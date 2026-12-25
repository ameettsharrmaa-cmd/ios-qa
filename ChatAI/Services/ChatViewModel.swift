import Foundation

/// Drives one conversation: send, stream, stop, regenerate, attach a document. Free-tier gating is done by the view.
@MainActor
final class ChatViewModel: ObservableObject {
    @Published private(set) var thread: ChatThread
    @Published private(set) var isStreaming = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var availability: AIAvailability
    @Published private(set) var completedReplies = 0

    private let store: ChatStore
    private let engine: any ChatEngine
    private(set) var currentTask: Task<Void, Never>?
    private var needsReset = true
    /// The reply that is being written. Anything arriving for another one is too late and ignored.
    private var streamingID: UUID?
    /// The answer that "Regenerate" replaces. It comes back when no new one arrives.
    private var replaced: [ChatMessage] = []
    /// Called once for every answer the user got, also a partly written one.
    var onReply: (@MainActor () -> Void)?

    init(thread: ChatThread, store: ChatStore, engine: any ChatEngine) {
        self.thread = thread
        self.store = store
        self.engine = engine
        self.availability = engine.availability
    }

    var template: AssistantTemplate { AssistantTemplate.find(thread.templateID) }

    var instructions: String {
        InstructionComposer.instructions(for: template,
                                         documentTitle: thread.documentTitle,
                                         documentText: thread.documentText,
                                         documentWasTruncated: thread.documentWasTruncated)
    }

    /// The last question has no answer: it failed, was stopped, or the app was closed too early.
    var needsAnswer: Bool { !isStreaming && thread.messages.last?.role == .user }

    func refreshAvailability() {
        availability = engine.availability
    }

    func send(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !isStreaming else { return }
        let history = thread.messages
        thread.messages.append(ChatMessage(role: .user, text: clean))
        if thread.title.isEmpty { thread.title = ChatThread.autoTitle(from: clean) }
        // Saved before the answer starts, so the question is there even when the app is closed now.
        thread.updated = Date()
        store.save(thread)
        run(prompt: clean, history: history)
    }

    /// Replaces the last reply with a new one for the same prompt.
    func regenerate() {
        guard !isStreaming, let index = thread.messages.lastIndex(where: { $0.role == .user }) else { return }
        let prompt = thread.messages[index].text
        let next: Int = index + 1
        replaced = Array(thread.messages[next...])
        thread.messages.removeSubrange(next..<thread.messages.count)
        needsReset = true
        run(prompt: prompt, history: Array(thread.messages[..<index]))
    }

    func stop() {
        guard isStreaming else { return }
        currentTask?.cancel()
        needsReset = true
    }

    /// The chat is closed: nobody waits for the rest of the answer, so keep and save what is there.
    func leave() {
        guard let id = streamingID else { return }
        currentTask?.cancel()
        needsReset = true
        finish(id, failure: nil)
    }

    func clearError() {
        errorMessage = nil
    }

    @discardableResult
    func attachDocument(title: String, text: String) -> FittedText {
        let fitted = DocumentText.fit(text)
        thread.documentTitle = title
        thread.documentText = fitted.text
        thread.documentWasTruncated = fitted.wasTruncated
        needsReset = true
        store.save(thread)
        return fitted
    }

    func removeDocument() {
        thread.documentTitle = nil
        thread.documentText = nil
        thread.documentWasTruncated = false
        needsReset = true
        store.save(thread)
    }

    /// What the model gets of a long message. Less when a document needs room too.
    func fitPrompt(_ text: String) -> FittedText {
        let limit: Int = thread.hasDocument ? DocumentText.maxCharacters / 2 : DocumentText.maxCharacters
        guard DocumentText.isTooLong(text, limit: limit) else { return FittedText(text: text, wasTruncated: false) }
        return DocumentText.fit(text, limit: limit)
    }

    private func run(prompt fullPrompt: String, history: [ChatMessage]) {
        errorMessage = nil
        if needsReset {
            engine.reset(instructions: instructions, history: history)
            needsReset = false
        }
        let prompt = fitPrompt(fullPrompt).text
        // Numbers and some languages take more room than counted: then half of the text is tried once.
        let canShrink: Bool = thread.hasDocument || DocumentText.isTooLong(prompt, limit: DocumentText.maxCharacters / 2)
        let reply = ChatMessage(role: .assistant, text: "")
        thread.messages.append(reply)
        isStreaming = true
        let stream = engine.stream(prompt: prompt)
        let replyID = reply.id
        streamingID = replyID
        currentTask = Task { [weak self] in
            var failure: String?
            do {
                do {
                    for try await partial in stream {
                        self?.update(replyID, text: partial)
                    }
                } catch ChatEngineError.contextTooLong where canShrink {
                    guard let shorter = self?.shorterStream(prompt: prompt, history: history, for: replyID) else { throw CancellationError() }
                    for try await partial in shorter {
                        self?.update(replyID, text: partial)
                    }
                }
            } catch is CancellationError {
                failure = nil
            } catch ChatEngineError.contextTooLong where canShrink && history.isEmpty {
                failure = ChatEngineError.textTooLongMessage
            } catch let error as ChatEngineError {
                failure = error.friendlyMessage
            } catch {
                failure = ChatEngineError.genericMessage
            }
            self?.finish(replyID, failure: failure)
        }
    }

    /// The same question with half of the document and half of a long message. Nil when nobody waits any more.
    private func shorterStream(prompt: String, history: [ChatMessage], for id: UUID) -> AsyncThrowingStream<String, Error>? {
        guard streamingID == id, currentTask?.isCancelled == false else { return nil }
        let half: Int = DocumentText.maxCharacters / 2
        let document = thread.documentText.map { DocumentText.fit($0, limit: half) }
        engine.reset(instructions: InstructionComposer.instructions(for: template,
                                                                    documentTitle: thread.documentTitle,
                                                                    documentText: document?.text,
                                                                    documentWasTruncated: thread.documentWasTruncated || document?.wasTruncated == true),
                     history: history)
        let short = DocumentText.isTooLong(prompt, limit: half) ? DocumentText.fit(prompt, limit: half).text : prompt
        update(id, text: "")
        return engine.stream(prompt: short)
    }

    private func update(_ id: UUID, text: String) {
        guard streamingID == id else { return }
        guard let i = thread.messages.firstIndex(where: { $0.id == id }) else { return }
        thread.messages[i].text = text
    }

    private func finish(_ id: UUID, failure: String?) {
        guard streamingID == id else { return }
        streamingID = nil
        var answered = false
        if let i = thread.messages.firstIndex(where: { $0.id == id }) {
            let empty = thread.messages[i].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if failure != nil || empty {
                thread.messages.remove(at: i)
                thread.messages.append(contentsOf: replaced)
                needsReset = true
            } else {
                thread.messages[i].date = Date()
                answered = true
            }
        }
        replaced = []
        if let failure {
            errorMessage = failure
            needsReset = true
        }
        isStreaming = false
        currentTask = nil
        thread.updated = Date()
        store.save(thread)
        if answered {
            completedReplies += 1
            onReply?()
        }
    }
}
