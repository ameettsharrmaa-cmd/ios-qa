import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: AccountStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var lock: AppLock
    @AppStorage("hideCodes") private var hideCodes = false
    @State private var showPaywall = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(title: "Settings", subtitle: "Lock, privacy and plan") { EmptyView() }
                KitSheet {
                    KitSectionTitle("Security")
                    securityCard
                    KitSectionTitle("Plan").padding(.top, 6)
                    planCard
                    KitSectionTitle("About").padding(.top, 6)
                    aboutCard
                }
                .padding(.bottom, 24)
            }
        }
        .background(Kit.page)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    private var securityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { lock.enabled },
                                 set: { on in Task { await lock.setEnabled(on) } })) {
                SettingLabel(systemName: lock.biometrySymbol, title: "Lock with \(lock.biometryName)")
            }
            .accessibilityIdentifier("lockToggle")
            if let e = lock.lastError {
                Text(e).font(.footnote).foregroundStyle(.red)
            }
            Divider()
            Toggle(isOn: $hideCodes) {
                SettingLabel(systemName: "eye.slash.fill", title: "Hide codes until tapped")
            }
            .accessibilityIdentifier("hideCodesToggle")
            Divider()
            Text("Your codes are stored in this iPhone's Keychain. They never sync to a server and are never sent anywhere.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .tint(Kit.blue)
        .kitCard()
    }

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if pro.isPro {
                SettingLabel(systemName: "checkmark.seal.fill", title: "KeyGuard Pro is active")
            } else {
                freeUsage
                Button { showPaywall = true } label: {
                    Label("Upgrade to KeyGuard Pro", systemImage: "star.fill")
                }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("upgradeButton")
            }
            Button { Task { await pro.restore(); pro.restoreMessage = ProStore.restoreResult(isPro: pro.isPro) } } label: {
                Text("Restore Purchases")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .storeMessage($pro.restoreMessage)
            .buttonStyle(.plain)
        }
        .kitCard()
    }

    private var freeUsage: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Free plan").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(store.accounts.count) of \(AccountStore.freeLimit) accounts")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(min(store.accounts.count, AccountStore.freeLimit)),
                         total: Double(AccountStore.freeLimit))
                .tint(Kit.blue)
                .accessibilityHidden(true)
        }
    }

    private var aboutCard: some View {
        VStack(spacing: 0) {
            Link(destination: AppLinks.privacy) { linkRow("hand.raised.fill", "Privacy Policy") }
            Divider()
            Link(destination: AppLinks.terms) { linkRow("doc.text.fill", "Terms of Use") }
            Divider()
            HStack {
                SettingLabel(systemName: "info.circle.fill", title: "Version")
                Spacer()
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(minHeight: 56)
            .accessibilityElement(children: .combine)
        }
        .kitCard(padding: 12)
    }

    private func linkRow(_ systemName: String, _ title: String) -> some View {
        HStack {
            SettingLabel(systemName: systemName, title: title)
            Spacer()
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

private struct SettingLabel: View {
    let systemName: String
    let title: String
    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: systemName, solid: false, size: 38)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
        }
    }
}
