import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false
    @State private var needsPasscode = false

    var body: some View {
        NavigationStack {
            Form {
                proSection
                reminderSection
                lockSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .onChange(of: settings.reminderOn) { _, _ in Task { await settings.applyReminder() } }
            .onChange(of: settings.reminderTime) { _, _ in Task { await settings.applyReminder() } }
            // Switched off in iPhone Settings since: don't show it as on.
            .task { if settings.reminderOn, await Reminders.isDenied() { settings.reminderOn = false } }
            .alert("Notifications are off", isPresented: $settings.reminderRefused) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Allow notifications for Daily Glow in iPhone Settings, then switch the reminder on again.") }
            .alert("Set a passcode first", isPresented: $needsPasscode) {
                Button("OK", role: .cancel) {}
            } message: { Text("The lock uses Face ID or the passcode of your iPhone. Set a passcode in iPhone Settings, then try again.") }
        }
    }

    @ViewBuilder private var proSection: some View {
        Section {
            if pro.isPro {
                SettingLabel(icon: "crown.fill", title: "You're Pro — thank you!")
            } else {
                Button { showPaywall = true } label: { proBanner }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("upgradeButton")
            }
        }
        .listRowBackground(pro.isPro ? Kit.card : Kit.blue)
    }

    private var proBanner: some View {
        HStack(spacing: 13) {
            Image(systemName: "crown.fill").font(.title2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Upgrade to Pro").font(.headline)
                Text("Photos, mood insights, Face ID lock").font(.caption)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private var reminderSection: some View {
        Section {
            Toggle(isOn: $settings.reminderOn) { SettingLabel(icon: "bell.fill", title: "Daily reminder") }
                .accessibilityIdentifier("reminderToggle")
            if settings.reminderOn {
                DatePicker(selection: $settings.reminderTime, displayedComponents: .hourAndMinute) {
                    SettingLabel(icon: "clock.fill", title: "Time")
                }
            }
        } footer: {
            Text("A gentle nudge to write each day. Reminders are local to this iPhone.")
        }
        .listRowBackground(Kit.card)
    }

    private var lockBinding: Binding<Bool> {
        Binding(
            get: { settings.lockOn },
            set: { on in
                if on && !pro.isPro { showPaywall = true } else { changeLock(on) }
            })
    }

    /// Only the owner can switch the lock on or off.
    private func changeLock(_ on: Bool) {
        Task {
            switch await AppLock.authenticate(reason: on ? "Lock your journal" : "Turn off the journal lock") {
            case .done: settings.lockOn = on
            case .refused: break
            case .noPasscode: needsPasscode = true
            }
        }
    }

    private var lockSection: some View {
        Section {
            Toggle(isOn: lockBinding) { SettingLabel(icon: "faceid", title: "Lock with Face ID") }
                .accessibilityIdentifier("lockToggle")
        } footer: {
            Text(pro.isPro ? "Your journal asks for Face ID or your passcode when opened." : "Face ID lock is part of Daily Glow Pro.")
        }
        .listRowBackground(Kit.card)
    }

    private var aboutSection: some View {
        Section {
            Button { Task { await pro.restore(); pro.restoreMessage = ProStore.restoreResult(isPro: pro.isPro) } } label: {
                SettingLabel(icon: "arrow.clockwise", title: "Restore Purchases")
            }
            .storeMessage($pro.restoreMessage)
            Link(destination: AppLinks.privacy) { SettingLabel(icon: "hand.raised.fill", title: "Privacy Policy") }
            Link(destination: AppLinks.terms) { SettingLabel(icon: "doc.text.fill", title: "Terms of Use") }
        } footer: {
            Text("Your journal is stored only on this iPhone. Daily Glow has no account and collects no data.")
        }
        .listRowBackground(Kit.card)
    }
}

struct SettingLabel: View {
    let icon: String
    let title: String
    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 34)
            Text(title).foregroundStyle(Color.primary)
        }
        .frame(minHeight: 44)
    }
}
