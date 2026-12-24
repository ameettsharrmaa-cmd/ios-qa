import SwiftUI

enum HomeRoute: Hashable {
    case history
    case settings
    case dictionary
    case keyboardSetup
    case entry(UUID)
}

@MainActor
struct HomeView: View {
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var history: FlowHistoryStore
    @EnvironmentObject var dictionary: DictionaryStore
    @EnvironmentObject var usage: UsageStore
    @EnvironmentObject var polisher: FlowPolisher
    @EnvironmentObject var dictation: DictationController
    @EnvironmentObject var launch: DictationLaunch

    @AppStorage("autoCopy") private var autoCopy = true
    @AppStorage("defaultStyle") private var defaultStyleRaw = FlowStyle.clean.rawValue

    @State private var path: [HomeRoute] = []
    @State private var showPaywall = false
    @State private var showPolishText = false
    @State private var editing = false
    @State private var toast: String?
    @State private var successTick = 0

    private var style: FlowStyle {
        let s = FlowStyle(rawValue: defaultStyleRaw) ?? .clean
        return (s.isPro && !pro.isPro) ? .clean : s
    }

    private var context: PolishContext {
        PolishContext(isPro: pro.isPro, terms: dictionary.terms, polisher: polisher, history: history, usage: usage)
    }

    /// Full-screen while listening, and while the first result is being written.
    private var onStage: Bool {
        dictation.phase == .listening || (dictation.phase == .polishing && dictation.current == nil)
    }

    private var heroTitle: String {
        if dictation.current == nil { return "Just talk" }
        return dictation.limitHit ? "Your words" : "All neat"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                if onStage {
                    TalkStage(dictation: dictation, style: style, isPro: pro.isPro,
                              onStyle: { pick($0) }, onStop: { toggleRecording() })
                } else {
                    page
                }
            }
            .navigationTitle("SayNeat")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: HomeRoute.self) { destination($0) }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .sheet(isPresented: $showPolishText) {
                PolishTextView(initialStyle: style) { text, chosen in
                    Task { await polishTyped(text, style: chosen) }
                }
            }
            .sheet(isPresented: $editing) { editSheet }
            .toast($toast)
            .sensoryFeedback(.success, trigger: successTick)
            .sensoryFeedback(.impact, trigger: dictation.phase == .listening)
            .onAppear { startIfLaunchRequested() }
            .onChange(of: launch.pending) { _, _ in startIfLaunchRequested() }
            .onChange(of: dictation.phase) { _, _ in startIfLaunchRequested() }
            .onChange(of: dictation.endedByItself) { _, ended in
                if ended && dictation.phase == .listening { toggleRecording() }
            }
        }
    }

    @ViewBuilder private func destination(_ route: HomeRoute) -> some View {
        switch route {
        case .history: HistoryView(path: $path)
        case .settings: SettingsView(path: $path)
        case .dictionary: DictionaryView()
        case .keyboardSetup: KeyboardSetupView()
        case .entry(let id): EntryDetailView(id: id)
        }
    }

    @ViewBuilder private var editSheet: some View {
        if let entry = dictation.current {
            EditTextSheet(title: "Edit Text", text: entry.polished) { newText in
                dictation.saveEdit(newText, history: history)
                toast = "Saved"
            }
        }
    }

    // MARK: Sections

    private var page: some View {
        HeroPage {
            KitHero(eyebrow: "SayNeat", title: heroTitle) {
                heroButtons
            } extra: {
                talkArea
            }
        } content: {
            if let entry = dictation.current {
                result(entry)
            } else {
                startContent
            }
        }
    }

    private var heroButtons: some View {
        HStack(spacing: 8) {
            Button { showPaywall = true } label: { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
                .accessibilityLabel(pro.isPro ? "SayNeat Pro" : "Upgrade to Pro")
                .accessibilityIdentifier("crownButton")
            Button { path.append(.history) } label: { KitHeroIcon(systemName: "clock.arrow.circlepath") }
                .accessibilityLabel("History")
                .accessibilityIdentifier("historyButton")
            Button { path.append(.settings) } label: { KitHeroIcon(systemName: "gearshape") }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("settingsButton")
        }
        .buttonStyle(.plain)
    }

    /// Huge button on the start page, a small one beside the result.
    @ViewBuilder private var talkArea: some View {
        if dictation.current == nil {
            VStack(spacing: 14) {
                talkButton(size: 108)
                Text("Tap and talk. Ums are fine.")
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 14) {
                talkButton(size: 54)
                Text("Talk again").font(.headline)
                Spacer(minLength: 0)
            }
        }
    }

    private func talkButton(size: CGFloat) -> some View {
        TalkButton(isListening: false, isBusy: dictation.phase == .polishing, level: 0, size: size) { toggleRecording() }
    }

    @ViewBuilder private var startContent: some View {
        KitSectionTitle("Write it as")
        StyleTiles(selected: style, isPro: pro.isPro) { pick($0) }
        if let last = history.entries.first {
            KitSectionTitle("Last time")
            Button { path.append(.entry(last.id)) } label: {
                MessyNeatCard(raw: last.raw, neat: last.polished, neatLines: 4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lastEntry")
        } else {
            KitSectionTitle("Messy in, neat out")
            MessyNeatCard(raw: NeatExample.raw, neat: NeatExample.neat(style))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("neatExample")
        }
        tools
        meter
    }

    private var tools: some View {
        HStack(alignment: .top, spacing: 12) {
            Button { showPolishText = true } label: {
                KitTile(systemName: "text.badge.checkmark", title: "Tidy up text", subtitle: "Paste or import")
            }
            .accessibilityIdentifier("polishTextButton")
            Button { path.append(.keyboardSetup) } label: {
                KitTile(systemName: "keyboard", title: "Keyboard", subtitle: "Use in any app")
            }
            .accessibilityIdentifier("homeKeyboardButton")
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var meter: some View {
        if !pro.isPro {
            UsageMeter(used: usage.used, resetDate: usage.resetDate).kitCard()
        }
    }

    @ViewBuilder private func result(_ entry: DictationEntry) -> some View {
        ResultCard(entry: entry,
                   limitHit: dictation.limitHit,
                   isBusy: dictation.phase == .polishing,
                   isPro: pro.isPro,
                   onStyle: { pick($0) },
                   onCopy: { copy(entry.polished) },
                   onEdit: { editing = true },
                   onNew: { dictation.clear() },
                   onUpgrade: { showPaywall = true })
        meter
    }

    // MARK: Actions

    private func toggleRecording() {
        if dictation.phase == .listening {
            Task {
                let outcome = await dictation.stop(style: style, context: context)
                handle(outcome)
            }
        } else {
            Task {
                let terms = pro.isPro ? PersonalDictionary.contextualStrings(dictionary.terms) : []
                if let error = await dictation.start(contextualStrings: terms) { toast = error }
            }
        }
    }

    private func pick(_ chosen: FlowStyle) {
        if chosen.isPro && !pro.isPro {
            showPaywall = true
            return
        }
        defaultStyleRaw = chosen.rawValue
        guard let entry = dictation.current, dictation.phase == .done, entry.style != chosen || dictation.limitHit else { return }
        Task {
            let outcome = await dictation.polish(raw: dictation.editedText ?? entry.raw, style: chosen, context: context,
                                                 replacing: history.entry(entry.id))
            handle(outcome)
        }
    }

    private func polishTyped(_ text: String, style chosen: FlowStyle) async {
        let outcome = await dictation.polish(raw: text, style: chosen, context: context, replacing: nil)
        handle(outcome)
    }

    private func handle(_ outcome: DictationController.Outcome) {
        switch outcome {
        case .polished(let entry):
            successTick += 1
            if autoCopy {
                Clipboard.copy(entry.polished)
                toast = "Copied to clipboard"
            }
        case .empty:
            toast = "Didn't catch that. Try again."
        case .limitReached:
            showPaywall = true
        case .failed(let message):
            toast = message
        }
    }

    private func copy(_ text: String) {
        Clipboard.copy(text)
        successTick += 1
        toast = "Copied to clipboard"
    }

    private func startIfLaunchRequested() {
        // While a text is being polished the request waits until that is done.
        guard launch.pending, dictation.phase != .polishing else { return }
        launch.pending = false
        guard !launch.isTyping, dictation.phase != .listening else { return }
        path = []
        showPaywall = false
        showPolishText = false
        toggleRecording()
    }
}
