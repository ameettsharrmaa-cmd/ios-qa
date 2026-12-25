import SwiftUI

/// Chooses among the voices already on the iPhone.
@MainActor
struct VoicesView: View {
    @EnvironmentObject var player: ListenPlayer
    @StateObject private var previewer = VoicePreviewer()
    @State private var groups: [EPVoiceGroup] = []
    @State private var isLoaded = false
    @State private var query = ""
    @State private var openGroups: Set<String> = []

    private var chosen: EPVoice? {
        groups.lazy.flatMap(\.voices).first { $0.id == player.voiceIdentifier }
    }

    private var visible: [EPVoiceGroup] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return groups }
        return groups.compactMap { group in
            if group.name.localizedStandardContains(q) { return group }
            let voices = group.voices.filter { $0.name.localizedStandardContains(q) }
            return voices.isEmpty ? nil : EPVoiceGroup(id: group.id, name: group.name, voices: voices)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                KitSheet {
                    search
                    automatic
                    if !isLoaded { ProgressView().frame(maxWidth: .infinity).padding(30) }
                    LazyVStack(spacing: 14) {
                        ForEach(visible) { group in groupCard(group) }
                    }
                    more
                }
            }
            .padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.immediately)
        .task { await load() }
        .onDisappear { previewer.stop() }
    }

    private var hero: some View {
        KitHero(eyebrow: "On this iPhone", title: "Voices") {
            ProCrown()
        } extra: {
            HStack(spacing: 14) {
                Image(systemName: "waveform.circle.fill").font(.system(size: 40)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chosen?.name ?? "Automatic").font(.headline).accessibilityIdentifier("currentVoice")
                    Text(chosen?.languageName ?? "Matches the language of each book").font(.caption).opacity(0.9)
                }
            }
            .kitGlass()
        }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search language or name", text: $query)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("voiceSearch")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var automatic: some View {
        Button { player.voiceIdentifier = "" } label: {
            HStack(spacing: 12) {
                KitIconBox(systemName: "globe", solid: player.voiceIdentifier.isEmpty)
                Text("Automatic").font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                Spacer(minLength: 0)
                if player.voiceIdentifier.isEmpty { check }
            }
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(player.voiceIdentifier.isEmpty ? [.isSelected] : [])
        .accessibilityIdentifier("voiceAutomatic")
    }

    private var check: some View {
        Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Kit.blue).accessibilityHidden(true)
    }

    // MARK: Languages

    private func groupCard(_ group: EPVoiceGroup) -> some View {
        let isOpen = openGroups.contains(group.id) || !query.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if openGroups.contains(group.id) { openGroups.remove(group.id) } else { openGroups.insert(group.id) }
            } label: {
                HStack {
                    Text(group.name).font(.headline).foregroundStyle(Color.primary)
                    Spacer(minLength: 8)
                    Text("\(group.voices.count)").font(.subheadline).foregroundStyle(.secondary)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.footnote.weight(.bold))
                        .foregroundStyle(Kit.blue)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.name), \(group.voices.count) voices")
            .accessibilityValue(isOpen ? "Open" : "Closed")
            .accessibilityIdentifier("voiceGroup")
            if isOpen {
                ForEach(group.voices) { voice in
                    Divider()
                    row(voice)
                }
            }
        }
        .kitCard()
    }

    private func row(_ voice: EPVoice) -> some View {
        let selected = voice.id == player.voiceIdentifier
        return HStack(spacing: 10) {
            Button { player.pause(); previewer.play(voice) } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Kit.blue)
                    .frame(width: 44, height: 44)
                    .background(Kit.tint, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview \(voice.name)")
            .accessibilityIdentifier("voicePreview")
            Button {
                previewer.stop()
                Haptics.tap()
                player.voiceIdentifier = voice.id
            } label: {
                HStack(spacing: 8) {
                    Text(voice.name).font(.body).foregroundStyle(Color.primary)
                    if !voice.edition.isEmpty { tag(voice.edition) }
                    if voice.isNovelty { tag("Novelty") }
                    Spacer(minLength: 0)
                    if selected { check }
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            .accessibilityIdentifier("voiceRow")
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(Kit.blue)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Kit.tint, in: Capsule())
    }

    private var more: some View {
        Label("Download more voices in the iPhone's Settings, under Accessibility.", systemImage: "info.circle")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
    }

    private func load() async {
        let found = await Task.detached(priority: .userInitiated) { VoiceCatalog.groups() }.value
        groups = found
        isLoaded = true
        if openGroups.isEmpty, let first = found.first { openGroups = [first.id] }
    }
}
