import SwiftUI

/// Guided editor: one section at a time, with the steps and what is done always visible on top.
struct EditorView: View {
    let resumeID: UUID
    @EnvironmentObject var store: ResumeStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var writer: AIWriter
    @StateObject private var ai = AIRunner()
    @State private var step: ResumeSection
    @State private var draft = Resume()
    @State private var loaded = false
    @State private var showPreview = false
    @State private var openExperience: UUID?
    /// The last rewrite. Undo is offered until the summary is changed again.
    @State private var rewrite: (before: String, after: String)?

    init(resumeID: UUID, start: ResumeSection = .contact) {
        self.resumeID = resumeID
        _step = State(initialValue: start)
    }

    var body: some View {
        VStack(spacing: 0) {
            StepBar(resume: draft, step: $step)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if loaded { sectionContent }
                }
                .padding(16)
            }
            .id(step) // every section starts at its top
            .scrollDismissesKeyboard(.interactively)
            .disabled(ai.working) // the rewrite replaces the summary
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(draft.fullName.isEmpty ? "Edit Resume" : draft.fullName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showPreview = true } label: { Image(systemName: "doc.richtext") }
                    .accessibilityLabel("Preview and export PDF")
                    .accessibilityIdentifier("previewButton")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { stepButtons }
        .overlay { WritingOverlay(working: ai.working) }
        .onAppear(perform: load)
        .onChange(of: draft) { _, new in
            if loaded, store.resume(resumeID) != new { store.update(new) }
        }
        .sheet(isPresented: $ai.showPaywall) { PaywallView() }
        .navigationDestination(isPresented: $showPreview) { PreviewView(resumeID: resumeID) }
        .navigationDestination(item: $openExperience) { id in ExperienceEditor(draft: $draft, id: id) }
    }

    private var header: some View {
        let missing = step.missing(in: draft)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Step \(step.number) of \(ResumeSection.allCases.count)")
                .font(.caption.weight(.semibold)).foregroundStyle(Kit.blue)
            Text(step.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Label(missing ?? "Done", systemImage: missing == nil ? "checkmark.circle.fill" : "circle.dashed")
                .font(.subheadline)
                .foregroundStyle(missing == nil ? Kit.blue : Color.secondary)
                .accessibilityIdentifier("sectionStatus")
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder private var sectionContent: some View {
        switch step {
        case .contact: ContactSection(draft: $draft)
        case .experience: ExperienceSection(draft: $draft, open: $openExperience)
        case .education: EducationSection(draft: $draft)
        case .skills: SkillsSection(draft: $draft)
        case .summary: SummarySection(draft: $draft, working: ai.working, canUndo: canUndo, write: writeSummary, undo: undoSummary)
        }
    }

    private var stepButtons: some View {
        HStack(spacing: 12) {
            if let previous = step.previous {
                Button { go(previous) } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline)
                        .foregroundStyle(Kit.blue)
                        .frame(width: 54, height: 54)
                        .background(Kit.tint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous: \(previous.title)")
                .accessibilityIdentifier("previousStepButton")
            }
            Button {
                if let next = step.next { go(next) } else { showPreview = true }
            } label: {
                if let next = step.next {
                    Text("Next: \(next.title)")
                } else {
                    Label("Preview & Export", systemImage: "doc.richtext")
                }
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .accessibilityIdentifier("nextStepButton")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func go(_ section: ResumeSection) {
        Keyboard.dismiss()
        step = section
    }

    private func load() {
        guard let stored = store.resume(resumeID) else { return }
        if loaded {
            // Back from the preview, where the template may have been changed.
            draft.template = stored.template
        } else {
            draft = stored
            loaded = true
        }
    }

    private func writeSummary() {
        Keyboard.dismiss()
        let source = draft
        ai.run(isPro: pro.isPro) {
            let text = await writer.summary(for: source)
            // Saved here as well: the editor may have been closed meanwhile.
            guard text != source.summary, var saved = store.resume(resumeID),
                  saved.summary == source.summary else { return false }
            saved.summary = text
            store.update(saved)
            draft.summary = text
            rewrite = (before: source.summary, after: text)
            return true
        }
    }

    private var canUndo: Bool { rewrite != nil && rewrite?.after == draft.summary }

    private func undoSummary() {
        guard let rewrite else { return }
        draft.summary = rewrite.before
        self.rewrite = nil
    }
}

enum Keyboard {
    @MainActor static func dismiss() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// The five sections as tappable steps; finished ones get a check mark.
struct StepBar: View {
    let resume: Resume
    @Binding var step: ResumeSection

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(ResumeSection.allCases) { section in
                Button {
                    Keyboard.dismiss()
                    step = section
                } label: {
                    item(section)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(section.isComplete(in: resume) ? "\(section.title), done" : section.title)
                .accessibilityAddTraits(section == step ? [.isSelected] : [])
                .accessibilityIdentifier("step-\(section.rawValue)")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .background(Kit.card)
        .overlay(alignment: .bottom) { Kit.line.frame(height: 1) }
    }

    private func item(_ section: ResumeSection) -> some View {
        let done = section.isComplete(in: resume)
        let selected = section == step
        return VStack(spacing: 5) {
            Image(systemName: section.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(selected ? Color.white : (done ? Kit.blue : Color.secondary))
                .frame(width: 38, height: 38)
                .background(selected ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(done ? Kit.tint : Kit.page), in: Circle())
                .overlay(alignment: .bottomTrailing) {
                    if done {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.white, Kit.blue)
                            .background(Kit.card, in: Circle())
                            .offset(x: 3, y: 3)
                    }
                }
            Text(section.title)
                .font(.caption2.weight(selected ? .bold : .medium))
                .foregroundStyle(selected ? Kit.blue : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .contentShape(Rectangle())
    }
}
