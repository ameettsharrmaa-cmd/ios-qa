import SwiftUI

@MainActor
struct SettingsView: View {
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var lock: VaultLock
    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false
    @State private var showHowTo = false
    @State private var confirmDeleteAll = false
    @State private var toast: String?
    @State private var storage: Int64 = 0

    private var lockBinding: Binding<Bool> {
        Binding(get: { lock.enabled }, set: { newValue in
            if !newValue {
                lock.enabled = false
                lock.isLocked = false
                return
            }
            guard pro.isPro else { showPaywall = true; return }
            guard lock.canAuthenticate else {
                toast = "Set a device passcode first in the Settings app"
                return
            }
            Task {
                if await lock.authenticate(reason: "Turn on Vault Lock") {
                    lock.enabled = true
                    Haptics.success()
                    toast = "Vault Lock is on"
                }
            }
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { statusCard }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)

                Section {
                    Toggle(isOn: lockBinding) {
                        HStack(spacing: 12) {
                            KitIconBox(systemName: "lock.fill", size: 36)
                            Text("Vault Lock")
                            if !pro.isPro {
                                Image(systemName: "crown.fill").foregroundStyle(CVTheme.accent).font(.caption)
                                    .accessibilityLabel("Pro")
                            }
                        }
                    }
                    .tint(Kit.blue)
                    .accessibilityIdentifier("vaultLockToggle")
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("Requires \(lock.methodName) to open Chat Vault. The app locks when you leave it, and its preview is hidden in the app switcher.")
                }

                Section("Help") {
                    Button { showHowTo = true } label: { row("How to export a chat", "questionmark") }
                        .accessibilityIdentifier("settingsHowTo")
                }

                Section("Chat Vault Pro") {
                    if pro.isPro {
                        row("Pro is active. Thank you!", "crown.fill")
                    } else {
                        Button { showPaywall = true } label: { row("Upgrade to Pro", "crown.fill") }
                            .accessibilityIdentifier("settingsUpgrade")
                    }
                    Button("Restore Purchases") {
                        Task {
                            await pro.restore()
                            toast = pro.isPro ? "Purchases restored" : "No purchases to restore"
                        }
                    }
                }

                Section {
                    LabeledContent("Imported chats", value: "\(store.chats.count)")
                    LabeledContent("Storage used", value: Bytes.string(storage))
                    if !store.chats.isEmpty {
                        Button("Delete All Chats", role: .destructive) { confirmDeleteAll = true }
                            .accessibilityIdentifier("deleteAllButton")
                    }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Chats are stored only on this iPhone, encrypted by iOS file protection. Chat Vault has no servers and makes no network requests.")
                }

                Section {
                    Link("Privacy Policy", destination: AppLinks.privacy)
                    Link("Terms of Use", destination: AppLinks.terms)
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                } header: {
                    Text("About")
                } footer: {
                    Text("Not affiliated with any messaging service. Chat Vault shows only what's in the files you export and can't recover deleted messages.")
                        .accessibilityIdentifier("settingsDisclaimer")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("settingsDone")
                }
            }
            .onAppear { storage = store.storageBytes() }
            .confirmationDialog("Delete all chats?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) {
                    store.deleteAll()
                    storage = store.storageBytes()
                    toast = "All chats deleted"
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every imported chat and its media will be removed from Chat Vault. This can't be undone.")
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .sheet(isPresented: $showHowTo) { OnboardingView() }
            .toast($toast)
        }
    }

    private var statusCard: some View {
        HStack(spacing: 16) {
            VaultDoor(size: 88, symbol: lock.enabled ? "lock.fill" : "lock.open.fill", isOpen: !lock.enabled)
            VStack(alignment: .leading, spacing: 3) {
                Text(lock.enabled ? "Vault Lock is on" : "Vault Lock is off").font(.headline)
                Text("\(CVFormat.counted(store.chats.count, "chat")) · \(Bytes.string(storage))").font(.subheadline).opacity(0.92)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func row(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 36)
            Text(title).foregroundStyle(Color.primary)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
