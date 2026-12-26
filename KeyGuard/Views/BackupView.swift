import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
    @EnvironmentObject var store: AccountStore
    @EnvironmentObject var pro: ProStore

    @State private var showPaywall = false
    @State private var showExport = false
    @State private var showImporter = false
    @State private var restoreData: Data?
    @State private var exportFile: ExportFile?
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(title: "Backup", subtitle: "One file, locked with your password") {
                    EmptyView()
                } extra: {
                    diagram
                }
                KitSheet {
                    exportCard
                    restoreCard
                    Label("An iPhone or iCloud backup doesn't include your codes. Without a backup file from here they are gone if this iPhone is lost, reset or replaced. Also keep the recovery codes of each website.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("moveWarning")
                    Label("Keep the file and the password somewhere safe. Without the password nobody, including us, can open it.",
                          systemImage: "exclamationmark.shield.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 24)
                }
            }
        }
        .background(Kit.page)
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(isPresented: $showExport) {
            BackupPasswordView(mode: .export) { password in
                do {
                    let data = try Backup.export(store.accounts, password: password)
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(Backup.fileName())
                    try data.write(to: url, options: [.atomic, .completeFileProtection])
                    showExport = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { exportFile = ExportFile(url: url) }
                    return nil
                } catch {
                    return "Couldn't create the backup. Try again."
                }
            }
        }
        .sheet(item: $exportFile, onDismiss: {
            // Don't leave the backup file behind in temp storage.
            let tmp = FileManager.default.temporaryDirectory
            for name in (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [] where name.hasSuffix(".keyguard") {
                try? FileManager.default.removeItem(at: tmp.appendingPathComponent(name))
            }
        }) { file in ShareSheet(items: [file.url]) }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .item]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { restoreData = data } else { message = "Couldn't read that file." }
        }
        .sheet(isPresented: Binding(get: { restoreData != nil }, set: { if !$0 { restoreData = nil } })) {
            BackupPasswordView(mode: .restore) { password in
                guard let data = restoreData else { return nil }
                do {
                    let list = try Backup.restore(data, password: password)
                    guard let added = store.merge(list) else {
                        return "The accounts couldn't be saved. Restart your iPhone and try again."
                    }
                    restoreData = nil
                    message = added == 0 ? "Everything in that backup is already here."
                                         : "Restored \(added) account\(added == 1 ? "" : "s")."
                    return nil
                } catch Backup.Failure.wrongPassword {
                    return "Wrong password."
                } catch {
                    return "That file isn't a KeyGuard backup."
                }
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    /// Codes -> password -> file.
    private var diagram: some View {
        HStack(spacing: 10) {
            step("key.fill", "\(store.accounts.count) account\(store.accounts.count == 1 ? "" : "s")")
            Image(systemName: "arrow.right").font(.footnote.weight(.bold)).opacity(0.8)
            step("ellipsis.rectangle.fill", "Password")
            Image(systemName: "arrow.right").font(.footnote.weight(.bold)).opacity(0.8)
            step("lock.doc.fill", "Your file")
        }
        .kitGlass()
        .accessibilityHidden(true)
    }

    private func step(_ systemName: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemName).font(.title2).frame(height: 28)
            Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private var exportCard: some View {
        Button {
            if pro.isPro { showExport = true } else { showPaywall = true }
        } label: {
            BackupRow(systemName: "lock.doc.fill", title: "Export Encrypted Backup",
                      subtitle: "Save it to Files, AirDrop or anywhere", locked: !pro.isPro)
        }
        .buttonStyle(.plain)
        .disabled(store.accounts.isEmpty)
        .opacity(store.accounts.isEmpty ? 0.5 : 1)
        .accessibilityIdentifier("exportBackupButton")
    }

    private var restoreCard: some View {
        Button { showImporter = true } label: {
            BackupRow(systemName: "arrow.down.doc.fill", title: "Restore from Backup",
                      subtitle: "Accounts already here are kept", locked: false)
        }
        .buttonStyle(.plain)
        .disabled(store.loadFailed)
        .opacity(store.loadFailed ? 0.5 : 1)
        .accessibilityIdentifier("restoreBackupButton")
    }
}

private struct BackupRow: View {
    let systemName: String
    let title: String
    let subtitle: String
    let locked: Bool

    var body: some View {
        HStack(spacing: 14) {
            KitIconBox(systemName: systemName, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(subtitle).font(.caption).foregroundStyle(Color.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if locked { ProBadge() }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
        }
        .kitCard(padding: 16)
        .contentShape(Rectangle())
    }
}

struct ProBadge: View {
    var body: some View {
        Text("PRO").font(.caption2.bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Kit.blue, in: Capsule())
            .foregroundStyle(.white)
    }
}

struct BackupPasswordView: View {
    enum Mode { case export, restore }
    let mode: Mode
    /// Returns an error message to show, or nil on success.
    let onSubmit: (String) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirm = ""
    @State private var error: String?

    private var valid: Bool {
        switch mode {
        case .export: return password.count >= Backup.minPasswordLength && password == confirm
        case .restore: return !password.isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Password", text: $password).accessibilityIdentifier("backupPasswordField")
                    if mode == .export {
                        SecureField("Confirm password", text: $confirm).accessibilityIdentifier("backupConfirmField")
                    }
                } footer: {
                    if mode == .export {
                        Text("At least \(Backup.minPasswordLength) characters. If you forget it, the backup can't be opened.")
                    } else {
                        Text("Enter the password you chose when you made this backup.")
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page)
            .navigationTitle(mode == .export ? "Protect Backup" : "Open Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .export ? "Create" : "Restore") { error = onSubmit(password) }
                        .disabled(!valid)
                        .accessibilityIdentifier("backupSubmitButton")
                }
            }
        }
        .presentationDetents([.medium])
    }
}
