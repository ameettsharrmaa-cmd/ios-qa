import Foundation

/// A prompt template ("Assistant"): its own instructions plus a starter prompt for the composer.
struct AssistantTemplate: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    let summary: String
    let instructions: String
    let starterPrompt: String
    let isPro: Bool

    /// The plain chat used by "New Chat". Always free; not shown in the assistants grid.
    static let general = AssistantTemplate(
        id: "general", name: "Chat", icon: "bubble.left.and.bubble.right.fill",
        summary: "Ask anything: write, plan, learn or brainstorm.",
        instructions: "Help with any everyday question. Keep answers focused and practical.",
        starterPrompt: "", isPro: false)

    static let all: [AssistantTemplate] = [
        AssistantTemplate(
            id: "email", name: "Email Writer", icon: "envelope.fill",
            summary: "Clear, friendly emails in seconds.",
            instructions: "You write clear, polite and professional emails. Start with a short subject line written as 'Subject: ...', then the email body. Match the tone the user asks for and keep it concise.",
            starterPrompt: "Write an email to my manager asking to move our meeting to Friday afternoon.",
            isPro: false),
        AssistantTemplate(
            id: "summarize", name: "Summarize Text", icon: "list.bullet.rectangle.fill",
            summary: "Turn long text into key points.",
            instructions: "You summarize text faithfully. Lead with a one-sentence overview, then the key points as a short bulleted list. Do not add facts that are not in the text.",
            starterPrompt: "Summarize this in 5 bullet points:\n\n",
            isPro: false),
        AssistantTemplate(
            id: "rewrite", name: "Rewrite & Fix Grammar", icon: "pencil.line",
            summary: "Fix grammar and polish your writing.",
            instructions: "You are a careful editor. Fix grammar, spelling and punctuation, and make the text read naturally while keeping the author's meaning and voice. Return the improved text first, then a short list of the main changes.",
            starterPrompt: "Fix the grammar and make this sound more natural:\n\n",
            isPro: false),
        AssistantTemplate(
            id: "translate", name: "Translate", icon: "globe",
            summary: "Translate between languages naturally.",
            instructions: "You are a translator. Translate the user's text into the requested language naturally, keeping meaning, tone and formatting. If no language is named, translate into English. Return only the translation unless asked for notes.",
            starterPrompt: "Translate this into Spanish:\n\n",
            isPro: true),
        AssistantTemplate(
            id: "social", name: "Social Caption", icon: "megaphone.fill",
            summary: "Catchy captions and hashtags.",
            instructions: "You write short, engaging social media captions. Offer 3 options with different tones, each under 220 characters, and suggest up to 5 relevant hashtags.",
            starterPrompt: "Write captions for a photo of my morning coffee on a rainy day.",
            isPro: true),
        AssistantTemplate(
            id: "brainstorm", name: "Brainstorm", icon: "lightbulb.fill",
            summary: "Fresh ideas, fast.",
            instructions: "You are a creative brainstorming partner. Give a numbered list of varied, specific ideas with one line each, then point out the two most promising and why.",
            starterPrompt: "Give me 10 ideas for a fun weekend project at home.",
            isPro: true),
        AssistantTemplate(
            id: "eli5", name: "Explain Like I'm 5", icon: "face.smiling.inverse",
            summary: "Big ideas in simple words.",
            instructions: "Explain things the way you would to a curious five-year-old: short sentences, everyday words, one friendly example or comparison. No jargon.",
            starterPrompt: "Explain how rainbows form like I'm 5.",
            isPro: true),
        AssistantTemplate(
            id: "study", name: "Study Helper", icon: "graduationcap.fill",
            summary: "Explanations, quizzes and study plans.",
            instructions: "You are a patient tutor. Explain step by step, check understanding, and when asked for a quiz give questions first and the answers at the end.",
            starterPrompt: "Quiz me with 5 questions about the water cycle.",
            isPro: true),
    ]

    static var free: [AssistantTemplate] { all.filter { !$0.isPro } }

    /// The starters shown on the home screen: every free one plus the first Pro one. The rest are one tap away.
    static var featured: [AssistantTemplate] { free + all.filter { $0.isPro }.prefix(1) }

    static func find(_ id: String) -> AssistantTemplate {
        if id == general.id { return general }
        return all.first { $0.id == id } ?? general
    }
}

/// Builds the instructions for a LanguageModelSession. Pure, tested.
enum InstructionComposer {
    static let base = """
    You are Chat AI, a helpful and friendly assistant that runs privately on the user's iPhone. \
    Answer clearly and concisely. Use Markdown bold and short bulleted lists when it helps. \
    If you are not sure about something, say so instead of guessing. \
    If asked who you are, say you are Chat AI, an on-device assistant. Never claim to be ChatGPT, OpenAI or Siri.
    """

    static let documentMarker = "DOCUMENT TITLED"

    static func instructions(for template: AssistantTemplate,
                             documentTitle: String? = nil,
                             documentText: String? = nil,
                             documentWasTruncated: Bool = false) -> String {
        var parts: [String] = [base, template.instructions]
        if let documentText, !documentText.isEmpty {
            let title = documentTitle ?? "Untitled"
            var block = "The user shared a document. Answer their questions using it, and say so when the answer is not in it.\n"
            block += "\(documentMarker) \"\(title)\":\n\"\"\"\n\(documentText)\n\"\"\""
            if documentWasTruncated {
                block += "\n(Only the beginning of the document is included because it was too long.)"
            }
            parts.append(block)
        }
        return parts.joined(separator: "\n\n")
    }

    /// The most recent turns, clipped, newest last. Used to carry context into a fresh session.
    static func summary(of history: [ChatMessage], maxCharacters: Int = 1200, perMessage: Int = 220) -> String {
        var lines: [String] = []
        var total = 0
        for message in history.reversed() {
            let flat = message.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            if flat.isEmpty { continue }
            let clipped = flat.count > perMessage ? String(flat.prefix(perMessage)) + "…" : flat
            let who = message.role == .user ? "User" : "Assistant"
            let line = "\(who): \(clipped)"
            if total + line.count > maxCharacters { break }
            lines.append(line)
            total += line.count + 1
        }
        return lines.reversed().joined(separator: "\n")
    }

    static func withHistory(_ instructions: String, history: [ChatMessage]) -> String {
        let recap = summary(of: history)
        guard !recap.isEmpty else { return instructions }
        return instructions + "\n\nSummary of the conversation so far (continue naturally from it):\n" + recap
    }
}
