import SwiftUI

@MainActor
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var learn: LearnModel
    @EnvironmentObject var pro: ProStore
    @AppStorage(SettingsKey.autoSpeak) private var autoSpeak = true
    @AppStorage(SettingsKey.voiceSpeed) private var voiceSpeed = 1.0
    @AppStorage(SettingsKey.newWords) private var newWords = LearnModel.newWordsDefault
    @State private var restoring = false
    @State private var confirmReset = false

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0" }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(eyebrow: "PocketLingua", title: "Settings", subtitle: "Everything stays on this iPhone") { EmptyView() }
                KitSheet {
                    proCard
                    packsRow
                    learningCard
                    voiceCard
                    linksCard
                    Text("Version \(version)").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 16)
        }
        .background(Kit.page)
        .alert("Reset learning?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                learn.resetProgress()
                model.show("Learning reset")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes your words, sentences and streak. It can't be undone.")
        }
    }

    @ViewBuilder private var proCard: some View {
        if pro.isPro {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crown.fill")
                Text("Pro is active").font(.headline)
            }
            .kitCard()
        } else {
            Button { model.showPaywall = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "crown.fill").font(.title2).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("PocketLingua Pro").font(.headline)
                        Text("All languages, no daily limits").font(.subheadline).opacity(0.9)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .foregroundStyle(.white)
                .padding(18)
                .background(Kit.gradient, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settingsPro")
        }
    }

    private var packsRow: some View {
        Button { model.open(.packs) } label: {
            LinkCard(systemName: "arrow.down.circle.fill", title: "Offline packs",
                     subtitle: model.languagesLoaded ? "\(model.languages.count) translation languages" : "Checking languages")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("packsRow")
    }

    private var learningCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("New words a day", systemImage: "graduationcap.fill")
            Picker("New words a day", selection: $newWords) {
                Text("5").tag(5)
                Text("10").tag(10)
                Text("20").tag(20)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("newWordsPicker")
            Divider()
            Button { confirmReset = true } label: {
                Label("Reset learning", systemImage: "trash")
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("resetLearning")
        }
        .kitCard()
    }

    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $autoSpeak) { Label("Read translations aloud", systemImage: "speaker.wave.2.fill") }
                .tint(Kit.blue)
                .accessibilityIdentifier("autoSpeakToggle")
            Divider()
            HStack(spacing: 12) {
                Image(systemName: "tortoise.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                Slider(value: $voiceSpeed, in: 0.6...1.2, step: 0.1)
                    .accessibilityLabel("Voice speed")
                    .accessibilityIdentifier("voiceSpeed")
                Image(systemName: "hare.fill").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
        }
        .kitCard()
    }

    private var linksCard: some View {
        VStack(spacing: 0) {
            Button { restore() } label: { linkRow("Restore purchases", "arrow.clockwise") }
                .buttonStyle(.plain)
                .disabled(restoring)
                .accessibilityIdentifier("restoreButton")
            Divider()
            Link(destination: AppLinks.privacy) { linkRow("Privacy Policy", "hand.raised.fill") }
            Divider()
            Link(destination: AppLinks.terms) { linkRow("Terms of Use", "doc.text.fill") }
        }
        .kitCard(padding: 6)
    }

    private func restore() {
        restoring = true
        Task {
            await pro.restore()
            restoring = false
            model.show(pro.isPro ? "Pro restored" : "No purchase found")
        }
    }

    private func linkRow(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Kit.blue).frame(width: 28).accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}
