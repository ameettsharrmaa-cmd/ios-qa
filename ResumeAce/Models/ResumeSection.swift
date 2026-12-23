import Foundation

/// The guided steps of the editor. The summary comes last because it is written from the other sections.
enum ResumeSection: String, CaseIterable, Identifiable, Hashable {
    case contact, experience, education, skills, summary
    var id: String { rawValue }

    var title: String {
        switch self {
        case .contact: return "Contact"
        case .experience: return "Experience"
        case .education: return "Education"
        case .skills: return "Skills"
        case .summary: return "Summary"
        }
    }

    var icon: String {
        switch self {
        case .contact: return "person.fill"
        case .experience: return "briefcase.fill"
        case .education: return "graduationcap.fill"
        case .skills: return "star.fill"
        case .summary: return "text.alignleft"
        }
    }

    var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    var next: ResumeSection? {
        let all = Self.allCases
        guard let i = all.firstIndex(of: self), i + 1 < all.count else { return nil }
        return all[i + 1]
    }

    var previous: ResumeSection? {
        let all = Self.allCases
        guard let i = all.firstIndex(of: self), i > 0 else { return nil }
        return all[i - 1]
    }

    /// What the section still needs, or nil when it is complete.
    func missing(in r: Resume) -> String? {
        switch self {
        case .contact:
            if r.fullName.isBlank { return "Add your name" }
            if r.title.isBlank { return "Add your job title" }
            return r.email.isBlank && r.phone.isBlank ? "Add an email or phone number" : nil
        case .experience:
            if r.experiences.isEmpty { return "Add a job" }
            let hasFullJob = r.experiences.contains { e in
                !e.role.isBlank && !e.company.isBlank && e.bullets.contains { !$0.isBlank }
            }
            return hasFullJob ? nil : "Add a role, company and one achievement"
        case .education:
            return r.education.contains { !$0.school.isBlank || !$0.degree.isBlank } ? nil : "Add a school or degree"
        case .skills:
            return r.skills.contains { !$0.isBlank } ? nil : "Add your skills"
        case .summary:
            return r.summary.isBlank ? "Write a short summary" : nil
        }
    }

    func isComplete(in r: Resume) -> Bool { missing(in: r) == nil }
}

extension Resume {
    /// Real completeness: how many of the five sections have their basics filled in.
    var completedSections: Int { ResumeSection.allCases.filter { $0.isComplete(in: self) }.count }

    var nextSection: ResumeSection? { ResumeSection.allCases.first { !$0.isComplete(in: self) } }

    var displayName: String { fullName.isBlank ? docName : fullName }

    static func skills(from text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
