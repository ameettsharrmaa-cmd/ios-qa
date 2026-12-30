import SwiftUI

/// The four tabs of the floating bar.
enum MainTab: Int, CaseIterable, Identifiable {
    case home
    case documents
    case favorites
    case settings

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .home: return "Home"
        case .documents: return "Documents"
        case .favorites: return "Favorites"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .documents: return "doc.text"
        case .favorites: return "star"
        case .settings: return "gearshape"
        }
    }
}

/// The four tabs with the floating, rounded tab bar over them.
@MainActor
struct MainView: View {
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    @State private var selectedTab = MainTab.home
    /// One search text for Home and Documents.
    @State private var query = ""
    @State private var request: PageRequest?

    private var queryIsBlank: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            BottomDock { bar }
        }
        .background(Palette.page.ignoresSafeArea())
        .ignoresSafeArea(.keyboard)
        .pageSources($request) { delivery in
            createDoc(delivery)
        }
        .onChange(of: query) { _, _ in
            // Typing in Home's search field shows the results: the Documents tab, with the same text.
            if selectedTab == .home && !queryIsBlank { selectedTab = .documents }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .home, .documents:
            library
        case .favorites:
            FavoritesTab()
        case .settings:
            SettingsTab()
        }
    }

    /// Home and Documents share one search field, so the keyboard stays up when typing on Home
    /// switches to Documents.
    private var library: some View {
        let onHome: Bool = selectedTab == .home
        return VStack(spacing: 0) {
            if onHome {
                HomeHeader(premium: prefs.isPremium, onPremium: { router.push(.paywall) })
            } else {
                DocumentsHeader(count: repo.docCount(), onNewScan: { request = .choose })
            }
            SearchField(text: $query)
                .padding(.horizontal, Metrics.side)
            if onHome {
                HomeBody(ask: { request = $0 },
                         showDocuments: { selectedTab = .documents })
            } else {
                DocListView(items: repo.observeDocs(query: query), emptyMessage: emptyMessage)
            }
        }
    }

    private var emptyMessage: String {
        queryIsBlank ? "No documents yet.\nTap + to start a scan." : "No documents match \"\(query)\"."
    }

    /// Copies scanned or imported pages into storage as a new document, then opens it.
    private func createDoc(_ delivery: PageDelivery) {
        let docId = repo.createDocFromPictures(delivery.images, source: delivery.source, name: delivery.name)
        router.push(.doc(docId))
    }

    private var bar: some View {
        HStack(spacing: 0) {
            barItem(.home)
            barItem(.documents)
            scanButton
            barItem(.favorites)
            barItem(.settings)
        }
        .floatingBar(height: 68)
    }

    /// The round blue button in the middle of the bar: a new scan from any tab.
    private var scanButton: some View {
        Button {
            request = .camera
        } label: {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 58, height: 58)
                .background(Brand.gradient, in: Circle())
                .overlay(Circle().stroke(Color.white, lineWidth: 4))
                .shadow(color: Palette.blue.opacity(0.35), radius: 8, y: 4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .offset(y: -16)
        .padding(.horizontal, 2)
        .accessibilityLabel("New scan")
        .accessibilityIdentifier("barScan")
    }

    private func barItem(_ tab: MainTab) -> some View {
        let selected: Bool = selectedTab == tab
        let color: Color = selected ? Palette.blueDark : Palette.ink2
        return Button {
            selectedTab = tab
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.icon)
                    .font(.system(size: 20, weight: selected ? .semibold : .medium))
                    .frame(height: 24)
                Text(tab.label)
                    .font(Typo.tabLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("tab-\(tab.label)")
    }
}

/// Top of Home: the mark, the name with a short line under it, and the Premium pill.
@MainActor
struct HomeHeader: View {
    let premium: Bool
    let onPremium: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            BrandMark(side: 48)
            VStack(alignment: .leading, spacing: 2) {
                BrandName()
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("homeTitle")
                Text("Paper to PDF")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.ink2)
                    .accessibilityIdentifier("homeTagline")
            }
            Spacer(minLength: 8)
            pill
        }
        .padding(.horizontal, Metrics.side)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    /// Free: a button to the paywall. Premium: the same pill in light blue, as a sign that it is on.
    @ViewBuilder
    private var pill: some View {
        if LaunchSetup.allFree {
            EmptyView()
        } else if premium {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .accessibilityHidden(true)
                Text("Premium")
                    .font(Typo.metaStrong)
                    .accessibilityLabel("Scanly Premium is active")
                    .accessibilityIdentifier("homePremiumActive")
            }
            .foregroundStyle(Palette.blueDark)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Palette.blueLight, in: Capsule())
        } else {
            Button(action: onPremium) {
                HStack(spacing: 6) {
                    Image(systemName: "star")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.gold)
                    Text("Premium")
                        .font(Typo.metaStrong)
                        .foregroundStyle(Color.white)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Palette.ink, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Upgrade to Premium")
            .accessibilityIdentifier("homePremium")
        }
    }
}

/// Top of Documents: title, how many files, and the "+" button that starts a scan.
@MainActor
struct DocumentsHeader: View {
    let count: Int
    let onNewScan: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Documents")
                    .font(Typo.screenTitle)
                    .tracking(-0.5)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("documentsTitle")
                Text(ScanFormat.filesText(count))
                    .font(Typo.meta)
                    .foregroundStyle(Palette.ink2)
                    .accessibilityIdentifier("docCount")
            }
            Spacer(minLength: 8)
            Button(action: onNewScan) {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 48, height: 48)
                    .background(Palette.blue, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New scan")
            .accessibilityIdentifier("scanFab")
        }
        .padding(.horizontal, Metrics.side)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}

@MainActor
struct FavoritesTab: View {
    @EnvironmentObject private var repo: DocRepository

    var body: some View {
        let items = repo.favorites()
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Favorites")
                    .font(Typo.screenTitle)
                    .tracking(-0.5)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("favoritesTitle")
                Text(ScanFormat.starredText(items.count))
                    .font(Typo.meta)
                    .foregroundStyle(Palette.ink2)
                    .accessibilityIdentifier("favCount")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.side)
            .padding(.top, 8)
            .padding(.bottom, 14)
            DocListView(items: items,
                        emptyMessage: "No favorites yet.\nTap the star on a document to pin it here.",
                        hint: "Tap the star on a document to pin it here.",
                        topPadding: 0)
        }
    }
}
