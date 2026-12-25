import SwiftUI

@MainActor
struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var learn: LearnModel
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var pro: ProStore

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                KitSheet {
                    if learn.dueCount > 0 { reviewCard }
                    KitSectionTitle("Translate")
                    if model.languagesLoaded && model.languages.isEmpty {
                        ErrorCard(message: TranslateFailure.unavailable.localizedDescription)
                    } else {
                        LanguageBar().kitCard()
                    }
                    tiles
                    QuotaLabel(remaining: model.remainingToday, limit: FreePlan.dailyTranslations)
                    recent
                }
            }
            .padding(.bottom, 16)
        }
        .background(Kit.page)
        .onAppear {
            model.refreshQuota()
            learn.refreshQuota()
        }
    }

    private var hero: some View {
        KitHero(eyebrow: "PocketLingua", title: "Mix & Learn", subtitle: "Say it your way. Pick up new words.") {
            if pro.isPro {
                Image(systemName: "crown.fill").frame(width: 44, height: 44).accessibilityLabel("Pro is active")
            } else {
                Button { model.showPaywall = true } label: { KitHeroIcon(systemName: "crown.fill") }
                    .accessibilityLabel("PocketLingua Pro")
                    .accessibilityIdentifier("proButton")
            }
        } extra: {
            VStack(spacing: 14) {
                MixPairBar(onBlue: true).kitGlass()
                HStack(spacing: 10) {
                    Button { model.open(.mix(listen: true)) } label: {
                        Label("Say a sentence", systemImage: "mic.fill")
                            .font(.headline)
                            .foregroundStyle(Kit.blue)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mixSpeakButton")
                    Button { model.open(.mix(listen: false)) } label: {
                        Image(systemName: "keyboard")
                            .font(.title3.weight(.semibold))
                            .frame(width: 60, height: 56)
                            .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Type a sentence")
                    .accessibilityIdentifier("mixTypeButton")
                }
            }
        }
    }

    private var reviewCard: some View {
        Button { model.open(.review) } label: {
            LinkCard(systemName: "rectangle.on.rectangle.angled", title: "Review",
                     subtitle: learn.dueCount == 1 ? "1 word is ready" : "\(learn.dueCount) words are ready")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("homeReview")
    }

    private var tiles: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            tile("character.cursor.ibeam", "Text", "Type or paste", "tile-text", .text)
            tile("waveform", "Voice", "Speak and hear it", "tile-voice", .voice)
            tile("camera.fill", "Camera", "Signs and menus", "tile-camera", .camera, isPro: true)
            tile("bubble.left.and.bubble.right.fill", "Conversation", "Two people", "tile-conversation", .conversation, isPro: true)
        }
    }

    private func tile(_ icon: String, _ title: String, _ subtitle: String, _ id: String, _ route: AppRoute,
                      isPro: Bool = false) -> some View {
        Button { model.open(route) } label: {
            KitTile(systemName: icon, title: title, subtitle: subtitle)
                .overlay(alignment: .topTrailing) {
                    if isPro && !pro.isPro {
                        Image(systemName: "crown.fill").font(.caption).foregroundStyle(Kit.blue).padding(14)
                            .accessibilityLabel("Pro")
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private var recent: some View {
        let entries = Array(history.entries.prefix(3))
        if !entries.isEmpty {
            HStack {
                KitSectionTitle("Recent")
                Button("See all") { model.tab = .history }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("seeAllButton")
            }
            ForEach(entries) { EntryRow(entry: $0) }
        }
    }
}
