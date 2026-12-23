import SwiftUI

@MainActor
struct HomeView: View {
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var usage: UsageMeter
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [AppRoute] = []
    @State private var paywall: PaywallRequest?
    @State private var attach: AttachKind?
    @State private var showPhotoChoice = false
    @State private var availability: AIAvailability = EngineFactory.currentAvailability()
    @State private var toast: String?
    @State private var question = ""
    @FocusState private var askFocused: Bool

    var body: some View {
        NavigationStack(path: $path) {
            page
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: AppRoute.self) { route in destination(route) }
                .sheet(item: $paywall) { request in PaywallView(reason: request.reason) }
                .modifier(AttachmentPickers(kind: $attach, onResult: handleAttachment))
                .confirmationDialog("Ask about a photo", isPresented: $showPhotoChoice, titleVisibility: .visible) {
                    Button("Take Photo") { attach = AttachKind.cameraOrLibrary }
                    Button("Choose from Library") { attach = .library }
                    Button("Cancel", role: .cancel) {}
                }
                .toast($toast)
                .alert("Couldn't save your chats", isPresented: $store.saveFailed) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Your iPhone may be full. Free up some space, or your latest messages will be lost.")
                }
                .onAppear { usage.refresh() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        availability = EngineFactory.currentAvailability()
                        usage.refresh()
                        store.catchUp()
                    }
                }
        }
    }

    private var page: some View {
        HeroScroll {
            KitHero(eyebrow: "Chat AI", title: "Ask away",
                    subtitle: "Private and offline. Runs on your iPhone.") {
                heroButtons
            } extra: {
                AskPanel(question: $question, focused: $askFocused, isPro: pro.isPro,
                         remaining: usage.remaining, limit: usage.limit, onGo: ask)
            }
        } content: {
            if !availability.isAvailable { availabilityCard }
            sourceRow
            assistantsSection
            recentSection
        }
    }

    @ViewBuilder
    private func destination(_ route: AppRoute) -> some View {
        switch route {
        case .chat(let id):
            ChatView(thread: thread(id), store: store)
        case .ask(let id, let text):
            ChatView(thread: thread(id), store: store, question: text)
        case .assistants:
            AssistantsView { startChat($0) }
        case .history:
            HistoryView()
        }
    }

    private func thread(_ id: UUID) -> ChatThread {
        store.thread(id) ?? store.draft(id) ?? ChatThread(id: id)
    }

    // MARK: Sections

    private var heroButtons: some View {
        HStack(spacing: 10) {
            Button { path.append(.history) } label: { KitHeroIcon(systemName: "clock.arrow.circlepath") }
                .accessibilityLabel("History")
                .accessibilityIdentifier("historyButton")
            Button { paywall = PaywallRequest(reason: nil) } label: { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
                .accessibilityLabel(pro.isPro ? "Pro" : "Go Pro")
                .accessibilityIdentifier("proButton")
        }
        .buttonStyle(.plain)
    }

    private var availabilityCard: some View {
        HStack(alignment: .top, spacing: 12) {
            KitIconBox(systemName: availability.icon, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(availability.title).font(.headline)
                Text(availability.message).font(.footnote).foregroundStyle(.secondary)
                Button { availability = EngineFactory.currentAvailability() } label: {
                    Text("Check Again")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Kit.blue)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .kitCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("availabilityCard")
    }

    private var sourceRow: some View {
        HStack(spacing: 10) {
            sourceTile("Ask a File", icon: "doc.text.magnifyingglass", id: "askFileButton") { attach = .file }
            sourceTile("Paste Text", icon: "doc.on.clipboard", id: "pasteTextButton") { attach = .paste }
            sourceTile("Photo Text", icon: "text.viewfinder", id: "photoTextButton") { showPhotoChoice = true }
        }
    }

    private func sourceTile(_ title: String, icon: String, id: String, _ run: @escaping () -> Void) -> some View {
        Button {
            guard pro.isPro else {
                paywall = PaywallRequest(reason: PaywallRequest.attachments)
                return
            }
            run()
        } label: {
            VStack(spacing: 8) {
                KitIconBox(systemName: icon, size: 44)
                    .overlay(alignment: .topTrailing) {
                        if !pro.isPro { ProBadge().offset(x: 9, y: -7) }
                    }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private var assistantsSection: some View {
        header("Start with", more: "All \(AssistantTemplate.all.count)", id: "allAssistantsButton") {
            path.append(.assistants)
        }
        StarterGrid(templates: AssistantTemplate.featured, isPro: pro.isPro, open: open)
    }

    @ViewBuilder
    private var recentSection: some View {
        if store.threads.isEmpty {
            KitSectionTitle("Recent").padding(.top, 6)
            HStack(spacing: 12) {
                KitIconBox(systemName: "lock.fill", solid: false, size: 44)
                Text("Your chats are saved on this iPhone and show up here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .kitCard()
        } else {
            header("Recent", more: "See All", id: "seeAllButton") { path.append(.history) }
            ForEach(store.threads.prefix(3)) { thread in
                NavigationLink(value: AppRoute.chat(thread.id)) {
                    ThreadRow(thread: thread)
                        .foregroundStyle(Color.primary)
                        .kitCard()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("recentRow")
            }
        }
    }

    private func header(_ title: String, more: String, id: String, _ run: @escaping () -> Void) -> some View {
        HStack {
            KitSectionTitle(title)
            Button(action: run) {
                Text(more)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Kit.blue)
                    .lineLimit(1)
                    .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
        }
    }

    // MARK: Actions

    /// With text: opens a chat that sends it. Without: opens an empty chat.
    private func ask() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            askFocused = false
            startChat(AssistantTemplate.general)
            return
        }
        guard usage.canSend(isPro: pro.isPro) else {
            paywall = PaywallRequest(reason: PaywallRequest.dailyLimit(usage.limit))
            return
        }
        askFocused = false
        let id = store.makeDraft(templateID: AssistantTemplate.general.id)
        path.append(.ask(id, text))
        // Without a model nothing is sent, so keep the text here too.
        if EngineFactory.currentAvailability().isAvailable { question = "" }
    }

    private func open(_ template: AssistantTemplate) {
        guard !template.isPro || pro.isPro else {
            paywall = PaywallRequest(reason: PaywallRequest.assistant(template.name))
            return
        }
        startChat(template)
    }

    private func startChat(_ template: AssistantTemplate) {
        let id = store.makeDraft(templateID: template.id)
        path.append(.chat(id))
    }

    private func handleAttachment(_ result: AttachmentResult) {
        switch result {
        case .text(let title, let text):
            let id = store.makeDraft(templateID: AssistantTemplate.general.id, documentTitle: title, documentText: text)
            // Let the paste sheet or camera finish dismissing before pushing the chat.
            Task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                path.append(.chat(id))
            }
        case .failure(let message):
            toast = message
        }
    }
}

/// The big question field in the hero, with today's free messages and one round button:
/// it opens an empty chat, or sends the question once something is typed.
struct AskPanel: View {
    @Binding var question: String
    var focused: FocusState<Bool>.Binding
    let isPro: Bool
    let remaining: Int
    let limit: Int
    let onGo: () -> Void

    private var hasText: Bool { !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var usageText: String {
        isPro ? "Pro: unlimited messages" : "\(remaining) of \(limit) free messages left today"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Ask anything", text: $question, prompt: Text("Ask anything").foregroundColor(.secondary), axis: .vertical)
                .font(.title3)
                .foregroundStyle(Color.primary)
                .tint(Kit.blue)
                .lineLimit(2...6)
                .focused(focused)
                .accessibilityIdentifier("askField")
            HStack(alignment: .bottom, spacing: 10) {
                usagePill
                Spacer(minLength: 0)
                Button(action: onGo) { RoundActionIcon(systemName: hasText ? "arrow.up" : "plus.bubble.fill") }
                    .buttonStyle(.plain)
                    .accessibilityLabel(hasText ? "Send" : "New Chat")
                    .accessibilityIdentifier("newChatButton")
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
    }

    private var usagePill: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !isPro {
                HStack(spacing: 4) {
                    ForEach(0..<limit, id: \.self) { index in
                        Capsule()
                            .fill(index < remaining ? Kit.blue : Kit.tint)
                            .frame(maxWidth: 14)
                            .frame(height: 5)
                    }
                }
            }
            Text(usageText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.secondary)
                .lineLimit(2)
        }
        .padding(.bottom, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(usageText)
        .accessibilityIdentifier("usagePill")
    }
}

private struct HeroBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Scrolling hero + sheet. Once the hero has scrolled away a blue strip stays behind the
/// status bar, so the clock never sits on top of cards.
struct HeroScroll<Hero: View, Content: View>: View {
    let hero: Hero
    let content: Content
    @State private var heroGone = false

    init(@ViewBuilder hero: () -> Hero, @ViewBuilder content: () -> Content) {
        self.hero = hero()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero.background(heroReader)
                KitSheet { content }
            }
            .padding(.bottom, 24)
        }
        .coordinateSpace(name: "heroScroll")
        .onPreferenceChange(HeroBottomKey.self) { bottom in heroGone = bottom < 30 }
        .scrollDismissesKeyboard(.interactively)
        .background(Kit.page.ignoresSafeArea())
        .overlay(alignment: .top) {
            if heroGone {
                Color.clear.frame(height: 0).background(Kit.blue, ignoresSafeAreaEdges: .top)
            }
        }
    }

    private var heroReader: some View {
        GeometryReader { geo in
            Color.clear.preference(key: HeroBottomKey.self, value: geo.frame(in: .named("heroScroll")).maxY)
        }
    }
}
