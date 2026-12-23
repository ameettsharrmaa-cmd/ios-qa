import SwiftUI

@MainActor
struct SettingsView: View {
    @Binding var path: [HomeRoute]
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var usage: UsageStore
    @EnvironmentObject var polisher: FlowPolisher
    @EnvironmentObject var dictionary: DictionaryStore
    @AppStorage("autoCopy") private var autoCopy = true
    @State private var showPaywall = false

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                planCard
                shortcuts
                KitSectionTitle("Dictation")
                dictationCard
                KitSectionTitle("About")
                aboutCard
            }
            .padding(16)
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .onAppear { polisher.refresh() }
    }

    @ViewBuilder private var planCard: some View {
        if pro.isPro {
            Label("SayNeat Pro · unlimited words", systemImage: "crown.fill")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Kit.gradient, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        } else {
            VStack(spacing: 14) {
                UsageMeter(used: usage.used, resetDate: usage.resetDate)
                Button { showPaywall = true } label: { Label("Upgrade to Pro", systemImage: "crown") }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("settingsUpgrade")
            }
            .kitCard()
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                Button {
                    if pro.isPro { path.append(.dictionary) } else { showPaywall = true }
                } label: {
                    SettingsRow(icon: "character.book.closed", title: "Personal Dictionary",
                                detail: pro.isPro ? "\(dictionary.terms.count)" : "",
                                trailingIcon: pro.isPro ? "chevron.right" : "lock.fill")
                }
                .accessibilityIdentifier("dictionaryRow")
                Divider().padding(.leading, 50)
                Button { path.append(.keyboardSetup) } label: {
                    SettingsRow(icon: "keyboard", title: "Set Up SayNeat Keyboard", trailingIcon: "chevron.right")
                }
                .accessibilityIdentifier("keyboardSetupRow")
            }
            .buttonStyle(.plain)
            .kitCard(padding: 8)
            note("Names and jargon in your dictionary are always spelled right.")
        }
    }

    private var dictationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    KitIconBox(systemName: "doc.on.doc", solid: false, size: 38)
                    Toggle("Copy result automatically", isOn: $autoCopy)
                        .tint(Kit.blue)
                        .accessibilityIdentifier("autoCopyToggle")
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 54)
                Divider().padding(.leading, 50)
                HStack(spacing: 12) {
                    KitIconBox(systemName: "cpu", solid: false, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI engine")
                        Text(polisher.engineLabel).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 54)
                .accessibilityElement(children: .combine)
            }
            .kitCard(padding: 8)
            note(polisher.engine == .rules
                 ? "Turn on Apple Intelligence in the Settings app for AI rewriting. Until then SayNeat uses its built-in cleaner, also on-device."
                 : "Speech and rewriting stay on your iPhone.")
        }
    }

    private var aboutCard: some View {
        VStack(spacing: 0) {
            Button { Task { await pro.restore(); pro.restoreMessage = ProStore.restoreResult(isPro: pro.isPro) } } label: {
                SettingsRow(icon: "arrow.clockwise", title: "Restore Purchases")
            }
            .storeMessage($pro.restoreMessage)
            Divider().padding(.leading, 50)
            Link(destination: AppLinks.privacy) {
                SettingsRow(icon: "hand.raised", title: "Privacy Policy", trailingIcon: "arrow.up.right")
            }
            Divider().padding(.leading, 50)
            Link(destination: AppLinks.terms) {
                SettingsRow(icon: "doc.text", title: "Terms of Use", trailingIcon: "arrow.up.right")
            }
            Divider().padding(.leading, 50)
            SettingsRow(icon: "info.circle", title: "Version", detail: version)
                .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .kitCard(padding: 8)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8)
    }
}

/// Soft blue icon, title and an optional value or arrow. Use as a Button label.
struct SettingsRow: View {
    let icon: String
    let title: String
    var detail = ""
    var trailingIcon: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 38)
            Text(title).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if !detail.isEmpty { Text(detail).foregroundStyle(Color.secondary) }
            if let trailingIcon {
                Image(systemName: trailingIcon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }
}
