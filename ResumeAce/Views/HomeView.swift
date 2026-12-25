import SwiftUI

enum HomeRoute: Hashable {
    case edit(UUID, ResumeSection)
    case preview(UUID)
}

/// Desk: the resume being worked on, live and large, then what to do next, templates and the other resumes.
struct HomeView: View {
    @EnvironmentObject var store: ResumeStore
    @EnvironmentObject var pro: ProStore
    @AppStorage(AIUsage.key) private var rewritesUsed = 0
    @State private var path: [HomeRoute] = []
    @State private var showPaywall = false
    @State private var showCoverLetter = false
    @State private var deleting: Resume?

    private var current: Resume? { store.recent.first }
    private var others: [Resume] { Array(store.recent.dropFirst()) }

    var body: some View {
        NavigationStack(path: $path) {
            HeroPage {
                if let current { currentHero(current) } else { emptyHero }
            } content: {
                if let current { desk(current) } else { emptyDesk }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("ResumeAce")
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .edit(let id, let section): EditorView(resumeID: id, start: section)
                case .preview(let id): PreviewView(resumeID: id)
                }
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .sheet(isPresented: $showCoverLetter) { CoverLetterView() }
            .alert("Delete this resume?", isPresented: deleteShown, presenting: deleting) { resume in
                Button("Delete", role: .destructive) { store.delete(resume.id) }
                Button("Cancel", role: .cancel) {}
            } message: { resume in
                Text("“\(resume.displayName)” will be removed from this iPhone. This can't be undone.")
            }
        }
    }

    private var deleteShown: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    // MARK: Hero

    private var crown: some View {
        Button { showPaywall = true } label: { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
            .buttonStyle(.plain)
            .accessibilityLabel(pro.isPro ? "Pro is active" : "Go Pro")
            .accessibilityIdentifier("goProButton")
    }

    private func currentHero(_ resume: Resume) -> some View {
        KitHero(eyebrow: "ResumeAce", title: resume.displayName, subtitle: resume.title) {
            HStack(spacing: 10) {
                currentMenu(resume)
                crown
            }
        } extra: {
            HStack(alignment: .center, spacing: 16) {
                Button { path.append(.preview(resume.id)) } label: {
                    PageThumb(resume: resume, radius: 10)
                        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 240)
                .accessibilityLabel("Preview of \(resume.displayName)")
                .accessibilityIdentifier("homePreview")
                currentActions(resume).frame(width: 118)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func currentMenu(_ resume: Resume) -> some View {
        Menu {
            Button { path.append(.preview(resume.id)) } label: { Label("Preview", systemImage: "eye") }
            Button(role: .destructive) { deleting = resume } label: { Label("Delete", systemImage: "trash") }
        } label: {
            KitHeroIcon(systemName: "ellipsis")
        }
        .accessibilityLabel("Resume options")
        .accessibilityIdentifier("currentResumeMenu")
    }

    private func currentActions(_ resume: Resume) -> some View {
        VStack(spacing: 12) {
            CompletenessRing(done: resume.completedSections, total: ResumeSection.allCases.count)
                .padding(.bottom, 6)
            Button { path.append(.edit(resume.id, resume.nextSection ?? .contact)) } label: {
                HeroPill(title: "Edit", systemName: "pencil", solid: true)
            }
            .accessibilityIdentifier("editResumeButton")
            Button { path.append(.preview(resume.id)) } label: {
                HeroPill(title: "PDF", systemName: "square.and.arrow.up", solid: false)
            }
            .accessibilityLabel("Preview and export PDF")
            .accessibilityIdentifier("homeExportButton")
        }
        .buttonStyle(.plain)
    }

    private var emptyHero: some View {
        KitHero(eyebrow: "ResumeAce", title: "Build your resume", subtitle: "Five short sections, one clean PDF") {
            crown
        } extra: {
            VStack(spacing: 14) {
                ZStack {
                    examplePage(.modern).rotationEffect(.degrees(-9)).offset(x: -78, y: 8)
                    examplePage(.minimal).rotationEffect(.degrees(9)).offset(x: 78, y: 8)
                    examplePage(.classic)
                }
                Text("Example resume in \(TemplateID.allCases.count) templates").font(.caption).opacity(0.9)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func examplePage(_ template: TemplateID) -> some View {
        var resume = Resume.example
        resume.template = template
        return PageThumb(resume: resume)
            .frame(width: 128)
            .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
    }

    // MARK: Sheet

    @ViewBuilder private var emptyDesk: some View {
        VStack(spacing: 4) {
            Text("No resumes yet").font(.title3.bold())
            Text("Start blank, or change a finished example.").font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        Button { newResume(.init()) } label: { Label("New Resume", systemImage: "plus") }
            .buttonStyle(KitPrimaryButtonStyle())
            .accessibilityIdentifier("newResumeButton")
        Button { newResume(.example) } label: { Label("Start from an example", systemImage: "wand.and.stars") }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("exampleButton")
        Button { showCoverLetter = true } label: {
            HStack(spacing: 12) {
                KitIconBox(systemName: "envelope.open.fill", solid: false, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cover letter").font(.subheadline.weight(.semibold))
                    Text("Needs a resume first").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
            .kitCard()
            .opacity(0.6)
        }
        .buttonStyle(.plain)
        .disabled(true)
        .accessibilityIdentifier("coverLetterButton")
        if !pro.isPro { freePlanCard }
    }

    @ViewBuilder private func desk(_ resume: Resume) -> some View {
        if let next = resume.nextSection { nextStep(next, resume) }
        tiles
        KitSectionTitle("Templates").padding(.top, 6)
        HStack(alignment: .top, spacing: 12) {
            ForEach(TemplateID.allCases) { template in
                TemplateOption(resume: resume, template: template, selected: resume.template == template,
                               locked: template.isPro && !pro.isPro) {
                    choose(template, for: resume)
                }
            }
        }
        if !others.isEmpty {
            KitSectionTitle("Other resumes").padding(.top, 6)
            ForEach(others) { other in
                ResumeRow(resume: other) {
                    path.append(.edit(other.id, .contact))
                } delete: {
                    deleting = other
                }
            }
        }
        if !pro.isPro { freePlanCard }
    }

    private func nextStep(_ section: ResumeSection, _ resume: Resume) -> some View {
        Button { path.append(.edit(resume.id, section)) } label: {
            HStack(spacing: 12) {
                KitIconBox(systemName: section.icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next: \(section.title)").font(.headline)
                    Text(section.missing(in: resume) ?? "").font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nextStepCard")
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            Button { newResume(.init()) } label: { KitTile(systemName: "plus", title: "New", subtitle: "Blank resume") }
                .accessibilityIdentifier("newResumeButton")
            Button { newResume(.example) } label: {
                KitTile(systemName: "wand.and.stars", title: "Example", subtitle: "Filled in")
            }
            .accessibilityIdentifier("exampleButton")
            Button { showCoverLetter = true } label: {
                KitTile(systemName: "envelope.open.fill", title: "Letter", subtitle: "Cover letter")
            }
            .accessibilityIdentifier("coverLetterButton")
        }
        .buttonStyle(.plain)
    }

    private var freePlanCard: some View {
        let resumes = min(store.resumes.count, ResumeStore.freeResumeLimit)
        let left = max(0, AIUsage.freeLimit - rewritesUsed)
        return Button { showPaywall = true } label: {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crown.fill", solid: false, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Free plan").font(.subheadline.weight(.semibold))
                    Text("\(resumes) of \(ResumeStore.freeResumeLimit) resume · \(left) of \(AIUsage.freeLimit) rewrites left")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text("Go Pro").font(.subheadline.weight(.semibold)).foregroundStyle(Kit.blue)
            }
            .foregroundStyle(Color.primary)
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("proBanner")
    }

    // MARK: Actions

    private func newResume(_ template: Resume) {
        guard store.canCreate(isPro: pro.isPro) else { showPaywall = true; return }
        let r = store.create(template)
        path.append(.edit(r.id, .contact))
    }

    private func choose(_ template: TemplateID, for resume: Resume) {
        if template.isPro && !pro.isPro { showPaywall = true; return }
        store.setTemplate(template, for: resume.id)
        path.append(.preview(resume.id))
    }
}

/// How many of the resume's sections are filled in.
struct CompletenessRing: View {
    let done: Int
    let total: Int

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 9)
            Circle()
                .trim(from: 0, to: CGFloat(done) / CGFloat(max(total, 1)))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(done)/\(total)").font(.system(size: 24, weight: .bold)).monospacedDigit()
                Text("sections").font(.system(size: 11, weight: .semibold)).opacity(0.9)
            }
        }
        .foregroundStyle(.white)
        .frame(width: 92, height: 92)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done) of \(total) sections complete")
        .accessibilityIdentifier("completeness")
    }
}

private struct HeroPill: View {
    let title: String
    let systemName: String
    let solid: Bool

    var body: some View {
        Label(title, systemImage: systemName)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(solid ? Kit.blue : Color.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(solid ? Color.white : Color.white.opacity(0.2), in: Capsule())
            .contentShape(Capsule())
    }
}

/// Another saved resume, with its real first page.
private struct ResumeRow: View {
    let resume: Resume
    let open: () -> Void
    let delete: () -> Void

    private var meta: String {
        let sections = "\(resume.completedSections)/\(ResumeSection.allCases.count) sections"
        return "\(sections) · \(resume.updatedAt.formatted(.relative(presentation: .named)))"
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 12) {
                    PageThumb(resume: resume, radius: 6)
                        .frame(width: 50)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.gray.opacity(0.3))
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(resume.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(resume.title.isEmpty ? "No title yet" : resume.title)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("resumeRow")
            Menu {
                Button(role: .destructive, action: delete) { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(resume.displayName)")
            .accessibilityIdentifier("resumeMenu")
        }
        .kitCard(padding: 12)
    }
}
