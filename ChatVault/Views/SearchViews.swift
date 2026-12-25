import SwiftUI

/// Search tab: one field for every message in every chat.
@MainActor
struct SearchTab: View {
    @Binding var typing: Bool
    let go: (CVRoute) -> Void
    @EnvironmentObject var store: ChatStore
    @State private var query = ""
    @State private var hits: [CVSearchHit] = []
    @State private var working = false
    @FocusState private var focused: Bool

    private static let hitLimit = 60

    private var trimmed: String { ChatSearch.normalizedQuery(query) }

    private var matchingChats: [CVChatMeta] {
        let q = trimmed
        guard !q.isEmpty else { return [] }
        return store.chats.filter { c in
            c.title.range(of: q, options: ChatSearch.options) != nil
                || c.participants.contains { $0.range(of: q, options: ChatSearch.options) != nil }
        }
    }

    private var subtitle: String {
        let messages = store.chats.reduce(0) { $0 + $1.messageCount }
        return "\(CVFormat.counted(messages, "message")) in \(CVFormat.counted(store.chats.count, "chat"))"
    }

    var body: some View {
        CVHeroPage {
            KitHero(title: "Search", subtitle: subtitle) { EmptyView() } extra: { field }
        } content: {
            results
        }
        .onChange(of: focused) { _, now in typing = now }
        .onDisappear { typing = false }
        .task(id: query) { await search() }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Kit.blue).accessibilityHidden(true)
            TextField("Search all chats", text: $query)
                .focused($focused)
                .foregroundStyle(Color.primary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("librarySearchField")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
                .accessibilityIdentifier("clearSearch")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, query.isEmpty ? 16 : 4)
        .frame(minHeight: 52)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    @ViewBuilder private var results: some View {
        if trimmed.count < 2 && matchingChats.isEmpty {
            KitEmpty(systemName: "text.magnifyingglass", title: "Find any message",
                     message: "A word, a name or a file from any chat.")
        } else {
            if !matchingChats.isEmpty {
                KitSectionTitle("Chats")
                LazyVStack(spacing: 10) {
                    ForEach(matchingChats) { chat in chatRow(chat) }
                }
            }
            if working {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            } else if !hits.isEmpty {
                HStack {
                    KitSectionTitle("Messages")
                    Text(hits.count >= Self.hitLimit ? "First \(Self.hitLimit)" : "\(hits.count)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                LazyVStack(spacing: 10) {
                    ForEach(hits) { hit in
                        Button { go(.chat(hit.chatID, hit.message.id)) } label: { HitCard(hit: hit, query: query) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("messageHit")
                    }
                }
            } else if matchingChats.isEmpty {
                KitEmpty(systemName: "magnifyingglass", title: "Nothing found", message: "Try another word.")
            }
        }
    }

    private func chatRow(_ chat: CVChatMeta) -> some View {
        Button { go(.chat(chat.id, nil)) } label: {
            HStack(spacing: 12) {
                CVMonogram(name: chat.title, initials: chat.initials, size: 40)
                Text(chat.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(chat.messageCount.formatted()).font(.footnote).foregroundStyle(.secondary)
            }
            .foregroundStyle(Color.primary)
            .kitCard(padding: 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chatHit")
    }

    private func search() async {
        let q = query
        guard ChatSearch.normalizedQuery(q).count >= 2 else {
            hits = []
            working = false
            return
        }
        working = hits.isEmpty
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled { return }
        let found = await store.searchAllInBackground(q)
        if Task.isCancelled { return }
        hits = found
        working = false
    }
}

/// A message found by search or kept with a star.
@MainActor
struct HitCard: View {
    let hit: CVSearchHit
    let query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(hit.chatTitle).font(.caption.weight(.bold)).foregroundStyle(CVTheme.accent).lineLimit(1)
                Spacer(minLength: 4)
                Text(hit.message.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HighlightedText(text: hit.message.preview, query: query, current: false)
                .font(.subheadline)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            if let sender = hit.message.sender {
                Text(sender).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .foregroundStyle(Color.primary)
        .kitCard()
        .contentShape(Rectangle())
    }
}

/// Starred tab: starred messages from every chat (Pro).
@MainActor
struct StarredTab: View {
    let go: (CVRoute) -> Void
    let onLocked: () -> Void
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @State private var starred: [CVSearchHit] = []
    @State private var loaded = false

    private var count: Int { store.chats.reduce(0) { $0 + $1.starred.count } }

    var body: some View {
        CVHeroPage {
            KitHero(title: "Starred", subtitle: CVFormat.counted(count, "message")) { EmptyView() }
        } content: {
            if !pro.isPro {
                ProGate(systemName: "star.fill", title: "Starred messages are a Pro feature",
                        message: "Hold any message to star it and find it here later.",
                        buttonID: "starredUnlock", action: onLocked)
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            } else if starred.isEmpty {
                KitEmpty(systemName: "star", title: "No starred messages yet",
                         message: "Hold a message in a chat and choose Star.")
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(starred) { hit in
                        Button { go(.chat(hit.chatID, hit.message.id)) } label: { HitCard(hit: hit, query: "") }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("starredRow")
                    }
                }
            }
        }
        .task(id: store.chats) {
            starred = await store.loadStarredHits()
            loaded = true
        }
    }
}

/// Text with search matches highlighted (built from plain segments, so no index juggling).
struct HighlightedText: View {
    let text: String
    let query: String
    let current: Bool

    var body: some View {
        Text(attributed)
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        for segment in ChatSearch.segments(of: text, query: query) {
            var part = AttributedString(segment.text)
            if segment.isMatch {
                part.swiftUI.backgroundColor = current ? CVTheme.currentHighlight : CVTheme.highlight
                part.swiftUI.foregroundColor = Color.black // readable on blue and white bubbles
                part.inlinePresentationIntent = .stronglyEmphasized
            }
            out.append(part)
        }
        return out
    }
}
