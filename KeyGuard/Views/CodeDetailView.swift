import SwiftUI

struct CodeDetailView: View {
    let accountID: UUID
    let flash: (String) -> Void

    @EnvironmentObject var store: AccountStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hideCodes") private var hideCodes = false
    @State private var shown: Bool
    @State private var editing: OTPAccount?
    @State private var saveFailed = false

    init(accountID: UUID, flash: @escaping (String) -> Void) {
        self.accountID = accountID
        self.flash = flash
        _shown = State(initialValue: !UserDefaults.standard.bool(forKey: "hideCodes"))
    }

    private var account: OTPAccount? { store.accounts.first { $0.id == accountID } }

    var body: some View {
        ZStack {
            Kit.page.ignoresSafeArea()
            if let account { content(account) }
        }
        .navigationTitle(account?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = account }
                    .accessibilityIdentifier("editAccountButton")
            }
        }
        .saveFailedAlert($saveFailed)
        // Go back once the edit sheet is gone, if the account was deleted there.
        .sheet(item: $editing, onDismiss: { if account == nil { dismiss() } }) { a in
            EditAccountView(account: a)
        }
        // Same 15 seconds as the list when "Hide codes until tapped" is on.
        .task(id: shown) {
            guard shown, hideCodes else { return }
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if !Task.isCancelled { shown = false }
        }
    }

    private func content(_ a: OTPAccount) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                TimelineView(.periodic(from: .now, by: AppClock.tick)) { ctx in
                    BigRing(account: a, now: AppClock.now(ctx.date), hidden: !shown)
                }
                .padding(.top, 20)
                .padding(.bottom, 18)

                Button {
                    CodeClipboard.copy(a, now: AppClock.now(Date()))
                    flash("Code copied")
                } label: {
                    Label("Copy code", systemImage: "doc.on.doc")
                }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("copyCodeButton")

                tiles(a)
                infoCard(a)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private func tiles(_ a: OTPAccount) -> some View {
        HStack(spacing: 12) {
            Button { if !store.toggleFavorite(a) { saveFailed = true } } label: {
                KitTile(systemName: a.favorite ? "star.fill" : "star", title: "Favorite",
                        subtitle: a.favorite ? "On" : "Off")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Favorite")
            .accessibilityValue(a.favorite ? "On" : "Off")
            .accessibilityIdentifier("favoriteButton")

            Button { shown.toggle() } label: {
                KitTile(systemName: shown ? "eye.slash.fill" : "eye.fill", title: shown ? "Hide code" : "Show code",
                        subtitle: shown ? "Visible" : "Hidden")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(shown ? "Hide code" : "Show code")
            .accessibilityIdentifier("toggleCodeButton")
        }
    }

    private func infoCard(_ a: OTPAccount) -> some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: "clock", solid: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.label.isEmpty ? a.title : a.label).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("\(a.digits) digits, every \(a.period) seconds").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .kitCard()
        .accessibilityElement(children: .combine)
    }
}

private struct BigRing: View {
    let account: OTPAccount
    let now: Date
    let hidden: Bool

    var body: some View {
        let left = account.secondsLeft(at: now)
        ZStack {
            RingShape(left: left, period: account.period, lineWidth: 15)
            VStack(spacing: 8) {
                Monogram(text: account.title, size: 50)
                CodeText(account: account, now: now, hidden: hidden)
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .accessibilityIdentifier("detailCode")
                Text("New code in \(left)s")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityLabel("New code in \(left) seconds")
            }
            .padding(.horizontal, 30)
        }
        .frame(width: 250, height: 250)
        .frame(maxWidth: .infinity)
    }
}
