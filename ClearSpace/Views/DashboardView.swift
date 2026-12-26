import SwiftUI
import Photos

/// Home: measured storage in the hero, then what the scan found as photo collages, then the other tools.
struct DashboardView: View {
    @StateObject private var vm = DashboardViewModel()
    @EnvironmentObject var store: ProStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showPaywall = false

    var body: some View {
        NavigationStack {
            HeroPage { hero } content: { sections }
                .navigationTitle("ClearSpace")
                .toolbar(.hidden, for: .navigationBar)
                .onAppear { vm.refreshStatus() }
                .onChange(of: scenePhase) { _, phase in if phase == .active { vm.refreshStatus() } }
                .sheet(isPresented: $showPaywall) { PaywallView() }
                .alert("Photo access needed", isPresented: $vm.accessDenied) {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Allow access to Photos in Settings so ClearSpace can find clutter. Scanning happens on your iPhone.")
                }
        }
    }

    // MARK: Hero

    private var hero: some View {
        KitHero(title: "ClearSpace", subtitle: vm.scanning ? "Looking through your photos" : "Storage on this iPhone") {
            Button {
                if store.isPro { store.restoreMessage = ProStore.restoreResult(isPro: true) } else { showPaywall = true }
            } label: { KitHeroIcon(systemName: store.isPro ? "crown.fill" : "crown") }
                .buttonStyle(.plain)
                .accessibilityLabel(store.isPro ? "ClearSpace Pro" : "Go Pro")
                .accessibilityIdentifier("goProButton")
                .storeMessage($store.restoreMessage)
        } extra: {
            VStack(spacing: 20) {
                if vm.scanning {
                    ScanPanel(progress: vm.progress, text: vm.progressText)
                } else {
                    StoragePanel(storage: vm.storage)
                    scanButton
                }
            }
        }
    }

    private var scanButton: some View {
        Button { vm.smartScan() } label: {
            Label(vm.hasScanned ? "Scan Again" : "Smart Scan", systemImage: "sparkles")
        }
        .buttonStyle(HeroButtonStyle())
        .accessibilityIdentifier("smartScanButton")
    }

    // MARK: Sheet

    @ViewBuilder private var sections: some View {
        if vm.lastDeletedCount > 0 {
            ResultCard(count: vm.lastDeletedCount, bytes: vm.lastFreedBytes) { vm.dismissResult() }
        }
        if vm.accessBlocked {
            PhotoAccessCard(limited: false)
        } else if vm.access == .limited {
            PhotoAccessCard(limited: true)
        }
        if vm.hasScanned {
            resultsHeader
            categories
        } else {
            ScanScopeCard()
        }
        tools
        if !store.isPro { quotaCard }
    }

    private var resultsHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                KitSectionTitle("Found to review")
                Text(ByteFormat.string(vm.reclaimableBytes))
                    .font(.title2.bold())
                    .foregroundStyle(Kit.blue)
                    .lineLimit(1)
                    .accessibilityIdentifier("reclaimableLabel")
            }
            Text(ScanText.checked(scanned: vm.photosScanned, total: vm.photosTotal))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// One photo from each group, or the whole group when there is only one.
    private var similarCovers: [PHAsset] {
        if vm.similarGroups.count == 1 { return vm.similarGroups[0].assets }
        return vm.similarGroups.prefix(5).map { $0.assets[$0.bestIndex] }
    }

    private var pairLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 12))
    }

    private var categories: some View {
        VStack(spacing: 14) {
            similarLink
            pairLayout {
                screenshotsLink
                blurryLink
            }
            videosLink
        }
        .buttonStyle(.plain)
    }

    private var similarLink: some View {
        NavigationLink {
            SimilarPhotosView(vm: vm,
                              onClean: { group in await clean(group.extras) },
                              onCleanAll: { await clean(vm.allSimilarExtras) })
        } label: {
            CategoryCard(title: "Similar Photos", detail: Plural.groups(vm.similarGroups.count),
                         count: vm.similarGroups.count, bytes: vm.similarBytes,
                         assets: similarCovers, icon: "photo.on.rectangle.angled")
        }
        .accessibilityIdentifier("similarRow")
    }

    private var screenshotsLink: some View {
        NavigationLink {
            AssetGridView(title: "Screenshots", vm: vm, source: \.screenshots) { await clean($0) }
        } label: {
            CategoryCard(title: "Screenshots", detail: Plural.items(vm.screenshots.count),
                         count: vm.screenshots.count, bytes: vm.screenshotBytes,
                         assets: Array(vm.screenshots.prefix(5)), icon: "camera.viewfinder", compact: true)
        }
        .accessibilityIdentifier("screenshotsRow")
    }

    private var blurryLink: some View {
        NavigationLink {
            AssetGridView(title: "Blurry Photos", vm: vm, source: \.blurry) { await clean($0) }
        } label: {
            CategoryCard(title: "Blurry Photos", detail: Plural.items(vm.blurry.count),
                         count: vm.blurry.count, bytes: vm.blurryBytes,
                         assets: Array(vm.blurry.prefix(5)), icon: "camera.metering.unknown", compact: true)
        }
        .accessibilityIdentifier("blurryRow")
    }

    private var videosLink: some View {
        NavigationLink {
            AssetGridView(title: "Large Videos", vm: vm, source: \.largeVideos, tile: 150) { await clean($0) }
        } label: {
            CategoryCard(title: "Large Videos", detail: Plural.items(vm.largeVideos.count),
                         count: vm.largeVideos.count, bytes: vm.videoBytes,
                         assets: Array(vm.largeVideos.prefix(5)), icon: "video")
        }
        .accessibilityIdentifier("videosRow")
    }

    private var tools: some View {
        VStack(spacing: 12) {
            KitSectionTitle("Tools").padding(.top, 6)
            NavigationLink { SwipeMonthsView { await clean($0) } } label: { SwipeToolCard() }
                .accessibilityIdentifier("swipeRow")
            pairLayout {
                NavigationLink { CompressorView() } label: {
                    KitTile(systemName: "arrow.down.right.and.arrow.up.left", title: "Compress", subtitle: "Smaller video copies")
                }
                .accessibilityIdentifier("compressorRow")
                NavigationLink { VaultView() } label: {
                    KitTile(systemName: "lock.shield", title: "Secret Vault", subtitle: "Opens with Face ID")
                }
                .accessibilityIdentifier("vaultRow")
            }
        }
        .buttonStyle(.plain)
    }

    private var quotaCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Free plan: \(vm.freeDeletesLeft) of \(FreeQuota.dailyLimit) deletes left today")
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("freeQuotaLabel")
            ProgressView(value: Double(vm.freeDeletesLeft), total: Double(FreeQuota.dailyLimit))
                .tint(Kit.blue)
                .accessibilityHidden(true)
        }
        .kitCard()
    }

    /// Runs the delete (iOS asks first) and opens the paywall when the free allowance is used up.
    private func clean(_ assets: [PHAsset]) async -> DeleteOutcome {
        let outcome = await vm.delete(assets: assets, isPro: store.isPro)
        if outcome == .needsPro { showPaywall = true }
        return outcome
    }
}

/// Ring of used storage next to the measured numbers.
struct StoragePanel: View {
    let storage: DeviceStorage
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(spacing: 22))
        layout {
            HeroRing(fraction: storage.usedFraction) {
                VStack(spacing: 0) {
                    Text(storage.usedFraction.formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(size: 34, weight: .bold))
                    Text("used").font(.system(size: 14, weight: .medium)).opacity(0.9)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
            VStack(alignment: .leading, spacing: 12) {
                number(storage.available, "Free", dot: 0.35)
                number(storage.used, "Used", dot: 1)
                number(storage.total, "Total", dot: 0)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("storageRing")
    }

    private var spoken: String {
        "\(ByteFormat.string(storage.available)) free, \(ByteFormat.string(storage.used)) used of \(ByteFormat.string(storage.total))"
    }

    private func number(_ bytes: Int64, _ name: String, dot: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(ByteFormat.string(bytes)).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing: 5) {
                if dot > 0 { Circle().fill(Color.white.opacity(dot)).frame(width: 8, height: 8) }
                Text(name).font(.footnote).opacity(0.9)
            }
        }
    }
}

/// The ring counts photos while they are checked. The steps after that have no percentage, so it shows a spinner.
struct ScanPanel: View {
    let progress: Double
    let text: String

    var body: some View {
        VStack(spacing: 14) {
            HeroRing(fraction: progress) {
                if progress >= 1 {
                    ProgressView().tint(.white).controlSize(.large)
                } else {
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(size: 32, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .accessibilityHidden(true)
            Text(text)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("scanProgress")
        }
        .frame(maxWidth: .infinity)
    }
}

/// Before the first scan: the four things it looks for.
private struct ScanScopeCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 6) {
                item("photo.on.rectangle.angled", "Similar")
                item("camera.viewfinder", "Screenshots")
                item("video", "Big videos")
                item("camera.metering.unknown", "Blurry")
            }
            Label("Checked on your iPhone. You choose what goes.", systemImage: "checkmark.shield")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .kitCard()
    }

    private func item(_ icon: String, _ name: String) -> some View {
        VStack(spacing: 7) {
            KitIconBox(systemName: icon, solid: false, size: 50)
            Text(name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }
}

/// What the last delete did. Says "moved" because the space only comes back once Photos empties the album.
struct ResultCard: View {
    let count: Int
    let bytes: Int64
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            KitIconBox(systemName: "checkmark")
            VStack(alignment: .leading, spacing: 4) {
                Text(ScanText.moved(count: count, bytes: bytes))
                    .font(.headline)
                    .accessibilityIdentifier("resultText")
                Text("Kept there for up to 30 days. To get the space back now, empty it in Photos.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .accessibilityIdentifier("resultClose")
        }
        .kitCard()
    }
}

/// Wide tool card with a small drawing of the keep / delete gesture.
private struct SwipeToolCard: View {
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                card.rotationEffect(.degrees(-14)).offset(x: -9).opacity(0.45)
                card.rotationEffect(.degrees(10)).offset(x: 7)
                Image(systemName: "hand.draw.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).offset(x: 7)
            }
            .frame(width: 66, height: 60)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Swipe to Clean").font(.headline).foregroundStyle(Color.primary)
                Text("Keep or delete, month by month").font(.footnote).foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .kitCard()
        .contentShape(Rectangle())
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Kit.gradient).frame(width: 38, height: 50)
    }
}
