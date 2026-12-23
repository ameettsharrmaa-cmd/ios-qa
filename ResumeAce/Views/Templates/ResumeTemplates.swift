import SwiftUI

/// US Letter width in points. Templates are laid out at this width for both preview and PDF.
let pageWidth: CGFloat = 612
let pageHeight: CGFloat = 792

struct ResumeDocument: View {
    let resume: Resume
    var showWatermark = false

    var body: some View {
        Group {
            switch resume.template {
            case .classic: ClassicTemplate(r: resume)
            case .modern: ModernTemplate(r: resume)
            case .minimal: MinimalTemplate(r: resume)
            }
        }
        .frame(width: pageWidth, alignment: .topLeading)
        .frame(minHeight: pageHeight, alignment: .top)
        .background(Color.white)
        .overlay(alignment: .bottom) {
            if showWatermark { Watermark() }
        }
        .environment(\.colorScheme, .light)
    }
}

/// Small line at the bottom of free documents.
struct Watermark: View {
    var body: some View {
        Text("Created with ResumeAce")
            .font(.system(size: 8))
            .foregroundStyle(Color.gray)
            .padding(.bottom, 10)
            .environment(\.colorScheme, .light)
    }
}

/// What a page of the template looks like without its text.
struct PageBackdrop: View {
    let template: TemplateID

    var body: some View {
        HStack(spacing: 0) {
            if template == .modern { ModernTemplate.accent.frame(width: ModernTemplate.sidebarWidth) }
            Color.white
        }
        .environment(\.colorScheme, .light)
    }
}

// MARK: - Shared pieces

private struct ContactLine: View {
    let r: Resume
    var color: Color = .gray
    var body: some View {
        let items = [r.email, r.phone, r.location, r.website].filter { !$0.isEmpty }
        Text(items.joined(separator: "  •  "))
            .font(.system(size: 9.5))
            .foregroundStyle(color)
    }
}

private struct Bullets: View {
    let items: [String]
    var size: CGFloat = 10
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(items.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.enumerated()), id: \.offset) { _, b in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•").font(.system(size: size))
                    Text(b).font(.system(size: size)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct ExperienceBlock: View {
    let e: Experience
    var accent: Color = .black
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(e.role).font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                Spacer()
                Text([e.start, e.end].filter { !$0.isEmpty }.joined(separator: " – "))
                    .font(.system(size: 9.5)).foregroundStyle(.gray)
            }
            Text([e.company, e.location].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.black.opacity(0.75))
            Bullets(items: e.bullets)
        }
    }
}

private struct SectionTitle: View {
    let text: String
    var color: Color = .black
    var rule = true
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text.uppercased()).font(.system(size: 10, weight: .bold)).kerning(1.2).foregroundStyle(color)
            if rule { Rectangle().fill(color.opacity(0.35)).frame(height: 0.8) }
        }
    }
}

// MARK: - Classic (free)

struct ClassicTemplate: View {
    let r: Resume
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .center, spacing: 4) {
                Text(r.fullName.isEmpty ? "Your Name" : r.fullName).font(.system(size: 24, weight: .bold, design: .serif))
                if !r.title.isEmpty { Text(r.title).font(.system(size: 12)).foregroundStyle(.gray) }
                ContactLine(r: r)
            }
            .frame(maxWidth: .infinity)
            if !r.summary.isEmpty {
                SectionTitle(text: "Summary")
                Text(r.summary).font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
            }
            if !r.experiences.isEmpty {
                SectionTitle(text: "Experience")
                ForEach(r.experiences) { ExperienceBlock(e: $0) }
            }
            if !r.education.isEmpty {
                SectionTitle(text: "Education")
                ForEach(r.education) { ed in
                    HStack {
                        Text("\(ed.degree)\(ed.school.isEmpty ? "" : ", \(ed.school)")").font(.system(size: 10))
                        Spacer()
                        Text(ed.year).font(.system(size: 9.5)).foregroundStyle(.gray)
                    }
                }
            }
            if !r.skills.isEmpty {
                SectionTitle(text: "Skills")
                Text(r.skills.joined(separator: "  •  ")).font(.system(size: 10))
            }
        }
        .foregroundStyle(.black)
        .padding(40)
    }
}

// MARK: - Modern (Pro): colored sidebar

struct ModernTemplate: View {
    let r: Resume
    static let accent = Color(red: 0.29, green: 0.27, blue: 0.90)
    static let sidebarWidth: CGFloat = 190
    private var accent: Color { Self.accent }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text(r.fullName.isEmpty ? "Your Name" : r.fullName)
                    .font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                if !r.title.isEmpty { Text(r.title).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)) }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach([r.email, r.phone, r.location, r.website].filter { !$0.isEmpty }, id: \.self) {
                        Text($0).font(.system(size: 9)).foregroundStyle(.white.opacity(0.9))
                    }
                }
                if !r.skills.isEmpty {
                    SectionTitle(text: "Skills", color: .white, rule: false)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(r.skills, id: \.self) { Text($0).font(.system(size: 9.5)).foregroundStyle(.white) }
                    }
                }
                if !r.education.isEmpty {
                    SectionTitle(text: "Education", color: .white, rule: false)
                    ForEach(r.education) { ed in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ed.degree).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white)
                            Text("\(ed.school) \(ed.year)").font(.system(size: 9)).foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(width: Self.sidebarWidth, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(accent)

            VStack(alignment: .leading, spacing: 14) {
                if !r.summary.isEmpty {
                    SectionTitle(text: "Profile", color: accent)
                    Text(r.summary).font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
                }
                if !r.experiences.isEmpty {
                    SectionTitle(text: "Experience", color: accent)
                    ForEach(r.experiences) { ExperienceBlock(e: $0, accent: accent) }
                }
            }
            .foregroundStyle(.black)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(minHeight: pageHeight, alignment: .top)
    }
}

// MARK: - Minimal (Pro): left-aligned, airy

struct MinimalTemplate: View {
    let r: Resume
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(r.fullName.isEmpty ? "Your Name" : r.fullName).font(.system(size: 26, weight: .light))
                if !r.title.isEmpty { Text(r.title.uppercased()).font(.system(size: 10, weight: .semibold)).kerning(2).foregroundStyle(.gray) }
                ContactLine(r: r)
            }
            if !r.summary.isEmpty {
                Text(r.summary).font(.system(size: 10.5)).fixedSize(horizontal: false, vertical: true)
            }
            if !r.experiences.isEmpty {
                SectionTitle(text: "Experience", color: .gray, rule: false)
                ForEach(r.experiences) { ExperienceBlock(e: $0) }
            }
            HStack(alignment: .top, spacing: 30) {
                if !r.education.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle(text: "Education", color: .gray, rule: false)
                        ForEach(r.education) { ed in
                            Text("\(ed.degree)\n\(ed.school) \(ed.year)").font(.system(size: 9.5))
                        }
                    }
                }
                if !r.skills.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle(text: "Skills", color: .gray, rule: false)
                        Text(r.skills.joined(separator: ", ")).font(.system(size: 9.5)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .foregroundStyle(.black)
        .padding(48)
    }
}

/// Plain letter layout for cover letters.
struct LetterDocument: View {
    let name: String
    let contact: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.system(size: 18, weight: .bold))
                Text(contact).font(.system(size: 9.5)).foregroundStyle(.gray)
            }
            Text(text).font(.system(size: 11)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.black)
        .padding(56)
        .frame(width: pageWidth, alignment: .topLeading)
        .frame(minHeight: pageHeight, alignment: .top)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}
