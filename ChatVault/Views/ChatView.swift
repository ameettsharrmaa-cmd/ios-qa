import SwiftUI
import UIKit

enum CVTimelineItem: Identifiable {
    case day(Date)
    case message(CVMessage, showSender: Bool)

    var id: String {
        switch self {
        case .day(let d): return "day-\(Int(d.timeIntervalSince1970))"
        case .message(let m, _): return CVTimelineItem.messageID(m.id)
        }
    }

    static func messageID(_ id: Int) -> String { "m-\(id)" }

    /// Day separators plus messages; a sender name shows when the sender changes or a new day starts.
    static func build(_ messages: [CVMessage], calendar: Calendar = .current) -> [CVTimelineItem] {
        var out: [CVTimelineItem] = []
        out.reserveCapacity(messages.count + 64)
        var lastDay: Date?
        var lastSender: String?
        for m in messages {
            let day = calendar.startOfDay(for: m.date)
            var newDay = false
            if lastDay != day {
                out.append(.day(day))
                lastDay = day
                newDay = true
            }
            let show = m.sender != nil && (newDay || m.sender != lastSender)
            out.append(.message(m, showSender: show))
            lastSender = m.sender
        }
        return out
    }
}

struct CVScrollRequest: Equatable {
    let token = UUID()
    let target: String
}

@MainActor
struct ChatView: View {
    let chatID: UUID
    let focusMessage: Int?
    let go: (CVRoute) -> Void

    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @State private var messages: [CVMessage] = []
    @State private var items: [CVTimelineItem] = []
    @State private var started = false
    @State private var loaded = false
    @State private var searching = false
    @State private var query = ""
    @State private var matchIDs: [Int] = []
    @State private var matchIndex = 0
    @State private var searchTask: Task<Void, Never>?
    @State private var scrollRequest: CVScrollRequest?
    @State private var showJump = false
    @State private var showExport = false
    @State private var showPaywall = false
    @State private var media: CVMediaItem?
    @State private var toast: String?
    @FocusState private var searchFocused: Bool

    private var meta: CVChatMeta? { store.meta(chatID) }
    private var currentMatch: Int? { matchIDs.indices.contains(matchIndex) ? matchIDs[matchIndex] : nil }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if let meta, !meta.meConfirmed, meta.participants.count > 1 {
                        meBanner(meta)
                    }
                    ForEach(items) { item in
                        row(item).id(item.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: scrollRequest) { _, request in
                guard let request else { return }
                // Lazy rows far away are not laid out yet, and a closing sheet can swallow the
                // first scroll: jump once without animation, then settle on the target.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    proxy.scrollTo(request.target, anchor: .center)
                    try? await Task.sleep(for: .milliseconds(200))
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(request.target, anchor: .center) }
                }
            }
        }
        .overlay { if !loaded { ProgressView() } }
        .toast($toast)
        .background(Kit.page.ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) { if searching { searchBar } }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !searching { readerBar } }
        .navigationTitle(meta?.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { titleView }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    searching.toggle()
                    if searching { searchFocused = true } else { query = "" }
                } label: { Label("Search in Chat", systemImage: "magnifyingglass") }
                .accessibilityIdentifier("chatSearchButton")
            }
            ToolbarItem(placement: .topBarTrailing) { moreMenu }
        }
        .task {
            guard !started else { return }
            started = true
            // Reading and laying out a 10-year chat takes a moment, so neither runs on the main thread.
            let all = await store.loadMessages(for: chatID)
            let built = await Task.detached(priority: .userInitiated) { CVTimelineItem.build(all) }.value
            messages = all
            items = built
            loaded = true
            if !query.isEmpty { findMatches() } // typed while the chat was still loading
            if let focusMessage {
                try? await Task.sleep(nanoseconds: 350_000_000)
                scrollRequest = CVScrollRequest(target: CVTimelineItem.messageID(focusMessage))
            }
        }
        .onChange(of: query) { _, _ in findMatches() }
        .sheet(isPresented: $showJump) {
            JumpToDateView(first: messages.first?.date ?? Date(), last: messages.last?.date ?? Date()) { date in
                jump(to: date)
            }
        }
        .sheet(isPresented: $showExport) { ExportView(chatID: chatID) }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .mediaCover($media)
    }

    private var titleView: some View {
        VStack(spacing: 0) {
            Text(meta?.title ?? "Chat").font(.headline).lineLimit(1)
            if let meta {
                Text(CVFormat.counted(meta.messageCount, "message")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Rows

    @ViewBuilder
    private func row(_ item: CVTimelineItem) -> some View {
        switch item {
        case .day(let date):
            dayDivider(date)
        case .message(let m, let showSender):
            if m.isSystem {
                Text(m.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Kit.tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("systemMessage")
            } else {
                CVBubbleView(message: m,
                             chatID: chatID,
                             isMe: m.sender != nil && m.sender == meta?.meName,
                             startsRun: showSender,
                             inGroup: meta?.isGroup == true,
                             query: searching ? query : "",
                             isCurrentMatch: searching && currentMatch == m.id,
                             isStarred: meta?.starred.contains(m.id) == true,
                             onStar: { toggleStar(m) },
                             onCopy: {
                                 UIPasteboard.general.string = m.text
                                 toast = "Copied"
                             },
                             onLocked: { showPaywall = true },
                             onOpenMedia: { url, kind in media = CVMediaItem(url: url, kind: kind) })
            }
        }
    }

    /// A date between two thin lines.
    private func dayDivider(_ date: Date) -> some View {
        HStack(spacing: 12) {
            Rectangle().fill(Kit.line).frame(height: 1)
            Text(dayLabel(date))
                .font(.caption.weight(.semibold))
                .foregroundStyle(CVTheme.accent)
                .fixedSize()
            Rectangle().fill(Kit.line).frame(height: 1)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("daySeparator")
    }

    private func dayLabel(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
    }

    private func meBanner(_ meta: CVChatMeta) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                KitIconBox(systemName: "person.fill.questionmark", size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Which one is you?").font(.headline)
                    Text("Your messages appear on the right.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let guess = meta.meName {
                Button("I'm \(guess)") { store.setMe(guess, for: chatID) }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("confirmMe")
            }
            Menu {
                ForEach(meta.participants, id: \.self) { name in
                    Button(name) { store.setMe(name, for: chatID) }
                }
            } label: {
                Label(meta.meName == nil ? "Choose" : "Someone else", systemImage: "chevron.down")
                    .font(.headline)
                    .foregroundStyle(CVTheme.accent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Kit.tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("chooseMe")
        }
        .kitCard()
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meBanner")
    }

    // MARK: - Toolbar

    private var moreMenu: some View {
        Menu {
            Button {
                store.toggleFavorite(chatID)
                Haptics.tap()
            } label: {
                Label(meta?.isFavorite == true ? "Remove from Favorites" : "Add to Favorites",
                      systemImage: meta?.isFavorite == true ? "heart.slash" : "heart")
            }
            .accessibilityIdentifier("favoriteButton")
            if let meta, meta.participants.count > 1 {
                Menu {
                    ForEach(meta.participants, id: \.self) { name in
                        Button {
                            store.setMe(name, for: chatID)
                        } label: {
                            if name == meta.meName { Label(name, systemImage: "checkmark") } else { Text(name) }
                        }
                    }
                } label: { Label("Which One Is Me", systemImage: "person.crop.circle") }
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("chatMoreMenu")
    }

    /// What you can do with the open chat: its media, a date, its numbers, a copy.
    private var readerBar: some View {
        HStack(spacing: 0) {
            readerButton("Gallery", "photo.on.rectangle", id: "galleryButton") { go(.media(chatID)) }
            readerButton("Date", "calendar", id: "jumpToDate", spoken: "Jump to Date") { showJump = true }
            readerButton("Stats", "chart.bar.xaxis", id: "statsButton", spoken: "Statistics", pro: true) {
                if pro.isPro { go(.stats(chatID)) } else { showPaywall = true }
            }
            readerButton("Export", "square.and.arrow.up", id: "exportButton") { showExport = true }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .disabled(!loaded)
    }

    private func readerButton(_ title: String, _ icon: String, id: String, spoken: String? = nil, pro needsPro: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .overlay(alignment: .topTrailing) {
                        if needsPro && !pro.isPro {
                            Image(systemName: "crown.fill").font(.system(size: 9)).offset(x: 11, y: -5)
                        }
                    }
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(CVTheme.accent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken ?? title)
        .accessibilityIdentifier(id)
    }

    private var searchBar: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(CVTheme.accent).accessibilityHidden(true)
                TextField("Search in chat", text: $query)
                    .focused($searchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .accessibilityIdentifier("chatSearchField")
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(spacing: 4) {
                Text(matchIDs.isEmpty ? (query.isEmpty ? "" : "0 of 0") : "\(matchIndex + 1) of \(matchIDs.count)")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("searchCount")
                Spacer(minLength: 0)
                stepButton("chevron.up", label: "Previous match", id: "searchPrev", delta: -1)
                stepButton("chevron.down", label: "Next match", id: "searchNext", delta: 1)
                Button {
                    searching = false
                    query = ""
                    searchFocused = false
                } label: {
                    Text("Done").fontWeight(.semibold).frame(minWidth: 56, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("searchDone")
            }
            .padding(.leading, 6)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .background(Kit.page)
    }

    private func stepButton(_ icon: String, label: String, id: String, delta: Int) -> some View {
        Button { step(delta) } label: {
            Image(systemName: icon).fontWeight(.semibold).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(matchIDs.count < 2)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // MARK: - Actions

    private func findMatches() {
        searchTask?.cancel()
        let all = messages
        let text = query
        if text.isEmpty { matchIDs = []; matchIndex = 0; return }
        // A long chat takes a moment to search, so not on every letter and not on the main thread.
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return }
            let found = await Task.detached(priority: .userInitiated) { ChatSearch.matchIDs(in: all, query: text) }.value
            if Task.isCancelled { return }
            matchIDs = found
            matchIndex = max(0, found.count - 1)
            if let id = currentMatch { scrollRequest = CVScrollRequest(target: CVTimelineItem.messageID(id)) }
        }
    }

    private func step(_ delta: Int) {
        guard !matchIDs.isEmpty else { return }
        let count = matchIDs.count
        matchIndex = ((matchIndex + delta) % count + count) % count
        if let id = currentMatch {
            scrollRequest = CVScrollRequest(target: CVTimelineItem.messageID(id))
            Haptics.tap()
        }
    }

    private func jump(to date: Date) {
        let start = Calendar.current.startOfDay(for: date)
        let target = messages.first(where: { $0.date >= start }) ?? messages.last
        if let target { scrollRequest = CVScrollRequest(target: CVTimelineItem.messageID(target.id)) }
    }

    private func toggleStar(_ m: CVMessage) {
        guard pro.isPro else { showPaywall = true; return }
        let wasStarred = store.isStarred(chatID, message: m.id)
        store.toggleStar(chatID, message: m.id)
        Haptics.success()
        toast = wasStarred ? "Removed star" : "Starred"
    }
}

/// One message. Blue on the right for me, white on the left for others. The time sits beside the bubble and
/// messages sent in a row by the same person hang together (small corner on their side).
@MainActor
struct CVBubbleView: View {
    let message: CVMessage
    let chatID: UUID
    let isMe: Bool
    /// First message after another sender or a new day.
    let startsRun: Bool
    let inGroup: Bool
    let query: String
    let isCurrentMatch: Bool
    let isStarred: Bool
    let onStar: () -> Void
    let onCopy: () -> Void
    let onLocked: () -> Void
    let onOpenMedia: (URL, CVMediaKind) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let gutter: CGFloat = 30

    private var showsPerson: Bool { inGroup && !isMe }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if showsPerson { person }
            VStack(alignment: isMe ? .trailing : .leading, spacing: 4) {
                if showsPerson && startsRun, let sender = message.sender {
                    Text(sender).font(.caption.weight(.bold)).foregroundStyle(.secondary).lineLimit(1)
                }
                if typeSize.isAccessibilitySize {
                    bubble
                    stamp
                } else {
                    HStack(alignment: .bottom, spacing: 7) {
                        if isMe { stamp }
                        bubble
                        if !isMe { stamp }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: isMe ? .trailing : .leading)
        }
        .padding(.top, startsRun ? 8 : 0)
    }

    @ViewBuilder private var person: some View {
        if startsRun, let sender = message.sender {
            CVMonogram(person: sender, size: Self.gutter)
        } else {
            Color.clear.frame(width: Self.gutter, height: 1)
        }
    }

    private var stamp: some View {
        HStack(spacing: 3) {
            if isStarred {
                Image(systemName: "star.fill")
                    .foregroundStyle(CVTheme.accent)
                    .accessibilityLabel("Starred")
                    .accessibilityIdentifier("starIcon")
            }
            Text(message.date.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary)
        }
        .font(.caption2)
        .fixedSize()
        .padding(.bottom, 3)
    }

    private var shape: UnevenRoundedRectangle {
        let side: CGFloat = startsRun ? 20 : 6
        return UnevenRoundedRectangle(topLeadingRadius: isMe ? 20 : side, bottomLeadingRadius: 20,
                                      bottomTrailingRadius: 20, topTrailingRadius: isMe ? side : 20, style: .continuous)
    }

    /// Photos and videos get a thin frame, text gets room to breathe.
    private var isPicture: Bool {
        guard let a = message.attachment, !a.isOmitted else { return false }
        return a.kind == .photo || a.kind == .sticker || a.kind == .video
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let attachment = message.attachment {
                CVAttachmentView(attachment: attachment, chatID: chatID, isMe: isMe,
                                 onLocked: onLocked, onOpen: onOpenMedia)
            }
            if !message.text.isEmpty {
                HighlightedText(text: message.text, query: query, current: isCurrentMatch)
                    .font(.body)
                    .foregroundStyle(isMe ? Color.white : Color.primary)
                    .padding(.horizontal, isPicture ? 8 : 0)
                    .padding(.bottom, isPicture ? 5 : 0)
                    .accessibilityIdentifier("bubbleText")
            }
        }
        .padding(.horizontal, isPicture ? 5 : 14)
        .padding(.vertical, isPicture ? 5 : 10)
        .background(isMe ? AnyShapeStyle(CVTheme.bubble) : AnyShapeStyle(Kit.card), in: shape)
        .overlay { shape.stroke(ringColor, lineWidth: isCurrentMatch ? 3 : 1) }
        .contentShape(.contextMenuPreview, shape)
        .contextMenu {
            if !message.text.isEmpty {
                Button("Copy", systemImage: "doc.on.doc", action: onCopy)
            }
            Button(isStarred ? "Unstar" : "Star", systemImage: isStarred ? "star.slash" : "star", action: onStar)
        }
    }

    private var ringColor: Color {
        if isCurrentMatch { return CVTheme.currentHighlight }
        return isMe ? Color.clear : Kit.line
    }
}

@MainActor
struct JumpToDateView: View {
    let first: Date
    let last: Date
    let onPick: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            VStack {
                DatePicker("Date", selection: $date, in: first...max(first, last), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(Kit.blue)
                    .accessibilityIdentifier("jumpPicker")
                    .kitCard()
                    .padding(16)
                Spacer(minLength: 0)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Jump to Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Go") {
                        onPick(date)
                        dismiss()
                    }
                    .accessibilityIdentifier("jumpGo")
                }
            }
            .onAppear { date = first }
        }
        .presentationDetents([.medium, .large])
    }
}
