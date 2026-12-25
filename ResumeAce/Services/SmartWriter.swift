import Foundation

/// Rule-based writing help that works on every iPhone, offline. Pure and unit-tested.
/// It never invents facts (numbers, employers, results) — it only rephrases what the user wrote.
enum SmartWriter {

    /// Weak openings → strong action verbs.
    static let weakOpenings: [(String, String)] = [
        ("was responsible for", "Led"),
        ("responsible for", "Led"),
        ("in charge of", "Managed"),
        ("worked on", "Delivered"),
        ("worked with", "Partnered with"),
        ("helped with", "Supported"),
        ("helped to", "Helped"),
        ("helped", "Helped"),
        ("tasked with", "Drove"),
        ("did", "Completed"),
        ("made", "Built"),
        ("handled", "Managed"),
        ("involved in", "Contributed to"),
        ("participated in", "Contributed to"),
    ]

    /// The model sometimes answers "I'm sorry, but I can't…" as if that were the text.
    static func looksLikeRefusal(_ text: String) -> Bool {
        let start = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        return ["i'm sorry", "i am sorry", "sorry,", "i can't", "i cannot", "i'm unable", "i am unable", "i apologize", "as an ai"]
            .contains { start.hasPrefix($0) }
    }

    /// One line of a sensible length.
    static func isUsableBullet(_ text: String, original: String) -> Bool {
        !text.contains(where: \.isNewline) && text.count <= max(300, original.count * 2)
    }

    static func improveBullet(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return raw }
        // Drop leading bullet characters and first-person openers.
        while let first = text.first, "-•*·".contains(first) { text.removeFirst(); text = text.trimmingCharacters(in: .whitespaces) }
        for opener in ["I ", "i ", "We ", "we "] where text.hasPrefix(opener) {
            text.removeFirst(opener.count)
        }
        let lower = text.lowercased()
        for (weak, strong) in weakOpenings where lower.hasPrefix(weak + " ") || lower == weak {
            let rest = String(text.dropFirst(weak.count)).trimmingCharacters(in: .whitespaces)
            if weak == "made", rest.lowercased().hasPrefix("sure") { break } // "made sure" is not "built sure"
            // "responsible for redesigning X" → "Redesigned X" (not "Led redesigning X").
            if let past = pastTensePhrase(rest) {
                text = past
            } else {
                text = rest.isEmpty ? strong : strong + " " + rest
            }
            break
        }
        // Resume bullets: capitalised, no trailing period, single spaces.
        text = text.replacingOccurrences(of: "  ", with: " ")
        if let first = text.first { text = first.uppercased() + text.dropFirst() }
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// "hiring and training staff" → "hired and trained staff". Nil when the phrase doesn't start with a verb
    /// that has an object: "training", "marketing campaigns", "planning and budgets".
    static func pastTensePhrase(_ phrase: String) -> String? {
        var words = phrase.components(separatedBy: " ")
        guard words.count > 1, let first = pastTense(ofGerund: words[0]) else { return nil }
        words[0] = first
        if words[1].lowercased() == "and" {
            guard words.count > 3, let second = pastTense(ofGerund: words[2]) else { return nil }
            words[2] = second
        }
        return words.joined(separator: " ")
    }

    /// Words with -ing that are usually things, not actions.
    static let ingNouns: Set<String> = [
        "spring", "string", "during", "nothing", "anything", "something", "everything", "morning", "evening",
        "ceiling", "clothing", "wedding", "marketing", "engineering", "accounting", "advertising", "housing",
        "banking", "catering", "staffing", "pricing", "billing", "lighting", "plumbing", "nursing", "farming",
        "bookkeeping", "networking", "branding", "purchasing", "manufacturing",
    ]

    static let irregularPast: [String: String] = [
        "leading": "led", "running": "ran", "building": "built", "making": "made", "writing": "wrote",
        "driving": "drove", "overseeing": "oversaw", "setting": "set", "getting": "got", "teaching": "taught",
        "selling": "sold", "bringing": "brought", "buying": "bought", "thinking": "thought", "spending": "spent",
        "sending": "sent", "holding": "held", "keeping": "kept", "meeting": "met", "winning": "won",
        "seeing": "saw", "giving": "gave", "taking": "took", "growing": "grew", "speaking": "spoke",
        "finding": "found", "founding": "founded", "beginning": "began", "breaking": "broke", "catching": "caught", "choosing": "chose",
        "coming": "came", "cutting": "cut", "dealing": "dealt", "drawing": "drew", "eating": "ate",
        "feeding": "fed", "feeling": "felt", "fighting": "fought", "flying": "flew",
        "hearing": "heard", "hitting": "hit", "knowing": "knew", "laying": "laid", "leaving": "left", "lending": "lent",
        "letting": "let", "losing": "lost", "paying": "paid", "putting": "put", "reading": "read", "riding": "rode",
        "rising": "rose", "saying": "said", "seeking": "sought", "shooting": "shot", "showing": "showed", "shutting": "shut",
        "singing": "sang", "sitting": "sat", "sleeping": "slept", "splitting": "split", "spreading": "spread",
        "standing": "stood", "sweeping": "swept", "swimming": "swam", "telling": "told", "throwing": "threw",
        "understanding": "understood", "wearing": "wore", "broadcasting": "broadcast", "forecasting": "forecast",
        "troubleshooting": "troubleshot",
    ]

    /// "redesigning" → "redesigned", "planning" → "planned", "leading" → "led". Nil if not a gerund.
    static func pastTense(ofGerund word: String) -> String? {
        let w = word.lowercased()
        guard w.count > 5, w.hasSuffix("ing"), w.allSatisfy(\.isLetter) else { return nil }
        if ingNouns.contains(w) { return nil }
        if let irregular = irregularPast[w] { return irregular }
        // "rebuilding" → "rebuilt", "undertaking" → "undertook"
        for prefix in ["re", "over", "under", "out", "up", "with"] where w.hasPrefix(prefix) {
            if let irregular = irregularPast[String(w.dropFirst(prefix.count))] { return prefix + irregular }
        }
        var stem = String(w.dropLast(3))
        // "shipping" → "shipp" → "shipped" is right, but "creating" → "creat" needs no extra "e".
        if stem.hasSuffix("e") { stem.removeLast() }
        // "identifying" → "identified", but "deploying" → "deployed"
        if stem.hasSuffix("y"), let before = stem.dropLast().last, !"aeiou".contains(before) {
            return String(stem.dropLast()) + "ied"
        }
        return stem + "ed"
    }

    /// True when a bullet has no number, a hint that adding a metric would make it stronger.
    static func lacksMetric(_ bullet: String) -> Bool {
        !bullet.contains(where: \.isNumber)
    }

    static func summary(for r: Resume) -> String {
        let title = r.title.isEmpty ? "Professional" : r.title
        let years = r.yearsOfExperience()
        let skills = r.skills.prefix(3).map { $0 }
        var parts: [String] = []
        if years > 0 {
            parts.append("\(title) with \(years)+ years of experience")
        } else {
            parts.append(title)
        }
        if !skills.isEmpty {
            parts[0] += " in " + listJoin(skills)
        }
        var text = parts[0] + "."
        // Resume voice: no "I", and only facts the user entered (no invented soft skills).
        if let latest = r.experiences.first, !latest.company.isEmpty {
            let role = latest.role.isEmpty ? "" : " as \(latest.role)"
            let isCurrent = latest.end.lowercased().contains("present") || latest.end.isEmpty
            text += " \(isCurrent ? "Currently" : "Most recently") at \(latest.company)\(role)"
            if let win = latest.bullets.map(improveBullet).first(where: { !$0.isEmpty }) {
                text += " — " + lowercasedFirst(win)
            }
            text += "."
        }
        return text
    }

    /// Skills from the resume that the job description also mentions (case-insensitive).
    static func matchingSkills(resume: Resume, jobDescription: String) -> [String] {
        let jd = jobDescription.lowercased()
        return resume.skills.filter { !$0.isEmpty && jd.contains($0.lowercased()) }
    }

    static func coverLetter(resume r: Resume, company: String, role: String, jobDescription: String,
                            date: Date = Date()) -> String {
        let name = r.fullName.isEmpty ? "Your Name" : r.fullName
        let company = company.isEmpty ? "your company" : company
        let role = role.isEmpty ? (r.title.isEmpty ? "this role" : "the \(r.title) role") : "the \(role) role"
        let matched = matchingSkills(resume: r, jobDescription: jobDescription)
        let skills = matched.isEmpty ? Array(r.skills.prefix(3)) : Array(matched.prefix(4))
        let years = r.yearsOfExperience()

        var p1 = "I'm excited to apply for \(role) at \(company)."
        if years > 0, !r.title.isEmpty {
            p1 += " I'm a \(r.title) with \(years)+ years of experience."
        }
        var p2 = ""
        if let latest = r.experiences.first, !latest.company.isEmpty {
            p2 = "At \(latest.company)"
            let wins = latest.bullets.map(improveBullet).filter { !$0.isEmpty }.prefix(2)
            if !wins.isEmpty {
                p2 += ", I " + wins.map(lowercasedFirst).joined(separator: ", and ") + "."
            } else {
                p2 += ", I worked as \(latest.role.isEmpty ? "part of the team" : latest.role)."
            }
        }
        var p3 = ""
        if !skills.isEmpty {
            p3 = "My strengths in \(listJoin(skills)) line up closely with what you're looking for"
            p3 += matched.isEmpty ? "." : ", and I'd be glad to put them to work for \(company) from day one."
        }
        let closing = "Thank you for your time and consideration. I'd welcome the chance to discuss how I can help \(company)."

        let dateText = date.formatted(date: .long, time: .omitted)
        return [dateText, "Dear Hiring Manager,", p1, p2, p3, closing, "Sincerely,\n\(name)"]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    static func listJoin(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + ", and " + items.last!
        }
    }

    private static func lowercasedFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        // Keep acronyms like "UX" or "iOS" as written.
        if s.count > 1, s[s.index(after: s.startIndex)].isUppercase { return s }
        return f.lowercased() + s.dropFirst()
    }
}
