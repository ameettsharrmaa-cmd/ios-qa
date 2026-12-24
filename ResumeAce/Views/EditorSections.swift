import SwiftUI

struct ContactSection: View {
    @Binding var draft: Resume

    var body: some View {
        VStack(spacing: 10) {
            FormField(label: "Full name", text: $draft.fullName, id: "fullNameField", content: .name, caps: .words)
            FormField(label: "Job title", prompt: "e.g. Product Designer", text: $draft.title, id: "titleField",
                      content: .jobTitle, caps: .words)
            FormField(label: "Email", text: $draft.email, id: "emailField", content: .emailAddress,
                      keyboard: .emailAddress, caps: .never)
            FormField(label: "Phone", text: $draft.phone, id: "phoneField", content: .telephoneNumber, keyboard: .phonePad)
            FormField(label: "City, State", text: $draft.location, id: "locationField", content: .addressCityAndState,
                      caps: .words)
            FormField(label: "Website or LinkedIn", text: $draft.website, id: "websiteField", keyboard: .URL, caps: .never)
        }
    }
}

struct ExperienceSection: View {
    @Binding var draft: Resume
    @Binding var open: UUID?

    var body: some View {
        VStack(spacing: 10) {
            ForEach(draft.experiences) { exp in card(exp) }
            Button(action: add) { AddLabel(title: "Add experience") }
                .buttonStyle(.plain)
                .accessibilityIdentifier("addExperienceButton")
        }
    }

    private func add() {
        let new = Experience()
        draft.experiences.append(new)
        open = new.id
    }

    private func card(_ exp: Experience) -> some View {
        HStack(spacing: 4) {
            Button { open = exp.id } label: { ExperienceSummary(exp: exp) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("experienceRow")
            EntryMenu(name: exp.role.isEmpty ? "this role" : exp.role,
                      canMoveUp: exp.id != draft.experiences.first?.id,
                      canMoveDown: exp.id != draft.experiences.last?.id) { offset in
                draft.experiences.moveEntry(exp.id, by: offset)
            } delete: {
                draft.experiences.removeAll { $0.id == exp.id }
            }
        }
        .kitCard(padding: 12)
    }
}

private struct ExperienceSummary: View {
    let exp: Experience

    private var place: String {
        let dates = [exp.start, exp.end].filter { !$0.isEmpty }.joined(separator: " – ")
        return [exp.company, dates].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var achievements: String {
        let n = exp.bullets.filter { !$0.isBlank }.count
        return n == 1 ? "1 achievement" : "\(n) achievements"
    }

    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: "briefcase.fill", solid: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(exp.role.isEmpty ? "New role" : exp.role).font(.subheadline.weight(.semibold))
                Text(place).font(.caption).foregroundStyle(.secondary)
                Text(achievements).font(.caption).foregroundStyle(Kit.blue)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.primary)
        .contentShape(Rectangle())
    }
}

struct EducationSection: View {
    @Binding var draft: Resume

    var body: some View {
        VStack(spacing: 10) {
            ForEach(draft.education) { entry in card(entry) }
            Button { draft.education.append(Education()) } label: { AddLabel(title: "Add education") }
                .buttonStyle(.plain)
                .accessibilityIdentifier("addEducationButton")
        }
    }

    private func card(_ entry: Education) -> some View {
        let item = binding(entry.id)
        return VStack(spacing: 10) {
            HStack {
                KitIconBox(systemName: "graduationcap.fill", solid: false, size: 38)
                Text(entry.school.isEmpty ? "New entry" : entry.school).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                EntryMenu(name: entry.school.isEmpty ? "this entry" : entry.school,
                          canMoveUp: entry.id != draft.education.first?.id,
                          canMoveDown: entry.id != draft.education.last?.id) { offset in
                    draft.education.moveEntry(entry.id, by: offset)
                } delete: {
                    draft.education.removeAll { $0.id == entry.id }
                }
            }
            FormField(label: "Degree", text: item.degree, id: "degreeField", caps: .words)
            FormField(label: "School", text: item.school, id: "schoolField", caps: .words)
            FormField(label: "Year", text: item.year, id: "yearField", keyboard: .numberPad)
        }
        .kitCard(padding: 12)
    }

    /// Looks the entry up by id, so a field that is still focused can't write past the end after a delete.
    private func binding(_ id: UUID) -> Binding<Education> {
        Binding(
            get: { draft.education.first { $0.id == id } ?? Education() },
            set: { new in
                if let i = draft.education.firstIndex(where: { $0.id == id }) { draft.education[i] = new }
            }
        )
    }
}

struct SkillsSection: View {
    @Binding var draft: Resume
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Skills, separated by commas", text: $text, axis: .vertical)
                .lineLimit(3...8)
                .focused($focused)
                .accessibilityIdentifier("skillsField")
                .formCard(focused: focused)
                .onTapGesture { focused = true }
            Text("Separate skills with commas.").font(.caption).foregroundStyle(.secondary)
            if !draft.skills.isEmpty { chips }
        }
        .onAppear { text = draft.skills.joined(separator: ", ") }
        .onChange(of: text) { _, new in
            let skills = Resume.skills(from: new)
            if skills != draft.skills { draft.skills = skills }
        }
    }

    private var chips: some View {
        ChipFlow(spacing: 8) {
            ForEach(Array(draft.skills.enumerated()), id: \.offset) { _, skill in
                Text(skill)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Kit.blue)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Kit.tint, in: Capsule())
            }
        }
        .accessibilityHidden(true) // same words as the field above
    }
}

struct SummarySection: View {
    @Binding var draft: Resume
    let working: Bool
    let canUndo: Bool
    let write: () -> Void
    let undo: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $draft.summary)
                .scrollContentBackground(.hidden)
                .focused($focused)
                .frame(minHeight: 170)
                .accessibilityLabel("Summary")
                .accessibilityIdentifier("summaryEditor")
                .formCard(focused: focused)
            Button(action: write) {
                Label(draft.summary.isEmpty ? "Write my summary" : "Rewrite summary", systemImage: "sparkles")
            }
            .buttonStyle(KitSecondaryButtonStyle())
            .disabled(working || !draft.hasSummaryFacts)
            .accessibilityIdentifier("aiSummaryButton")
            if canUndo { UndoRewriteButton(action: undo) }
            if !draft.hasSummaryFacts {
                Text("Add your job title, a job or a skill first.").font(.caption).foregroundStyle(.secondary)
            }
            AIFooter()
        }
    }
}

/// Brings back the text from before the last rewrite.
struct UndoRewriteButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Undo rewrite", systemImage: "arrow.uturn.backward")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Kit.blue)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("undoRewriteButton")
    }
}

/// One job: role details and achievements, with rewriting help.
struct ExperienceEditor: View {
    @Binding var draft: Resume
    let id: UUID
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var writer: AIWriter
    @EnvironmentObject var store: ResumeStore
    @StateObject private var ai = AIRunner()
    /// The last rewrite. Undo is offered until the bullets are changed again.
    @State private var rewrite: (before: [String], after: [String])?

    private var exp: Binding<Experience> {
        Binding(
            get: { draft.experiences.first { $0.id == id } ?? Experience() },
            set: { new in
                if let i = draft.experiences.firstIndex(where: { $0.id == id }) { draft.experiences[i] = new }
            }
        )
    }

    private var bullets: [String] { exp.wrappedValue.bullets }

    private var isCurrent: Binding<Bool> {
        Binding(get: { exp.wrappedValue.end == "Present" }, set: { exp.wrappedValue.end = $0 ? "Present" : "" })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                role
                KitSectionTitle("Achievements").padding(.top, 10)
                achievements
                improve
            }
            .padding(16)
        }
        .disabled(ai.working) // the rewrite replaces the bullets
        .scrollDismissesKeyboard(.interactively)
        .background(Kit.page.ignoresSafeArea())
        .overlay { WritingOverlay(working: ai.working) }
        .navigationTitle(exp.wrappedValue.role.isEmpty ? "Experience" : exp.wrappedValue.role)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $ai.showPaywall) { PaywallView() }
    }

    @ViewBuilder private var role: some View {
        FormField(label: "Job title", text: exp.role, id: "roleField", caps: .words)
        FormField(label: "Company", text: exp.company, id: "companyField", caps: .words)
        FormField(label: "Location", text: exp.location, id: "jobLocationField", caps: .words)
        HStack(spacing: 10) {
            FormField(label: "Start", prompt: "2021", text: exp.start, id: "startField")
            FormField(label: "End", prompt: "2024", text: exp.end, id: "endField")
        }
        Toggle("I work here now", isOn: isCurrent)
            .font(.subheadline)
            .tint(Kit.blue)
            .frame(minHeight: 44)
            .padding(.horizontal, 4)
            .accessibilityIdentifier("currentJobToggle")
    }

    @ViewBuilder private var achievements: some View {
        ForEach(bullets.indices, id: \.self) { i in bulletCard(i) }
        Button { exp.wrappedValue.bullets.append("") } label: { AddLabel(title: "Add bullet") }
            .buttonStyle(.plain)
            .accessibilityIdentifier("addBulletButton")
    }

    private func bulletCard(_ i: Int) -> some View {
        let text = bullet(i)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 4) {
                TextField("What did you achieve?", text: text, axis: .vertical)
                    .padding(.vertical, 11)
                    .accessibilityIdentifier("bulletField")
                Button { removeBullet(i) } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove achievement \(i + 1)")
            }
            if !text.wrappedValue.isEmpty && SmartWriter.lacksMetric(text.wrappedValue) {
                Label("Add a real number if you have one", systemImage: "number")
                    .font(.caption)
                    .foregroundStyle(Kit.blue)
            }
        }
        .formCard()
    }

    @ViewBuilder private var improve: some View {
        Button(action: improveBullets) { Label("Improve all bullets", systemImage: "sparkles") }
            .buttonStyle(KitSecondaryButtonStyle())
            .disabled(ai.working || !bullets.contains { !$0.isBlank })
            .accessibilityIdentifier("improveBulletsButton")
        if let rewrite, rewrite.after == bullets {
            UndoRewriteButton {
                exp.wrappedValue.bullets = rewrite.before
                self.rewrite = nil
            }
        }
        AIFooter()
        Text("Rewrites never add numbers or results you didn't write.").font(.caption).foregroundStyle(.secondary)
    }

    private func bullet(_ i: Int) -> Binding<String> {
        Binding(
            get: { bullets.indices.contains(i) ? bullets[i] : "" },
            set: { new in
                if bullets.indices.contains(i) { exp.wrappedValue.bullets[i] = new }
            }
        )
    }

    private func removeBullet(_ i: Int) {
        guard bullets.indices.contains(i) else { return }
        exp.wrappedValue.bullets.remove(at: i)
    }

    private func improveBullets() {
        Keyboard.dismiss()
        let before = bullets
        let role = exp.wrappedValue.role
        let resumeID = draft.id
        ai.run(isPro: pro.isPro) {
            var improved: [String] = []
            for b in before {
                if b.isBlank {
                    improved.append(b)
                } else {
                    let better = await writer.improveBullet(b, role: role)
                    improved.append(better)
                }
            }
            // Saved here as well: the editor may have been closed meanwhile.
            guard improved != before, var saved = store.resume(resumeID),
                  let i = saved.experiences.firstIndex(where: { $0.id == id }),
                  saved.experiences[i].bullets == before else { return false }
            saved.experiences[i].bullets = improved
            store.update(saved)
            exp.wrappedValue.bullets = improved
            rewrite = (before: before, after: improved)
            return true
        }
    }
}

extension Array where Element: Identifiable {
    /// Moves an entry up (-1) or down (1); does nothing at the ends.
    mutating func moveEntry(_ id: Element.ID, by offset: Int) {
        guard let i = firstIndex(where: { $0.id == id }), indices.contains(i + offset) else { return }
        swapAt(i, i + offset)
    }
}
