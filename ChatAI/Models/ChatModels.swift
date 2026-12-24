import Foundation

enum ChatRole: String, Codable {
    case user
    case assistant
}

struct ChatMessage: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var role: ChatRole
    var text: String
    var date: Date

    init(id: UUID = UUID(), role: ChatRole, text: String, date: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.date = date
    }
}

/// One saved conversation. Stored as JSON in Application Support.
struct ChatThread: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var templateID: String
    var messages: [ChatMessage]
    var documentTitle: String?
    var documentText: String?
    var documentWasTruncated: Bool
    var created: Date
    var updated: Date

    init(id: UUID = UUID(),
         title: String = "",
         templateID: String = AssistantTemplate.general.id,
         messages: [ChatMessage] = [],
         documentTitle: String? = nil,
         documentText: String? = nil,
         documentWasTruncated: Bool = false,
         created: Date = Date(),
         updated: Date = Date()) {
        self.id = id
        self.title = title
        self.templateID = templateID
        self.messages = messages
        self.documentTitle = documentTitle
        self.documentText = documentText
        self.documentWasTruncated = documentWasTruncated
        self.created = created
        self.updated = updated
    }

    var displayTitle: String { title.isEmpty ? "New Chat" : title }

    var hasDocument: Bool { !(documentText ?? "").isEmpty }

    var preview: String {
        guard let last = messages.last else { return "No messages yet" }
        var flat = last.text.replacingOccurrences(of: "\n", with: " ")
        for mark in ["**", "__", "`", "### ", "## ", "# "] { flat = flat.replacingOccurrences(of: mark, with: "") }
        return String(flat.prefix(120))
    }

    /// A short title from the first line of the first message. Pure, tested.
    static func autoTitle(from text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        let firstLine = lines.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        let words = firstLine.split(separator: " ").map(String.init)
        let collapsed = words.joined(separator: " ")
        if collapsed.isEmpty { return "New Chat" }
        if collapsed.count <= 40 { return collapsed }
        let cut = String(collapsed.prefix(40))
        if let space = cut.lastIndex(of: " ") {
            let kept: Int = cut.distance(from: cut.startIndex, to: space)
            if kept > 20 { return String(cut[..<space]) + "…" }
        }
        return cut + "…"
    }
}
