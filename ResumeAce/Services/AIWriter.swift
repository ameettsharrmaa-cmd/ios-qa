import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Writing help. Uses Apple's on-device model (Apple Intelligence, iOS 26+) when the device
/// supports it, and falls back to `SmartWriter` everywhere else. Nothing is sent to a server.
@MainActor
final class AIWriter: ObservableObject {

    enum Engine: Equatable { case appleIntelligence, smart }

    @Published private(set) var engine: Engine = .smart

    init() {
        engine = Self.detectEngine()
    }

    var engineLabel: String {
        engine == .appleIntelligence ? "Apple Intelligence (on-device)" : "Smart Rewrite (on-device)"
    }

    private static func detectEngine() -> Engine {
        if ProcessInfo.processInfo.arguments.contains("-forceSmartWriter") { return .smart }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return .appleIntelligence }
        }
        #endif
        return .smart
    }

    private static let rules = """
    You are an expert US resume writer. Rewrite only what the user provides. \
    Never invent employers, numbers, dates, tools or results that are not in the input. \
    Use concise, active, past-tense phrasing unless the role is current. Output plain text only.
    """

    func improveBullet(_ bullet: String, role: String) async -> String {
        let fallback = SmartWriter.improveBullet(bullet)
        let prompt = "Rewrite this resume bullet for a \(role.isEmpty ? "professional" : role) in one line, starting with a strong action verb, no trailing period:\n\(bullet)"
        let text = await generate(prompt, fallback: fallback)
        return SmartWriter.isUsableBullet(text, original: bullet) ? text : fallback
    }

    func summary(for resume: Resume) async -> String {
        let fallback = SmartWriter.summary(for: resume)
        let facts = Self.facts(resume)
        let prompt = "Write a 2–3 sentence professional resume summary in first person without using the word 'I' at the start, based only on these facts:\n\(facts)"
        return await generate(prompt, fallback: fallback)
    }

    func coverLetter(resume: Resume, company: String, role: String, jobDescription: String) async -> String {
        let fallback = SmartWriter.coverLetter(resume: resume, company: company, role: role, jobDescription: jobDescription)
        let prompt = """
        Write a concise, warm cover letter (under 250 words, 3–4 short paragraphs, start with 'Dear Hiring Manager,' \
        and end with 'Sincerely,' and the candidate's name) for the \(role.isEmpty ? "advertised" : role) role at \
        \(company.isEmpty ? "the company" : company). Use only these candidate facts:
        \(Self.facts(resume))
        Job description:
        \(jobDescription.prefix(2500))
        """
        return await generate(prompt, fallback: fallback)
    }

    private func generate(_ prompt: String, fallback: String) async -> String {
        engine = Self.detectEngine() // Apple Intelligence may have become ready since the app opened
        #if canImport(FoundationModels)
        if engine == .appleIntelligence, #available(iOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: Self.rules)
                let response = try await session.respond(to: prompt)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty || SmartWriter.looksLikeRefusal(text) ? fallback : text
            } catch {
                return fallback
            }
        }
        #endif
        return fallback
    }

    static func facts(_ r: Resume) -> String {
        var lines: [String] = []
        lines.append("Name: \(r.fullName)")
        if !r.title.isEmpty { lines.append("Title: \(r.title)") }
        let years = r.yearsOfExperience()
        if years > 0 { lines.append("Years of experience: \(years)+") }
        for e in r.experiences {
            lines.append("Role: \(e.role) at \(e.company) (\(e.start)–\(e.end))")
            for b in e.bullets where !b.isEmpty { lines.append("- \(b)") }
        }
        if !r.skills.isEmpty { lines.append("Skills: \(r.skills.joined(separator: ", "))") }
        for ed in r.education { lines.append("Education: \(ed.degree), \(ed.school) \(ed.year)") }
        return lines.joined(separator: "\n")
    }
}
