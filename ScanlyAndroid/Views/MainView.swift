import SwiftUI

private struct TabSpec {
    let label: String
    let icon: String
}

/// The four tabs with the Material navigation bar under them.
@MainActor
struct MainView: View {
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter
    @State private var selectedTab = 0
    @State private var query = ""
    @State private var wantScan = false
    @State private var wantPick = false

    private let tabs = [
        TabSpec(label: "Home", icon: "house.fill"),
        TabSpec(label: "Tools", icon: "wrench.fill"),
        TabSpec(label: "Favorites", icon: "star.fill"),
        TabSpec(label: "Settings", icon: "gearshape.fill"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            bar
        }
        .ignoresSafeArea(.keyboard)
        .pageSources(scan: $wantScan, pick: $wantPick) { images, source in
            createDoc(images, source: source)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case 0:
            HomeTab(query: $query, startScan: { wantScan = true }, pickImages: { wantPick = true })
        case 1:
            ToolsTab(startScan: { wantScan = true }, pickImages: { wantPick = true })
        case 2:
            FavoritesTab()
        default:
            SettingsTab()
        }
    }

    /// Copies scanned or imported pictures into storage as a new document, then opens it.
    private func createDoc(_ images: [Data], source: String) {
        let docId = repo.createDocFromPictures(images, source: source)
        router.push(.doc(docId))
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(0..<tabs.count, id: \.self) { index in
                barItem(index)
            }
        }
        .frame(height: 80)
        .background(Palette.surfaceContainer.ignoresSafeArea(edges: .bottom))
    }

    private func barItem(_ index: Int) -> some View {
        let tab = tabs[index]
        let selected: Bool = selectedTab == index
        return Button {
            selectedTab = index
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.icon)
                    .font(.system(size: 19))
                    .foregroundStyle(selected ? Palette.onSurface : Palette.onSurfaceVariant)
                    .frame(width: 64, height: 32)
                    .background(selected ? Palette.secondaryContainer : Color.clear, in: Capsule())
                Text(tab.label)
                    .font(.system(size: 12, weight: selected ? .bold : .medium))
                    .foregroundStyle(selected ? Palette.onSurface : Palette.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("tab-\(tab.label)")
    }
}

@MainActor
struct HomeTab: View {
    @Binding var query: String
    let startScan: () -> Void
    let pickImages: () -> Void
    @EnvironmentObject private var repo: DocRepository

    private var emptyMessage: String {
        let blank: Bool = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return blank ? "No documents yet.\nTap Scan to get started." : "No documents match \"\(query)\"."
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                OutlinedField(placeholder: "Search documents", icon: "magnifyingglass", text: $query, id: "searchField")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                DocGridView(items: repo.observeDocs(query: query), emptyMessage: emptyMessage)
            }
            floatingButtons
        }
    }

    private var floatingButtons: some View {
        VStack(alignment: .trailing, spacing: 12) {
            Button(action: pickImages) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Palette.onPrimaryContainer)
                    .frame(width: 40, height: 40)
                    .background(Palette.primaryContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import from gallery")
            .accessibilityIdentifier("importFab")
            Button(action: startScan) {
                HStack(spacing: 12) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 20))
                    Text("Scan")
                        .font(Typo.labelLarge)
                }
                .foregroundStyle(Palette.onPrimaryContainer)
                .padding(.horizontal, 16)
                .frame(height: 56)
                .background(Palette.primaryContainer, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scan")
            .accessibilityIdentifier("scanFab")
        }
        .padding(16)
    }
}

@MainActor
struct FavoritesTab: View {
    @EnvironmentObject private var repo: DocRepository

    var body: some View {
        DocGridView(items: repo.favorites(),
                    emptyMessage: "No favorites yet.\nTap the star on a document to pin it here.")
    }
}
