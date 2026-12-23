import Foundation

struct Experience: Codable, Identifiable, Hashable {
    var id = UUID()
    var role = ""
    var company = ""
    var location = ""
    var start = ""          // e.g. "2021" or "Mar 2021"
    var end = "Present"
    var bullets: [String] = [""]
}

struct Education: Codable, Identifiable, Hashable {
    var id = UUID()
    var degree = ""
    var school = ""
    var year = ""
}

enum TemplateID: String, Codable, CaseIterable, Identifiable {
    case classic, modern, minimal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: return "Classic"
        case .modern: return "Modern"
        case .minimal: return "Minimal"
        }
    }
    /// Classic is free; the others are Pro.
    var isPro: Bool { self != .classic }
}

struct Resume: Codable, Identifiable, Hashable {
    var id = UUID()
    var docName = "My Resume"
    var fullName = ""
    var title = ""
    var email = ""
    var phone = ""
    var location = ""
    var website = ""
    var summary = ""
    var experiences: [Experience] = []
    var education: [Education] = []
    var skills: [String] = []
    var template: TemplateID = .classic
    var updatedAt = Date()

    var isEmpty: Bool { fullName.isEmpty && title.isEmpty && experiences.isEmpty }

    /// Something a summary can be written from.
    var hasSummaryFacts: Bool {
        !title.isBlank || skills.contains { !$0.isBlank } || experiences.contains { !$0.role.isBlank || !$0.company.isBlank }
    }

    /// Approximate years worked, from the 4-digit years in the start/end fields. Breaks don't count and
    /// jobs at the same time count once. An end without a year ("Present") is now.
    func yearsOfExperience(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let thisYear = calendar.component(.year, from: now)
        let jobs = experiences.compactMap { e -> (start: Int, end: Int)? in
            guard let start = Self.year(in: e.start) else { return nil }
            return (start, min(Self.year(in: e.end) ?? thisYear, thisYear))
        }
        var total = 0
        var countedTo = 0
        for job in jobs.sorted(by: { $0.start < $1.start }) {
            total += max(0, job.end - max(job.start, countedTo))
            countedTo = max(countedTo, job.end)
        }
        return total
    }

    static func year(in text: String) -> Int? {
        let digits = text.split(whereSeparator: { !$0.isNumber })
        return digits.compactMap { Int($0) }.first { (1950...2100).contains($0) }
    }

    /// A filled-in example so new users see a finished resume in seconds.
    static let example = Resume(
        docName: "Example — Product Designer",
        fullName: "Jordan Lee",
        title: "Product Designer",
        email: "jordan.lee@example.com",
        phone: "(555) 010-2000",
        location: "Austin, TX",
        website: "jordanlee.design",
        summary: "",
        experiences: [
            Experience(role: "Senior Product Designer", company: "Brightline Health", location: "Austin, TX",
                       start: "2021", end: "Present",
                       bullets: ["responsible for redesigning the patient onboarding flow, cutting drop-off by 23%",
                                 "worked on a shared design system used by 4 product teams",
                                 "Mentored 3 junior designers"]),
            Experience(role: "Product Designer", company: "Cartwheel", location: "Remote",
                       start: "2018", end: "2021",
                       bullets: ["helped launch the mobile checkout used by 1.2M shoppers",
                                 "Ran 40+ usability sessions to validate new features"]),
        ],
        education: [Education(degree: "B.F.A. Interaction Design", school: "University of Texas at Austin", year: "2018")],
        skills: ["Figma", "User Research", "Prototyping", "Design Systems", "Accessibility"],
        template: .classic
    )
}
