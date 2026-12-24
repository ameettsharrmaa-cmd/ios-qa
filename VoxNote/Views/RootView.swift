import SwiftUI
import UniformTypeIdentifiers

enum AppTab: Hashable { case home, folders, search, settings }
enum Route: Hashable { case recording(UUID), folder(UUID) }

/// Four tabs in one navigation stack, with the record button in the middle of the bar.
struct RootView: View {
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var audio: AudioEngine
    @EnvironmentObject var recorder: VoiceRecorder
    @AppStorage("liveText") private var liveText = true
    @State private var path: [Route] = []
    @State private var tab: AppTab = .home
    @State private var folderID: UUID?
    @State private var query = ""
    @State private var showRecorder = false
    @State private var showImporter = false
    @State private var showPaywall = false
    @State private var micDenied = false
    @State private var importFailed = false

    private static let tabs: [KitTab<AppTab>] = [
        KitTab(.home, "Home", "house.fill"),
        KitTab(.folders, "Folders", "folder.fill"),
        KitTab(.search, "Search", "magnifyingglass"),
        KitTab(.settings, "Settings", "gearshape.fill"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            tabContent
                .background(Kit.page.ignoresSafeArea())
                .safeAreaInset(edge: .bottom, spacing: 0) { bar }
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { destination($0) }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .fullScreenCover(isPresented: $showRecorder) {
            RecorderView(folderID: folderID) { newID in
                showRecorder = false
                if let newID { path.append(.recording(newID)) }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { importAudio($0) }
        .alert("Microphone access needed", isPresented: $micDenied) {
            Button("Open Settings") { SystemSettings.open() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Allow microphone access in Settings to record.") }
        .alert("Couldn't import this file", isPresented: $importFailed) {
            Button("OK", role: .cancel) {}
        }
        .alert("Couldn't save your changes", isPresented: $store.saveFailed) {
            Button("OK", role: .cancel) {}
        } message: { Text("Your iPhone may be full. Free up some space. Your audio files are safe.") }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .home:
            HomeView(folderID: $folderID, onImport: tapImport, onPro: { showPaywall = true })
        case .folders:
            FoldersView()
        case .search:
            SearchView(query: $query)
        case .settings:
            SettingsView(onPro: { showPaywall = true })
        }
    }

    private var bar: some View {
        KitTabBar(tabs: Self.tabs, selection: $tab, actionIcon: "mic.fill", actionLabel: "Record",
                  actionID: "recordButton", action: startRecording)
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .recording(let id): RecordingDetailView(id: id)
        case .folder(let id): FolderView(id: id)
        }
    }

    private func tapImport() {
        if pro.isPro { showImporter = true } else { showPaywall = true }
    }

    private func importAudio(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let r = store.importFile(url) else {
            importFailed = true
            return
        }
        path.append(.recording(r.id))
        Task { await store.measureLevels() }
    }

    private func startRecording() {
        audio.stopPlayback()
        Task {
            if recorder.isMock {
                showRecorder = true
                return
            }
            guard await VoiceRecorder.requestMicrophone() else {
                micDenied = true
                return
            }
            // Asked before the recording starts, so the question can't cover it. "No" only turns live text off.
            if liveText { _ = await Transcriber.authorize() }
            showRecorder = true
        }
    }
}

enum SystemSettings {
    @MainActor
    static func open() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

// MARK: Home

struct HomeView: View {
    @Binding var folderID: UUID?
    let onImport: () -> Void
    let onPro: () -> Void
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var pro: ProStore
    @State private var newFolder = false

    private var shown: [Recording] {
        guard let folderID else { return store.recordings }
        return store.items(in: folderID)
    }

    private var counts: String {
        let all = store.recordings.count
        guard all > 0 else { return "Tap the mic to start" }
        let withText = store.recordings.filter { $0.spokenText != nil }.count
        return "\(Format.count(all, "recording")), \(withText) as text"
    }

    /// The newest recording's real waveform, or a plain pattern before the first one.
    private var heroBars: [CGFloat] {
        if let levels = store.recordings.first?.levels, !levels.isEmpty { return Format.bars(levels, count: 44) }
        return KitWaveform.shape(44, seed: 7)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                KitSheet {
                    chips
                    content
                }
            }
            .padding(.bottom, 16)
        }
        .sheet(isPresented: $newFolder) { FolderNameSheet(folder: nil) }
        .onChange(of: store.folders) { _, folders in
            if let id = folderID, !folders.contains(where: { $0.id == id }) { folderID = nil }
        }
    }

    private var hero: some View {
        KitHero(eyebrow: "VoxNote", title: "Your recordings", subtitle: counts, trailing: {
            HStack(spacing: 8) {
                Button(action: onImport) { KitHeroIcon(systemName: "square.and.arrow.down") }
                    .accessibilityLabel("Import audio")
                    .accessibilityIdentifier("importButton")
                Button(action: onPro) { KitHeroIcon(systemName: pro.isPro ? "checkmark.seal.fill" : "crown.fill") }
                    .accessibilityLabel(pro.isPro ? "VoxNote Pro is active" : "Go Pro")
                    .accessibilityIdentifier("goProButton")
            }
            .buttonStyle(.plain)
        }, extra: {
            KitWaveform(levels: heroBars, progress: store.recordings.isEmpty ? 0 : 1).frame(height: 54)
        })
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", id: nil)
                ForEach(store.folders) { chip($0.name, id: $0.id) }
                Button { newFolder = true } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Kit.blue)
                        .frame(width: 44, height: 38)
                        .background(Kit.tint, in: Capsule())
                        .contentShape(Capsule())
                }
                .accessibilityLabel("New folder")
                .accessibilityIdentifier("newFolderChip")
            }
            .buttonStyle(.plain)
            .padding(.vertical, 3)
        }
    }

    private func chip(_ title: String, id: UUID?) -> some View {
        Button { folderID = id } label: { KitChip(title: title, selected: folderID == id) }
            .accessibilityAddTraits(folderID == id ? [.isSelected] : [])
            .accessibilityIdentifier("folderChip-\(title)")
    }

    @ViewBuilder
    private var content: some View {
        if store.recordings.isEmpty {
            KitEmpty(systemName: "waveform", title: "No recordings yet",
                     message: "Tap the mic to record a meeting, lecture or idea.")
        } else if shown.isEmpty {
            KitEmpty(systemName: "folder", title: "This folder is empty",
                     message: "Record now, or move a recording here from its menu.")
        } else {
            RecordingList(recordings: shown)
        }
    }
}

// MARK: Search

struct SearchView: View {
    @Binding var query: String
    @EnvironmentObject var store: RecordingStore
    @FocusState private var focused: Bool

    private var results: [Recording] { store.recordings.filter { Format.matches($0, query: query) } }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(title: "Search", subtitle: "Titles, transcripts and to-dos", trailing: { EmptyView() }, extra: { field })
                KitSheet {
                    if results.isEmpty {
                        KitEmpty(systemName: "magnifyingglass", title: "Nothing found",
                                 message: store.recordings.isEmpty ? "Your recordings will show up here." : "Try another word.")
                    } else {
                        KitSectionTitle(Format.count(results.count, "recording"))
                        RecordingList(recordings: results)
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.secondary).accessibilityHidden(true)
            TextField("Search", text: $query)
                .foregroundStyle(Color.primary)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .focused($focused)
                .accessibilityIdentifier("searchField")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondary).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, query.isEmpty ? 14 : 2)
        .frame(minHeight: 50)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

// MARK: Settings

struct SettingsView: View {
    let onPro: () -> Void
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var pro: ProStore
    @AppStorage("liveText") private var liveText = true
    @State private var restoring = false

    private var storage: String { ByteCountFormatter.string(fromByteCount: store.storageUsed(), countStyle: .file) }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(title: "Settings", subtitle: pro.isPro ? "VoxNote Pro is active" : "Everything stays on your iPhone",
                        trailing: { EmptyView() })
                KitSheet {
                    if !pro.isPro { proCard }
                    KitSectionTitle("Recording")
                    recordingCard
                    KitSectionTitle("Library")
                    libraryCard
                    KitSectionTitle("About")
                    aboutCard
                }
            }
            .padding(.bottom, 16)
        }
    }

    private var proCard: some View {
        Button(action: onPro) {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crown.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text("VoxNote Pro").font(.headline).foregroundStyle(Color.primary)
                    Text("Free left: \(TranscriptQuota().remaining) transcripts, \(NotesQuota().remaining) summaries")
                        .font(.caption).foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Color.secondary)
            }
            .kitCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settingsPro")
    }

    private var recordingCard: some View {
        VStack(spacing: 12) {
            Toggle(isOn: $liveText) { SettingLabel(icon: "captions.bubble.fill", title: "Live text while recording") }
                .accessibilityIdentifier("liveTextToggle")
            Divider()
            LanguageMenu { SettingRow(icon: "globe", title: "Spoken language", value: $0) }
            Divider()
            Button { SystemSettings.open() } label: {
                SettingRow(icon: "mic.fill", title: "Microphone and speech access")
            }
        }
        .buttonStyle(.plain)
        .kitCard()
    }

    private var libraryCard: some View {
        VStack(spacing: 12) {
            SettingRow(icon: "waveform", title: "Recordings", value: store.recordings.count.formatted(), arrow: false)
            Divider()
            SettingRow(icon: "internaldrive.fill", title: "Audio on this iPhone", value: storage, arrow: false)
        }
        .kitCard()
    }

    private var aboutCard: some View {
        VStack(spacing: 12) {
            Button {
                restoring = true
                Task {
                    await pro.restore()
                    restoring = false
                    pro.restoreMessage = ProStore.restoreResult(isPro: pro.isPro)
                }
            } label: { SettingRow(icon: "arrow.clockwise", title: restoring ? "Restoring…" : "Restore purchases") }
                .disabled(restoring)
                .storeMessage($pro.restoreMessage)
            Divider()
            Link(destination: AppLinks.privacy) { SettingRow(icon: "hand.raised.fill", title: "Privacy Policy") }
            Divider()
            Link(destination: AppLinks.terms) { SettingRow(icon: "doc.text.fill", title: "Terms of Use") }
            Divider()
            SettingRow(icon: "info.circle.fill", title: "Version", value: version, arrow: false)
        }
        .buttonStyle(.plain)
        .kitCard()
    }
}

private struct SettingLabel: View {
    let icon: String
    let title: String
    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 36)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
        }
    }
}

private struct SettingRow: View {
    let icon: String
    let title: String
    var value = ""
    var arrow = true
    var body: some View {
        HStack(spacing: 8) {
            SettingLabel(icon: icon, title: title)
            Spacer(minLength: 0)
            if !value.isEmpty { Text(value).font(.subheadline).foregroundStyle(Color.secondary) }
            if arrow {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
