import Foundation
import UIKit

/// Conversations saved as one JSON file in Application Support/ChatAI. Everything stays on-device.
@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var threads: [ChatThread] = []
    /// New chats that have no messages yet. Not saved to disk.
    private var drafts: [UUID: ChatThread] = [:]
    let fileURL: URL
    /// The last save failed, for example because the iPhone is full. Shown as an alert.
    @Published var saveFailed = false
    /// Chats are only in memory until the next save works.
    private var unsaved = false
    private var toldAboutSaving = false
    /// The file is there but can't be read yet (the iPhone is locked). It must not be written over.
    private var unread = false

    init(directory: URL? = nil, arguments: [String] = ProcessInfo.processInfo.arguments) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ChatAI", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("chats.json")
        if arguments.contains("-resetData") { try? FileManager.default.removeItem(at: fileURL) }
        load()
        if arguments.contains("-sampleData") && threads.isEmpty { seedSamples() }
    }

    func load() {
        unread = false
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            threads = []
            return
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            unread = true
            return
        }
        guard let decoded = try? JSONDecoder().decode([ChatThread].self, from: data) else {
            // Keep a copy of the damaged file: the next save replaces it. The size in the name avoids a copy per launch.
            let aside = fileURL.deletingLastPathComponent().appendingPathComponent("chats-unreadable-\(data.count).json")
            try? FileManager.default.copyItem(at: fileURL, to: aside)
            threads = []
            return
        }
        threads = decoded.sorted { $0.updated > $1.updated }
    }

    /// The app is in front again: read or write what was not possible while the iPhone was locked.
    func catchUp() {
        if unread {
            let new = threads
            load()
            guard !unread else { return }
            for thread in new { save(thread) }
        } else if unsaved {
            persist()
        }
    }

    func thread(_ id: UUID) -> ChatThread? {
        threads.first { $0.id == id }
    }

    func draft(_ id: UUID) -> ChatThread? {
        drafts[id]
    }

    /// Creates an unsaved chat for a template, optionally carrying a document (trimmed to fit).
    func makeDraft(templateID: String, documentTitle: String? = nil, documentText: String? = nil) -> UUID {
        var thread = ChatThread(templateID: templateID)
        if let documentText {
            let fitted = DocumentText.fit(documentText)
            thread.documentTitle = documentTitle ?? "Document"
            thread.documentText = fitted.text
            thread.documentWasTruncated = fitted.wasTruncated
        }
        drafts[thread.id] = thread
        return thread.id
    }

    /// Inserts or replaces a conversation. Empty chats are not saved.
    func save(_ thread: ChatThread) {
        guard !thread.messages.isEmpty else { return }
        drafts[thread.id] = nil
        if let i = threads.firstIndex(where: { $0.id == thread.id }) {
            threads[i] = thread
        } else {
            threads.append(thread)
        }
        threads.sort { $0.updated > $1.updated }
        persist()
    }

    func rename(_ id: UUID, to title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = threads.firstIndex(where: { $0.id == id }) else { return }
        threads[i].title = String(clean.prefix(80))
        persist()
    }

    func delete(_ id: UUID) {
        threads.removeAll { $0.id == id }
        persist()
    }

    /// Matches the title or any message text, case-insensitively. Pure, tested.
    nonisolated static func filter(_ threads: [ChatThread], query: String) -> [ChatThread] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return threads }
        return threads.filter { thread in
            thread.title.localizedCaseInsensitiveContains(q)
                || thread.messages.contains { $0.text.localizedCaseInsensitiveContains(q) }
        }
    }

    private func persist() {
        guard !unread else { return }
        do {
            let data = try JSONEncoder().encode(threads)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            unsaved = false
            toldAboutSaving = false
        } catch {
            // Keep the in-memory copy; the next save tries again. On a locked iPhone writing never works.
            unsaved = true
            if !toldAboutSaving && UIApplication.shared.isProtectedDataAvailable {
                toldAboutSaving = true
                saveFailed = true
            }
        }
    }

    /// Demo conversations for first-run QA and screenshots.
    private func seedSamples() {
        let now = Date()
        let trip = ChatThread(
            title: "Weekend trip ideas", templateID: "brainstorm",
            messages: [
                ChatMessage(role: .user, text: "Give me ideas for a relaxed weekend trip by train."),
                ChatMessage(role: .assistant, text: "**Here are a few easy options:**\n\n• A lakeside town with a walking trail\n• A historic city center with a food market\n• A coastal village for sunsets and seafood\n\nPick one and I can sketch a two-day plan."),
            ],
            created: now.addingTimeInterval(-3600), updated: now.addingTimeInterval(-3600))
        let landlord = ChatThread(
            title: "Email to landlord", templateID: "email",
            messages: [
                ChatMessage(role: .user, text: "Write a polite email asking my landlord to fix the kitchen tap."),
                ChatMessage(role: .assistant, text: "Subject: Kitchen tap repair\n\nHi Sam,\n\nThe kitchen tap has started leaking steadily. Could you arrange a repair this week? I'm home most evenings.\n\nThank you,\nAlex"),
            ],
            created: now.addingTimeInterval(-86_400), updated: now.addingTimeInterval(-86_400))
        let science = ChatThread(
            title: "How photosynthesis works", templateID: "study",
            messages: [
                ChatMessage(role: .user, text: "Explain photosynthesis in three steps."),
                ChatMessage(role: .assistant, text: "1. **Light is captured** by chlorophyll in the leaves.\n2. **Water is split**, releasing oxygen.\n3. **Sugar is made** from carbon dioxide using that energy."),
            ],
            created: now.addingTimeInterval(-259_200), updated: now.addingTimeInterval(-259_200))
        threads = [trip, landlord, science]
        persist()
    }
}
