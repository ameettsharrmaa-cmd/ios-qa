import SwiftUI

/// Home (all codes) and the Favorites tab.
struct CodesView: View {
    let favoritesOnly: Bool
    let onAdd: () -> Void
    let onOpen: (OTPAccount) -> Void
    let onSettings: () -> Void
    let flash: (String) -> Void

    @EnvironmentObject var store: AccountStore
    @EnvironmentObject var lock: AppLock
    @AppStorage("hideCodes") private var hideCodes = false
    @State private var search = ""
    @State private var editing: OTPAccount?
    @State private var showReorder = false
    @State private var saveFailed = false
    @State private var revealed: Set<UUID> = []

    private var pool: [OTPAccount] {
        favoritesOnly ? store.accounts.filter { $0.favorite } : store.accounts
    }

    private var filtered: [OTPAccount] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return pool }
        return pool.filter {
            $0.issuer.localizedCaseInsensitiveContains(q) || $0.label.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                KitSheet { sheetContent }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Kit.page)
        .sheet(item: $editing) { a in EditAccountView(account: a) }
        .sheet(isPresented: $showReorder) { ReorderView() }
        .saveFailedAlert($saveFailed)
    }

    // MARK: Header

    @ViewBuilder private var hero: some View {
        if favoritesOnly {
            KitHero(title: "Favorites", subtitle: countText) { EmptyView() }
        } else {
            KitHero(eyebrow: "KeyGuard", title: "Your codes", subtitle: countText) {
                Button(action: onSettings) { KitHeroIcon(systemName: "gearshape.fill") }
                    .accessibilityLabel("Settings")
                    .accessibilityIdentifier("settingsButton")
            } extra: {
                Button(action: onSettings) { lockPanel }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lockStatus")
            }
        }
    }

    private var countText: String {
        if store.loadFailed { return "" }
        let n = pool.count
        return "\(n) account\(n == 1 ? "" : "s"), only on this iPhone"
    }

    private var lockPanel: some View {
        HStack(spacing: 12) {
            Image(systemName: lock.enabled ? "checkmark.shield.fill" : "lock.open.fill")
                .font(.title2)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(lock.enabled ? "You're protected" : "App lock is off").font(.subheadline.weight(.semibold))
                Text(lock.enabled ? "\(lock.biometryName) lock is on" : "Turn it on in Settings").font(.caption)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).opacity(0.8)
        }
        .foregroundStyle(.white)
        .kitGlass()
        .contentShape(Rectangle())
    }

    // MARK: Sheet

    @ViewBuilder private var sheetContent: some View {
        if store.loadFailed {
            KitEmpty(systemName: "exclamationmark.lock.fill", title: "Can't open your codes",
                     message: "Unlock your iPhone and open KeyGuard again. Your codes have not been deleted.")
        } else if pool.isEmpty {
            if favoritesOnly {
                KitEmpty(systemName: "star.fill", title: "No favorites yet",
                         message: "Open a code and tap Favorite to keep it here.")
            } else {
                EmptyCodes(onAdd: onAdd)
            }
        } else {
            searchField
            titleRow
            cards
            Text(hint)
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.bottom, favoritesOnly ? 24 : 0)
            if !favoritesOnly {
                Label("Your codes are only on this iPhone. They don't move to a new one by themselves. Make a backup in the Backup tab, or keep the recovery codes of each website.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.bottom, 24)
                    .accessibilityIdentifier("moveWarning")
            }
        }
    }

    private var hint: String {
        if filtered.isEmpty { return "No accounts match “\(search)”." }
        return hideCodes ? "Tap to show a code, tap again to copy." : "Tap a card to copy its code."
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search accounts", text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .frame(minHeight: 48)
                .accessibilityIdentifier("searchField")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Kit.line))
    }

    private var titleRow: some View {
        HStack {
            KitSectionTitle(favoritesOnly ? "Favorites" : "All codes")
            if !favoritesOnly && store.accounts.count > 1 {
                Button { showReorder = true } label: {
                    Label("Reorder", systemImage: "arrow.up.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("reorderButton")
            }
        }
        .frame(minHeight: 44)
    }

    private var cards: some View {
        TimelineView(.periodic(from: .now, by: AppClock.tick)) { ctx in
            cardStack(now: AppClock.now(ctx.date))
        }
    }

    private func cardStack(now: Date) -> some View {
        VStack(spacing: 12) {
            ForEach(filtered) { a in
                AccountCard(account: a, now: now, hidden: hideCodes && !revealed.contains(a.id),
                            onOpen: { onOpen(a) })
                    .onTapGesture { tapped(a) }
                    .contextMenu { menu(a) }
            }
        }
    }

    @ViewBuilder private func menu(_ a: OTPAccount) -> some View {
        Button { copy(a) } label: { Label("Copy Code", systemImage: "doc.on.doc") }
        Button { onOpen(a) } label: { Label("Show Details", systemImage: "info.circle") }
        Button { if !store.toggleFavorite(a) { saveFailed = true } } label: {
            Label(a.favorite ? "Remove from Favorites" : "Add to Favorites",
                  systemImage: a.favorite ? "star.slash" : "star")
        }
        Button { editing = a } label: { Label("Edit", systemImage: "pencil") }
    }

    private func tapped(_ a: OTPAccount) {
        if hideCodes && !revealed.contains(a.id) {
            revealed.insert(a.id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { revealed.remove(a.id) }
        } else {
            copy(a)
        }
    }

    private func copy(_ a: OTPAccount) {
        CodeClipboard.copy(a, now: AppClock.now(Date()))
        flash("Code copied")
    }
}

struct AccountCard: View {
    let account: OTPAccount
    let now: Date
    let hidden: Bool
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Monogram(text: account.title)
            texts
            Spacer(minLength: 0)
            CountdownRing(left: account.secondsLeft(at: now), period: account.period)
            openButton
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 14)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
        .contentShape(Rectangle())
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("accountRow")
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(account.title).font(.subheadline.weight(.semibold)).layoutPriority(1)
                if account.favorite {
                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(Kit.blue)
                        .accessibilityLabel("Favorite")
                }
                if !account.subtitle.isEmpty {
                    Text(account.subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            CodeText(account: account, now: now, hidden: hidden)
                .font(.system(.title, design: .rounded).weight(.bold))
                .accessibilityHint(hidden ? "Shows the code" : "Copies the code")
                .accessibilityIdentifier("code-\(account.title)")
        }
    }

    private var openButton: some View {
        Button(action: onOpen) {
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Kit.blue)
                .frame(width: 30, height: 30)
                .background(Kit.tint, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(account.title) details")
        .accessibilityIdentifier("details-\(account.title)")
    }
}

/// The grouped code, or dots while hidden. Red in its last five seconds.
struct CodeText: View {
    let account: OTPAccount
    let now: Date
    let hidden: Bool

    var body: some View {
        Text(hidden ? "••• •••" : TOTP.grouped(account.code(at: now)))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(account.secondsLeft(at: now) <= 5 && !hidden ? Color.red : Color.accentColor)
    }
}

struct CountdownRing: View {
    let left: Int
    let period: Int

    var body: some View {
        ZStack {
            RingShape(left: left, period: period, lineWidth: 3)
            Text("\(left)")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
        }
        .frame(width: 34, height: 34)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(left) seconds left")
    }
}

struct RingShape: View {
    let left: Int
    let period: Int
    let lineWidth: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Kit.tint, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(left) / CGFloat(max(1, period)))
                .stroke(left <= 5 ? Color.red : Color.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

struct Monogram: View {
    let text: String
    var size: CGFloat = 44
    private static let palette: [Color] = [.indigo, .blue, .teal, .green, .orange, .pink, .purple, .red, .brown, .cyan]

    var body: some View {
        // Stable colour per name (String.hashValue changes every launch).
        let sum = text.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        let color = Self.palette[sum % Self.palette.count]
        Text(String(text.prefix(1)).uppercased())
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct EmptyCodes: View {
    let onAdd: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            KitEmpty(systemName: "qrcode.viewfinder", title: "Add your first account",
                     message: "Turn on two-factor authentication in a website's security settings, then scan the QR code it shows you.")
            Button(action: onAdd) { Label("Add Account", systemImage: "plus") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("addFirstButton")
            Label("Codes stay in this iPhone's Keychain", systemImage: "iphone.gen3")
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.vertical, 16)
        }
    }
}

/// Drag handles for the order of the home screen.
struct ReorderView: View {
    @EnvironmentObject var store: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.accounts) { a in
                    HStack(spacing: 12) {
                        Monogram(text: a.title, size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.title).font(.subheadline.weight(.semibold))
                            if !a.subtitle.isEmpty {
                                Text(a.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Kit.card)
                }
                .onMove { from, to in if !store.move(from: from, to: to) { saveFailed = true } }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Kit.page)
            .navigationTitle("Reorder")
            .saveFailedAlert($saveFailed)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("reorderDone")
                }
            }
        }
    }
}
