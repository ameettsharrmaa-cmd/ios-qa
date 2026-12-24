import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var library: DocumentLibrary
    @EnvironmentObject var pro: ProStore
    let onUpgrade: () -> Void
    let onMessage: (String) -> Void
    @State private var restoring = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let number = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(number) (\(build))"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(title: "Settings") {
                    EmptyView()
                } extra: {
                    status
                }
                KitSheet {
                    VStack(spacing: 0) {
                        restoreRow
                        divider
                        linkRow("Terms of Use", icon: "doc.text", url: AppLinks.terms, id: "settingsTerms")
                        divider
                        linkRow("Privacy Policy", icon: "hand.raised", url: AppLinks.privacy, id: "settingsPrivacy")
                        divider
                        versionRow
                    }
                    .kitCard(padding: 0)
                }
                .padding(.bottom, 16)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if pro.isPro {
            HStack(spacing: 12) {
                Image(systemName: "crown.fill").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pro is active").font(.headline)
                    Text("Everything is unlocked").font(.subheadline).opacity(0.9)
                }
            }
            .kitGlass()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("proStatusCard")
        } else {
            Button(action: onUpgrade) {
                HStack(spacing: 12) {
                    Image(systemName: "crown").font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Free plan").font(.headline)
                        Text("\(min(library.docs.count, DocumentLibrary.freeLimit)) of \(DocumentLibrary.freeLimit) documents")
                            .font(.subheadline).opacity(0.9)
                    }
                    Spacer(minLength: 0)
                    Text("Go Pro")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Kit.blue)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(.white, in: Capsule())
                }
                .kitGlass()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("proStatusCard")
        }
    }

    private var divider: some View {
        Rectangle().fill(Kit.line).frame(height: 1).padding(.leading, 62)
    }

    private var restoreRow: some View {
        Button { restore() } label: {
            row("Restore Purchases", icon: "arrow.clockwise") {
                if restoring { ProgressView() }
            }
        }
        .buttonStyle(.plain)
        .disabled(restoring)
        .accessibilityIdentifier("settingsRestore")
    }

    private func linkRow(_ title: String, icon: String, url: URL, id: String) -> some View {
        Link(destination: url) {
            row(title, icon: icon) {
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityIdentifier(id)
    }

    private var versionRow: some View {
        row("Version", icon: "info.circle") {
            Text(version).font(.subheadline).foregroundStyle(Color.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settingsVersion")
    }

    private func row<Trailing: View>(_ title: String, icon: String,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 36)
            Text(title).font(.body).foregroundStyle(Color.primary)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
    }

    private func restore() {
        restoring = true
        Task { @MainActor in
            await pro.restore()
            restoring = false
            onMessage(pro.isPro ? "Purchases restored" : "No purchases found")
        }
    }
}
