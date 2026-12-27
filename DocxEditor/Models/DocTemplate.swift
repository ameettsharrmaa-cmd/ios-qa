import Foundation

enum TemplateCategory: String, CaseIterable, Identifiable {
    case work, career, personal
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum DocTemplate: String, CaseIterable, Identifiable {
    case blank, letter, resume, meetingNotes, report

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blank: return "Blank"
        case .letter: return "Letter"
        case .resume: return "Resume"
        case .meetingNotes: return "Meeting Notes"
        case .report: return "Report"
        }
    }

    var subtitle: String {
        switch self {
        case .blank: return "Start from an empty page"
        case .letter: return "Formal letter with addresses"
        case .resume: return "One-page resume layout"
        case .meetingNotes: return "Agenda, decisions, action items"
        case .report: return "Summary, metrics and findings"
        }
    }

    var isPro: Bool { self != .blank }

    /// Everything except the blank page.
    static var designCount: Int { allCases.count - 1 }

    /// Chips the template appears under ("All" always shows it).
    var categories: [TemplateCategory] {
        switch self {
        case .blank: return []
        case .letter: return [.career, .personal]
        case .resume: return [.career]
        case .meetingNotes, .report: return [.work]
        }
    }

    /// Gallery order. nil = all.
    static func gallery(_ category: TemplateCategory?) -> [DocTemplate] {
        let order: [DocTemplate] = [.blank, .resume, .report, .letter, .meetingNotes]
        guard let category else { return order }
        return order.filter { $0.categories.contains(category) }
    }

    private static let sketches: [DocTemplate: [SketchRow]] = {
        var map: [DocTemplate: [SketchRow]] = [:]
        for t in DocTemplate.allCases { map[t] = SketchRow.rows(for: t.model().blocks) }
        return map
    }()

    /// Thumbnail rows, drawn from the template's own content.
    var sketch: [SketchRow] { DocTemplate.sketches[self] ?? [] }

    var defaultName: String {
        switch self {
        case .blank: return "Untitled Document"
        case .letter: return "Letter"
        case .resume: return "Resume"
        case .meetingNotes: return "Meeting Notes"
        case .report: return "Report"
        }
    }

    func model(date: Date = Date()) -> DocxModel {
        switch self {
        case .blank: return DocxModel.empty
        case .letter: return Self.letter(date: date)
        case .resume: return Self.resume()
        case .meetingNotes: return Self.meetingNotes(date: date)
        case .report: return Self.report()
        }
    }

    static func longDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "MMMM d, yyyy"
        return f.string(from: date)
    }

    private static func letter(date: Date) -> DocxModel {
        var b = DocBuilder()
        b.text("Alex Morgan", bold: true, size: 14)
        b.text("125 Market Street, Suite 400")
        b.text("San Francisco, CA 94105")
        b.text("alex.morgan@email.com · (415) 555-0142")
        b.blank()
        b.text(longDate(date))
        b.blank()
        b.text("Jordan Lee")
        b.text("Hiring Manager, Brightline Design Co.")
        b.text("88 Harbor Avenue, Seattle, WA 98101")
        b.blank()
        b.text("Dear Jordan Lee,")
        b.text("I am writing to apply for the Senior Product Designer role at Brightline Design Co. Over the last six years I have led the design of mobile and web products used by millions of people, and I would love to bring that experience to your team.")
        b.runs([
            DocxRun(text: "In my current role I "),
            DocxRun(text: "redesigned the onboarding flow", bold: true),
            DocxRun(text: ", which lifted activation by 18 percent, and I mentor a team of four designers. I enjoy turning research into simple, "),
            DocxRun(text: "well-crafted", italic: true),
            DocxRun(text: " interfaces."),
        ])
        b.text("Thank you for your time and consideration. I look forward to speaking with you about how I can contribute.")
        b.blank()
        b.text("Sincerely,")
        b.blank()
        b.text("Alex Morgan")
        return b.model
    }

    private static func resume() -> DocxModel {
        var b = DocBuilder()
        b.heading("Alex Morgan", level: 1, align: .center)
        b.text("Product Designer · San Francisco, CA · alex.morgan@email.com", align: .center)
        b.heading("Summary", level: 2)
        b.text("Product designer with six years of experience shipping mobile and web products. Strong in research, interaction design and design systems.")
        b.heading("Experience", level: 2)
        b.runs([DocxRun(text: "Senior Product Designer", bold: true), DocxRun(text: " — Brightline Design Co.")])
        b.text("2021 – Present", italic: true)
        b.bullets([
            "Led the redesign of onboarding, raising activation by 18%",
            "Built and maintained the company design system",
            "Mentored a team of four designers",
        ])
        b.runs([DocxRun(text: "Product Designer", bold: true), DocxRun(text: " — Northwind Apps")])
        b.text("2018 – 2021", italic: true)
        b.bullets([
            "Designed the iOS and Android shopping apps",
            "Ran weekly usability tests with customers",
        ])
        b.heading("Education", level: 2)
        b.runs([DocxRun(text: "B.A. Interaction Design", bold: true), DocxRun(text: " — California College of the Arts, 2018")])
        b.heading("Skills", level: 2)
        b.bullets(["User research and testing", "Prototyping", "Design systems", "Accessibility"])
        return b.model
    }

    private static func meetingNotes(date: Date) -> DocxModel {
        var b = DocBuilder()
        b.heading("Project Kickoff", level: 1)
        b.table([
            ["Date", "Time", "Location"],
            [longDate(date), "10:00 AM", "Conference Room B"],
        ])
        b.heading("Attendees", level: 2)
        b.bullets(["Priya Shah (Project Lead)", "Marcus Chen (Engineering)", "Sofia Alvarez (Design)", "Daniel Okafor (Marketing)"])
        b.heading("Agenda", level: 2)
        b.numbered(["Goals and success metrics", "Timeline and milestones", "Roles and responsibilities", "Open questions"])
        b.heading("Discussion", level: 2)
        b.text("The team agreed that the first release should focus on the core editing experience. Marketing will prepare the launch plan once the beta is stable.")
        b.heading("Decisions", level: 2)
        b.bullets(["Beta starts in six weeks", "Weekly check-in every Monday at 10:00 AM"])
        b.heading("Action Items", level: 2)
        b.table([
            ["Task", "Owner", "Due"],
            ["Share the project brief", "Priya", "Friday"],
            ["Draft the technical plan", "Marcus", "Next Wednesday"],
            ["First design review", "Sofia", "In two weeks"],
        ])
        return b.model
    }

    private static func report() -> DocxModel {
        var b = DocBuilder()
        b.heading("Quarterly Performance Report", level: 1)
        b.text("Prepared by the Operations Team · Fourth Quarter", italic: true)
        b.heading("Executive Summary", level: 2)
        b.runs([
            DocxRun(text: "Revenue grew "),
            DocxRun(text: "12 percent", bold: true),
            DocxRun(text: " over the previous quarter while support costs stayed flat. The team shipped two major releases and reduced the average response time to customers."),
        ])
        b.heading("Key Metrics", level: 2)
        b.table([
            ["Metric", "Q3", "Q4", "Change"],
            ["Revenue", "$1.20M", "$1.34M", "+12%"],
            ["Active customers", "8,400", "9,150", "+9%"],
            ["Avg. response time", "6.1 h", "4.3 h", "-30%"],
        ])
        b.heading("Findings", level: 2)
        b.numbered([
            "Most new customers arrived through referrals.",
            "The faster support team improved renewal rates.",
            "Mobile usage now accounts for half of all sessions.",
        ])
        b.heading("Recommendations", level: 2)
        b.bullets(["Expand the referral program", "Invest in the mobile experience", "Keep response times under five hours"])
        b.heading("Conclusion", level: 2)
        b.text("The quarter closed ahead of plan. With the recommendations above, the team is in a strong position for the new year.")
        return b.model
    }
}
