import SwiftUI
import PhotosUI

@MainActor
final class IdentifyModel: ObservableObject {
    enum Phase: Equatable { case pick, confirm, identifying, results, failed(String) }

    @Published var phase: Phase = .pick
    @Published var photos: [UIImage] = []
    @Published var organ: PlantOrgan = .auto
    @Published var squareCrop = false
    @Published var matches: [PlantMatch] = []

    /// Something the user has to know about the photos they picked.
    @Published var photoProblem: String?
    /// Photos that are still being opened. They can come from iCloud and take a while.
    @Published private var loads = 0

    static let maxPhotos = 3
    private let service: PlantIdentifying
    private var request: Task<[PlantMatch], Error>?
    /// Goes up when a request ends early: an answer to an older one is ignored.
    private var attempt = 0
    /// Goes up with "Start Over": photos picked before that no longer belong here.
    private var round = 0

    init(service: PlantIdentifying = IdentifyService.make()) {
        self.service = service
    }

    var canAddMore: Bool { photos.count < Self.maxPhotos }

    var isLoading: Bool { loads > 0 }

    /// Opens the picked photos. Identify waits for them, so the result always fits the photos on screen.
    func load(count: Int, _ open: () async -> [UIImage]) async {
        let mine = round
        loads += 1
        let images = await open()
        guard mine == round else { return }
        loads -= 1
        if images.count < min(count, Self.maxPhotos) {
            photoProblem = count == 1 ? "This photo couldn't be opened." : "Some photos couldn't be opened."
        }
        add(images)
    }

    func add(_ images: [UIImage]) {
        guard !images.isEmpty, phase == .pick || phase == .confirm else { return }
        photos = Array((photos + images).prefix(Self.maxPhotos))
        phase = .confirm
    }

    func removePhoto(at index: Int) {
        guard photos.indices.contains(index) else { return }
        photos.remove(at: index)
        if photos.isEmpty { phase = .pick }
    }

    func reset() {
        request?.cancel()
        attempt += 1
        round += 1
        loads = 0
        photos = []
        matches = []
        organ = .auto
        squareCrop = false
        phase = .pick
    }

    /// Back to the photos while the request is running.
    func cancel() {
        guard phase == .identifying else { return }
        request?.cancel()
        attempt += 1
        phase = .confirm
    }

    /// Returns true on success.
    func identify() async -> Bool {
        guard phase != .identifying, !isLoading else { return false }
        phase = .identifying
        attempt += 1
        let mine = attempt
        let photos = photos
        let crop = squareCrop
        let organ = organ
        let service = service
        // Large photos take a moment to shrink, so not on the main thread.
        let work = Task.detached(priority: .userInitiated) { () async throws -> [PlantMatch] in
            let prepared = crop ? photos.map { ImagePrep.cropCenterSquare($0) } : photos
            let uploads = prepared.compactMap { ImagePrep.jpegForUpload($0) }
            guard !uploads.isEmpty else { throw IdentifyError.noImages }
            try Task.checkCancellation()
            return try await service.identify(images: uploads, organ: organ)
        }
        request = work
        do {
            let found = try await work.value
            guard mine == attempt else { return false }
            matches = found
            phase = .results
            return true
        } catch {
            guard mine == attempt else { return false }
            let known = error as? IdentifyError ?? .badResponse
            phase = .failed(known.localizedDescription)
            return false
        }
    }
}

enum IdentifyService {
    /// The normal service, or a stand-in that is always offline (`-mockOffline`, Debug builds only).
    static func make() -> PlantIdentifying {
        #if DEBUG
        if LaunchArgs.mockOffline { return OfflineIdentifier() }
        #endif
        return Identifier.make()
    }
}

#if DEBUG
struct OfflineIdentifier: PlantIdentifying {
    func identify(images: [Data], organ: PlantOrgan) async throws -> [PlantMatch] { throw IdentifyError.offline }
}
#endif

/// Full-screen flow after a photo was taken: check photos, identify, result (or a clear failure).
@MainActor
struct IdentifyFlowView: View {
    @ObservedObject var model: IdentifyModel
    let onOpenGarden: () -> Void

    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var limiter: DailyLimiter
    @EnvironmentObject var garden: GardenStore

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var paywall: PaywallTrigger?
    @State private var addDraft: PlantDraft?
    @State private var toast: String?
    @State private var pendingToast: String?
    /// Species saved from this result, so the button can lead to the garden instead of adding twice.
    @State private var added: Set<String> = []

    private var showPaywall: Binding<Bool> {
        Binding(get: { paywall != nil }, set: { paywall = $0 ? PaywallTrigger(reason: nil) : nil })
    }

    var body: some View {
        NavigationStack {
            phaseScreen
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(model.phase == .identifying ? .hidden : .visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Start Over") { model.reset() }
                            .accessibilityIdentifier("startOverButton")
                    }
                    ToolbarItem(placement: .topBarTrailing) { CrownButton(showPaywall: showPaywall) }
                }
        }
        .toast($toast)
        .onChange(of: pickerItems) { _, items in loadPicked(items) }
        .sheet(item: $paywall) { trigger in PaywallView(reason: trigger.reason) }
        .sheet(item: $addDraft, onDismiss: showPendingToast) { draft in
            AddPlantSheet(draft: draft) { plant, photo in
                garden.add(plant, photo: photo)
                added.insert(draft.plant.scientificName)
                Haptics.success()
                pendingToast = "Added to My Garden"
            }
        }
    }

    private var title: String {
        switch model.phase {
        case .results: return "Results"
        case .confirm: return "Check your photos"
        default: return "Plant ID"
        }
    }

    @ViewBuilder private var phaseScreen: some View {
        switch model.phase {
        case .pick:
            Color.clear
        case .confirm:
            ConfirmScreen(model: model, pickerItems: $pickerItems, onIdentify: startIdentify)
        case .identifying:
            IdentifyingScreen(photo: model.photos.first, onCancel: { model.cancel() })
        case .results:
            ResultsView(matches: model.matches, photo: model.photos.first, added: added,
                        onAdd: { match in addToGarden(match) },
                        onOpenGarden: onOpenGarden)
        case .failed(let message):
            FailedScreen(photo: model.photos.first, message: message, showFreeNote: !pro.isPro,
                         onRetry: startIdentify, onChangePhotos: { model.phase = .confirm })
        }
    }

    // MARK: Actions

    private func startIdentify() {
        guard limiter.canIdentify(isPro: pro.isPro) else {
            paywall = PaywallTrigger(reason: "You've used today's \(limiter.limit) free identifications. Go Pro for unlimited IDs.")
            Haptics.warning()
            return
        }
        Task {
            if await model.identify() {
                limiter.recordUse(isPro: pro.isPro)
                Haptics.success()
            } else if case .failed = model.phase {
                Haptics.warning()
            }
        }
    }

    private func addToGarden(_ match: PlantMatch) {
        guard garden.canAdd(isPro: pro.isPro) else {
            paywall = PaywallTrigger(reason: "The free plan holds \(Config.freeGardenPlants) plants. Go Pro for an unlimited garden.")
            return
        }
        let care = CareLibrary.shared.lookup(match.scientificName)
        addDraft = PlantDraft(
            plant: GardenPlant(nickname: "", scientificName: match.scientificName,
                               commonName: match.commonNames.first ?? care?.commonName ?? "",
                               family: match.family, waterEveryDays: care?.waterEveryDays ?? 7),
            photo: model.photos.first,
            editableSpecies: false)
    }

    private func showPendingToast() {
        if let text = pendingToast {
            toast = text
            pendingToast = nil
        }
    }

    private func loadPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        Task {
            await model.load(count: items.count) { await PickedPhotos.load(items) }
            pickerItems = []
        }
    }
}

// MARK: Check photos

@MainActor
struct ConfirmScreen: View {
    @ObservedObject var model: IdentifyModel
    @Binding var pickerItems: [PhotosPickerItem]
    let onIdentify: () -> Void
    @State private var shown = 0

    /// `shown` can point past the end right after a photo was removed.
    private var index: Int { min(shown, max(model.photos.count - 1, 0)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.photos.indices.contains(index) { largePhoto(model.photos[index]) }
                strip
                organs
                cropCard
                Label("Photos are sent to the Pl@ntNet identification service and are not stored by Plant ID's server.",
                      systemImage: "paperplane")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .background(Kit.page.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: onIdentify) {
                if model.isLoading {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text("Opening photos…")
                    }
                } else {
                    Label("Identify", systemImage: "sparkle.magnifyingglass")
                }
            }
                .buttonStyle(KitPrimaryButtonStyle())
                .disabled(model.isLoading)
                .accessibilityIdentifier("identifyButton")
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Kit.page.ignoresSafeArea())
        }
    }

    /// Square like the crop when that is on; otherwise the whole photo.
    private func largePhoto(_ image: UIImage) -> some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if model.squareCrop {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(uiImage: image).resizable().scaledToFit()
                }
            }
            .background(Kit.tint)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .viewfinder(inset: 18, length: 36)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photo \(index + 1) of \(model.photos.count)")
            .accessibilityIdentifier("confirmPhoto")
            .overlay(alignment: .topTrailing) {
                Button { model.removePhoto(at: index) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.black.opacity(0.5), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(28)
                .accessibilityLabel("Remove photo \(index + 1)")
            }
    }

    private var strip: some View {
        HStack(spacing: 10) {
            ForEach(Array(model.photos.enumerated()), id: \.offset) { i, image in
                Button { shown = i } label: {
                    PlantPhoto(image: image)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(i == index ? Kit.blue : Color.clear, lineWidth: 3))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show photo \(i + 1)")
                .accessibilityAddTraits(i == index ? [.isSelected] : [])
            }
            if model.canAddMore && !model.isLoading {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: IdentifyModel.maxPhotos - model.photos.count,
                             matching: .images) {
                    Image(systemName: "plus")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Kit.blue)
                        .frame(width: 64, height: 64)
                        .background(Kit.tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .accessibilityLabel("Add photo")
                .accessibilityIdentifier("addMorePhotos")
            }
            Spacer(minLength: 0)
            Text("\(model.photos.count)/\(IdentifyModel.maxPhotos)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var organs: some View {
        VStack(alignment: .leading, spacing: 10) {
            KitSectionTitle("What does the photo show?")
            HStack(spacing: 8) {
                ForEach(PlantOrgan.allCases) { organ in organButton(organ) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("organPicker")
        }
    }

    private func organButton(_ organ: PlantOrgan) -> some View {
        let selected = model.organ == organ
        return Button {
            model.organ = organ
            Haptics.tap()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: organ.symbol).font(.system(size: 20, weight: .semibold)).frame(height: 24)
                Text(organ.title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(selected ? Color.white : Kit.blue)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(selected ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.tint),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(organ.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var cropCard: some View {
        Toggle(isOn: $model.squareCrop) {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crop", solid: false, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Crop to centre square").font(.subheadline.weight(.semibold))
                    Text("Helps when the plant is small in the photo.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .tint(Kit.blue)
        .accessibilityIdentifier("cropToggle")
        .kitCard()
    }
}

// MARK: Waiting and failure

struct IdentifyingScreen: View {
    let photo: UIImage?
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            PlantPhoto(image: photo)
                .frame(width: 240, height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                .padding(18)
                .viewfinder(inset: 2, length: 44)
            ProgressView().controlSize(.large).tint(.white)
            VStack(spacing: 6) {
                Text("Identifying…").font(.title2.bold())
                    .accessibilityIdentifier("identifyingText")
                Text("Comparing your photo with Pl@ntNet's plant images.").font(.subheadline).opacity(0.92)
            }
            .multilineTextAlignment(.center)
            Button(action: onCancel) {
                Text("Cancel")
                    .font(.headline)
                    .padding(.horizontal, 28)
                    .frame(minHeight: 48)
                    .background(.white.opacity(0.18), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("cancelIdentifyButton")
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Kit.gradient.ignoresSafeArea())
    }
}

/// Says what went wrong and keeps the photo, so nothing has to be taken again.
struct FailedScreen: View {
    let photo: UIImage?
    let message: String
    let showFreeNote: Bool
    let onRetry: () -> Void
    let onChangePhotos: () -> Void

    private var icon: String {
        message == IdentifyError.offline.localizedDescription ? "wifi.slash" : "exclamationmark.triangle.fill"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                PlantPhoto(image: photo)
                    .frame(width: 190, height: 190)
                    .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        KitIconBox(systemName: icon, size: 60).offset(x: 16, y: 16)
                    }
                    .padding(.top, 24)
                    .padding(.bottom, 14)
                Text("Couldn't identify").font(.title2.bold())
                Text(message).foregroundStyle(.secondary)
                    .accessibilityIdentifier("errorText")
                if showFreeNote {
                    Text("This try was not counted as a free identification.").font(.footnote).foregroundStyle(.secondary)
                }
                Button("Try Again", action: onRetry)
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("retryButton")
                Button("Change Photos", action: onChangePhotos)
                    .buttonStyle(KitSecondaryButtonStyle())
                    .accessibilityIdentifier("changePhotosButton")
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .background(Kit.page.ignoresSafeArea())
    }
}
