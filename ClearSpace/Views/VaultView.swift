import SwiftUI
import PhotosUI

struct VaultView: View {
    @StateObject private var vm = VaultViewModel()
    @EnvironmentObject var store: ProStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var picked: PhotosPickerItem?
    @State private var showPaywall = false
    @State private var deleting: VaultItem?

    var body: some View {
        ScrollView {
            if vm.unlocked { unlockedContent } else { lockedContent }
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Secret Vault")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if vm.unlocked { addButton }
            }
        }
        .overlay { if vm.importing || vm.exporting { ProgressView().controlSize(.large) } }
        .onChange(of: picked) { _, item in
            guard item != nil else { return }
            vm.importPicked(item, isPro: store.isPro)
            picked = nil
        }
        .onChange(of: vm.limitHit) { _, hit in if hit { showPaywall = true; vm.limitHit = false } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { vm.lock() } }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(isPresented: exportShown) {
            if let url = vm.exportURL { ShareSheet(items: [url]) }
        }
        .alert("Secret Vault", isPresented: problemShown, presenting: vm.problem) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
        .confirmationDialog("Delete from the vault?", isPresented: deleteAsked,
                            titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete Forever", role: .destructive) { vm.remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Vault items don't go to Recently Deleted. This can't be undone.")
        }
    }

    private var exportShown: Binding<Bool> {
        Binding(get: { vm.exportURL != nil }, set: { if !$0 { vm.clearExport() } })
    }

    private var problemShown: Binding<Bool> {
        Binding(get: { vm.problem != nil }, set: { if !$0 { vm.problem = nil } })
    }

    private var deleteAsked: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var addButton: some View {
        PhotosPicker(selection: $picked, matching: .any(of: [.images, .videos])) {
            Image(systemName: "plus")
        }
        .disabled(vm.importing)
        .accessibilityLabel("Add to vault")
        .accessibilityIdentifier("vaultAdd")
    }

    // MARK: Locked

    private var lockedContent: some View {
        VStack(spacing: 14) {
            VStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 50, weight: .semibold))
                    .frame(width: 112, height: 112)
                    .background(.white.opacity(0.18), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.35)))
                    .accessibilityHidden(true)
                    .padding(.bottom, 8)
                Text("Private and encrypted").font(.title2.bold())
                Text("Items here open with Face ID or your passcode.").font(.subheadline).opacity(0.92)
                Button("Unlock") { vm.unlock() }
                    .buttonStyle(HeroButtonStyle())
                    .padding(.top, 14)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            if let message = vm.lockMessage {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .kitCard()
            }
        }
        .padding(16)
    }

    // MARK: Unlocked

    private var unlockedContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if vm.items.isEmpty {
                KitEmpty(systemName: "lock.square.stack", title: "Vault is empty", message: "Tap + to add photos or videos.")
            }
            if vm.importing {
                Text("Adding… Keep ClearSpace open.").font(.subheadline).foregroundStyle(.secondary)
            } else if vm.justAdded {
                Label("Added to the vault.", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Kit.blue)
                    .accessibilityIdentifier("vaultAdded")
            }
            ForEach(vm.items) { item in row(item) }
            Label("Adding makes an encrypted copy. The original stays in Photos until you delete it there.", systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Label("Getting a new iPhone? These items open there only if you set it up with a direct transfer from this iPhone or from an encrypted backup. Otherwise they stay locked for good, so export them first.", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("vaultMoveWarning")
            if !store.isPro {
                Text("Free plan: \(min(vm.items.count, VaultViewModel.freeLimit)) of \(VaultViewModel.freeLimit) items")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }

    private func row(_ item: VaultItem) -> some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: item.isVideo ? "video.fill" : "photo.fill", solid: false, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayName).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(ByteFormat.string(item.sizeBytes)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            iconButton("square.and.arrow.up", "Export \(item.displayName)", Kit.blue) { vm.export(item) }
            iconButton("trash", "Delete \(item.displayName)", Color.red) { deleting = item }
        }
        .kitCard(padding: 12)
    }

    private func iconButton(_ icon: String, _ label: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
