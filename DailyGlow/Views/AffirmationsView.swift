import SwiftUI

struct AffirmationsView: View {
    @EnvironmentObject var store: JournalStore
    @EnvironmentObject var pro: ProStore
    @State private var newText = ""
    @State private var showPaywall = false
    @State private var shown = DailyPick.affirmation(for: Date())

    private var all: [String] { store.customAffirmations + Content.affirmations }
    private var isFavorite: Bool { store.favoriteAffirmations.contains(shown) }

    var body: some View {
        List {
            PageTitle("Affirmations").glowRow()
            card.glowRow()
            KitSectionTitle("My affirmations").padding(.top, 6).glowRow()
            addField.glowRow()
            ForEach(store.customAffirmations, id: \.self) { text in
                Text(text).kitCard().glowRow()
            }
            .onDelete { idx in idx.map { store.customAffirmations[$0] }.forEach(store.removeAffirmation) }
            if !store.favoriteAffirmations.isEmpty { favorites }
        }
        .glowList()
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    /// The affirmation over the drawn sky, with its three actions.
    private var card: some View {
        VStack(spacing: 18) {
            Text(shown)
                .font(.title2.bold())
                .foregroundStyle(Sky.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 110)
                .accessibilityIdentifier("shownAffirmation")
            actions
        }
        .padding(.horizontal, 18)
        .padding(.top, 20)
        .padding(.bottom, 20)
        .background { SkyScene(ground: 110) }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var actions: some View {
        HStack(spacing: 14) {
            Button { store.toggleFavorite(shown) } label: {
                KitCircleIcon(systemName: isFavorite ? "heart.fill" : "heart")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Favorite")
            .accessibilityAddTraits(isFavorite ? .isSelected : [])
            .accessibilityIdentifier("favoriteButton")

            Button {
                withAnimation { shown = all.filter { $0 != shown }.randomElement() ?? shown }
            } label: {
                Label("Another one", systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 46)
                    .background(Kit.blue, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("nextAffirmationButton")

            ShareLink(item: shown) { KitCircleIcon(systemName: "square.and.arrow.up") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Share")
                .accessibilityIdentifier("shareAffirmationButton")
        }
    }

    private var addField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                TextField("Write your own affirmation", text: $newText)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("customAffirmationField")
                Button("Add", action: add)
                    .font(.headline)
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.borderless)
                    .disabled(newText.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("addAffirmationButton")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if !pro.isPro {
                Text("Custom affirmations are part of Daily Glow Pro.")
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 4)
            }
        }
    }

    private func add() {
        guard pro.isPro else { showPaywall = true; return }
        if store.addAffirmation(newText) { newText = "" }
    }

    @ViewBuilder private var favorites: some View {
        KitSectionTitle("Favorites").padding(.top, 6).glowRow()
        ForEach(Array(store.favoriteAffirmations).sorted(), id: \.self) { text in
            Button { withAnimation { shown = text } } label: {
                HStack(spacing: 12) {
                    Image(systemName: "heart.fill").foregroundStyle(Kit.blue).accessibilityHidden(true)
                    Text(text).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .kitCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("favoriteRow")
            .glowRow()
        }
    }
}
