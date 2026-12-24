import SwiftUI

@MainActor
struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var pro: ProStore
    @State private var favoritesOnly = false
    @State private var confirmClear = false
    @State private var deleting: TranslationEntry?

    private var shown: [TranslationEntry] {
        favoritesOnly ? history.favorites : history.visible(isPro: pro.isPro)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                KitSheet {
                    HStack(spacing: 8) {
                        chip("All", false, "filterAll")
                        chip("Favorites", true, "filterFavorites")
                    }
                    list
                    lockedRow
                }
            }
            .padding(.bottom, 16)
        }
        .background(Kit.page)
        .alert("Clear history?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { history.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Favorites stay. This can't be undone.")
        }
        .alert("Delete this translation?", isPresented: deleteShown, presenting: deleting) { entry in
            Button("Delete", role: .destructive) { history.delete(entry.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This can't be undone.")
        }
    }

    private var deleteShown: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var hero: some View {
        let count = history.entries.count
        let stars = history.favorites.count
        return KitHero(eyebrow: "PocketLingua", title: "History",
                       subtitle: "\(count) \(count == 1 ? "translation" : "translations"), \(stars) starred") {
            Button { confirmClear = true } label: { KitHeroIcon(systemName: "trash") }
                .disabled(count == stars)
                .opacity(count == stars ? 0.5 : 1)
                .accessibilityLabel("Clear history")
                .accessibilityIdentifier("clearHistory")
        }
    }

    private func chip(_ title: String, _ value: Bool, _ id: String) -> some View {
        Button { favoritesOnly = value } label: { KitChip(title: title, selected: favoritesOnly == value).frame(minHeight: 44) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(favoritesOnly == value ? [.isSelected] : [])
            .accessibilityIdentifier(id)
    }

    @ViewBuilder private var list: some View {
        if shown.isEmpty {
            KitEmpty(systemName: favoritesOnly ? "star" : "clock",
                     title: favoritesOnly ? "No favorites yet" : "Nothing here yet",
                     message: favoritesOnly ? "Tap the star on a translation." : "Your translations will appear here.")
        } else {
            LazyVStack(spacing: 12) {
                ForEach(shown) { entry in
                    EntryRow(entry: entry)
                        .contextMenu {
                            Button { model.copy(entry.targetText) } label: { Label("Copy", systemImage: "doc.on.doc") }
                            Button(role: .destructive) { deleting = entry } label: { Label("Delete", systemImage: "trash") }
                        }
                }
            }
        }
    }

    @ViewBuilder private var lockedRow: some View {
        let hidden = history.hiddenCount(isPro: pro.isPro)
        if hidden > 0 && !favoritesOnly {
            Button { model.showPaywall = true } label: {
                HStack(spacing: 12) {
                    KitIconBox(systemName: "lock.fill", size: 40)
                    Text("\(hidden) older with Pro").font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                    Spacer()
                }
                .kitCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("olderLocked")
        }
    }
}

@MainActor
struct EntryView: View {
    let id: UUID
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var speech: SpeechOutput
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            if let entry = history.entry(id) {
                VStack(spacing: 14) {
                    original(entry)
                    ResultCard(entry: entry)
                    Label("\(entry.kind.label), \(entry.createdAt.formatted(date: .abbreviated, time: .shortened))",
                          systemImage: entry.kind.icon)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
        }
        .background(Kit.page)
        .navigationTitle("Translation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Delete")
                    .accessibilityIdentifier("deleteEntry")
            }
        }
        .alert("Delete this translation?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                dismiss()
                history.delete(id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone.")
        }
        .onDisappear { speech.stop() }
    }

    private func original(_ entry: TranslationEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                LangBadge(id: entry.sourceID, size: 32)
                Text(LanguageNames.name(entry.sourceID)).font(.subheadline.weight(.semibold))
                Spacer()
                SpeakButton(text: entry.sourceText, languageID: entry.sourceID, key: "original")
            }
            Text(entry.sourceText)
                .font(.title3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("originalText")
        }
        .kitCard(padding: 18)
    }
}
