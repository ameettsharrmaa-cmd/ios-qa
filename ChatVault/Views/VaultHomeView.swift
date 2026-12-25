import SwiftUI

struct VaultHomeActions {
    let open: (UUID) -> Void
    let importChat: () -> Void
    let howTo: () -> Void
    let settings: () -> Void
    let paywall: () -> Void
    let rename: (CVChatMeta) -> Void
    let delete: (CVChatMeta) -> Void
}

enum CVLibraryScope: String, CaseIterable, Identifiable {
    case all = "All"
    case favorites = "Favorites"
    var id: String { rawValue }
}

/// Vault tab: the vault door with what it holds, then one card per chat.
@MainActor
struct VaultHomeView: View {
    let actions: VaultHomeActions
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var lock: VaultLock
    @State private var scope: CVLibraryScope = .all

    private var totalMessages: Int { store.chats.reduce(0) { $0 + $1.messageCount } }

    private var visible: [CVChatMeta] {
        scope == .favorites ? store.chats.filter(\.isFavorite) : store.chats
    }

    var body: some View {
        CVHeroPage {
            KitHero(title: "Chat Vault", subtitle: "Private, on this iPhone") {
                heroButtons
            } extra: {
                doorPanel
            }
        } content: {
            if store.chats.isEmpty {
                emptyVault
            } else {
                chatShelf
                if !pro.isPro { proBanner }
            }
        }
    }

    private var heroButtons: some View {
        HStack(spacing: 10) {
            if !pro.isPro {
                Button(action: actions.paywall) { KitHeroIcon(systemName: "crown.fill") }
                    .accessibilityLabel("Go Pro")
                    .accessibilityIdentifier("proButton")
            }
            Button(action: actions.settings) { KitHeroIcon(systemName: "gearshape.fill") }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("settingsButton")
        }
        .buttonStyle(.plain)
    }

    private var doorPanel: some View {
        HStack(spacing: 18) {
            VaultDoor(size: 112, isOpen: !lock.enabled)
            VStack(alignment: .leading, spacing: 2) {
                Text(totalMessages.formatted())
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(totalMessages == 1 ? "message kept" : "messages kept").font(.subheadline).opacity(0.92)
                lockPill
            }
            Spacer(minLength: 0)
        }
    }

    private var lockPill: some View {
        Button(action: actions.settings) {
            Label(lock.enabled ? "Lock on" : "Lock off", systemImage: lock.enabled ? "lock.fill" : "lock.open.fill")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.2), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lock.enabled ? "Vault Lock is on" : "Vault Lock is off")
        .accessibilityHint("Opens settings")
        .accessibilityIdentifier("lockStatus")
    }

    private var emptyVault: some View {
        VStack(spacing: 12) {
            KitEmpty(systemName: "tray.and.arrow.down", title: "No chats yet",
                     message: "Import the .zip or .txt file your messaging app makes when you export a chat.")
            Button(action: actions.importChat) { Label("Import Chat", systemImage: "plus") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("emptyImportButton")
            Button("How to export a chat", action: actions.howTo)
                .buttonStyle(KitSecondaryButtonStyle())
                .accessibilityIdentifier("howToButton")
        }
    }

    @ViewBuilder private var chatShelf: some View {
        HStack(spacing: 8) {
            ForEach(CVLibraryScope.allCases) { s in
                Button { scope = s; Haptics.tap() } label: { KitChip(title: s.rawValue, selected: scope == s) }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .accessibilityAddTraits(scope == s ? [.isSelected] : [])
                    .accessibilityIdentifier("scope-\(s.rawValue)")
            }
            Spacer(minLength: 0)
            Text(CVFormat.counted(visible.count, "chat")).font(.footnote).foregroundStyle(.secondary)
        }
        if visible.isEmpty {
            KitEmpty(systemName: "heart", title: "No favorites yet", message: "Add one from the menu on a chat.")
        }
        LazyVStack(spacing: 14) {
            ForEach(visible) { chat in
                ChatCard(chat: chat, actions: actions)
            }
        }
    }

    private var proBanner: some View {
        Button(action: actions.paywall) {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crown.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Unlock Chat Vault Pro").font(.subheadline.weight(.semibold))
                    Text("Unlimited chats, media, stats, PDF").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("proBanner")
    }
}

/// One chat in the vault: who, the last message, and what the file really holds.
@MainActor
struct ChatCard: View {
    let chat: CVChatMeta
    let actions: VaultHomeActions
    @EnvironmentObject var store: ChatStore

    private var photos: Int { chat.photoCount ?? 0 }
    private var range: String { CVFormat.range(chat.firstDate, chat.lastDate) }
    private var span: String { CVFormat.span(chat.firstDate, chat.lastDate) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous) }

    private var spoken: String {
        var parts = [chat.title]
        if chat.isFavorite { parts.append("favorite") }
        parts.append(CVFormat.counted(chat.messageCount, "message"))
        parts.append(CVFormat.counted(photos, "photo"))
        parts.append("\(chat.participants.count) people")
        parts.append(range)
        return parts.joined(separator: ", ")
    }

    var body: some View {
        Button { actions.open(chat.id) } label: { face }
            .buttonStyle(.plain)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("chatRow")
            .contentShape(.contextMenuPreview, shape)
            .contextMenu { menu }
            .overlay(alignment: .topTrailing) { moreButton }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            HStack(spacing: 8) {
                metric(chat.messageCount, "Messages", "bubble.left.fill")
                metric(photos, "Photos", "photo.fill")
                metric(chat.participants.count, "People", "person.2.fill")
            }
            HStack(spacing: 7) {
                Image(systemName: "calendar").foregroundStyle(CVTheme.accent)
                Text(range).fontWeight(.semibold)
                Spacer(minLength: 4)
                Text(span).foregroundStyle(.secondary)
            }
            .font(.footnote)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .foregroundStyle(Color.primary)
        .kitCard()
        .contentShape(Rectangle())
    }

    private var header: some View {
        HStack(spacing: 12) {
            CVMonogram(name: chat.title, initials: chat.initials, size: 50)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(chat.title).font(.headline).lineLimit(1)
                    if chat.isFavorite {
                        Image(systemName: "heart.fill").font(.caption).foregroundStyle(CVTheme.accent)
                    }
                }
                Text(chat.lastPreview).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 36) // room for the menu button
        }
    }

    private func metric(_ value: Int, _ label: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.caption2).foregroundStyle(CVTheme.accent)
                Text(value.formatted()).font(.headline.monospacedDigit())
            }
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Kit.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var moreButton: some View {
        Menu { menu } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .padding(6)
        .accessibilityLabel("Options for \(chat.title)")
        .accessibilityIdentifier("chatOptions")
    }

    @ViewBuilder private var menu: some View {
        Button {
            store.toggleFavorite(chat.id)
            Haptics.tap()
        } label: {
            Label(chat.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                  systemImage: chat.isFavorite ? "heart.slash" : "heart")
        }
        Button { actions.rename(chat) } label: { Label("Rename", systemImage: "pencil") }
        Button(role: .destructive) { actions.delete(chat) } label: { Label("Delete", systemImage: "trash") }
    }
}
