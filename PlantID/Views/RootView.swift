import AVFoundation
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

enum AppTab: Hashable { case garden, water, light, settings }

/// The app's root: four tabs around a camera button. As soon as there is a photo,
/// the identify flow takes over the whole screen until the user starts over.
@MainActor
struct RootView: View {
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var garden: GardenStore
    @StateObject private var model = IdentifyModel()

    @State private var tab: AppTab = .garden
    @State private var path: [UUID] = []
    @State private var showCamera = false
    @State private var cameraOff = false
    @State private var showImporter = false
    @State private var showPhotoPicker = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var paywall: PaywallTrigger?
    @State private var addDraft: PlantDraft?
    @State private var toast: String?
    @State private var pendingToast: String?

    private let tabs = [
        KitTab(AppTab.garden, "Garden", "leaf.fill"),
        KitTab(AppTab.water, "Water", "drop.fill"),
        KitTab(AppTab.light, "Light", "sun.max.fill"),
        KitTab(AppTab.settings, "Settings", "gearshape.fill"),
    ]

    var body: some View {
        ZStack {
            if model.phase == .pick {
                tabsScreen
            } else {
                IdentifyFlowView(model: model, onOpenGarden: openGarden)
            }
        }
        .tint(Kit.blue)
        .overlay {
            if model.phase == .pick && model.isLoading {
                ProgressView("Opening photos…")
                    .tint(Kit.blue)
                    .padding(24)
                    .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
            }
        }
        .alert("Couldn't open the photo", isPresented: Binding(get: { model.photoProblem != nil },
                                                               set: { if !$0 { model.photoProblem = nil } }),
               presenting: model.photoProblem) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text("\($0) Please choose another one.") }
        .alert("Couldn't save your garden", isPresented: $garden.saveFailed) {
            Button("OK", role: .cancel) {}
        } message: { Text("Your iPhone may be full. Free up some space, or your latest changes will be lost.") }
        .alert("The camera is off", isPresented: $cameraOff) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Allow the camera for Plant ID in Settings to take a photo.") }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                showCamera = false
                if let image { model.add([image]) }
            }
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            importFiles(result)
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItems,
                      maxSelectionCount: IdentifyModel.maxPhotos, matching: .images)
        .onChange(of: pickerItems) { _, items in loadPicked(items) }
    }

    private var tabsScreen: some View {
        NavigationStack(path: $path) {
            tabContent
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    KitTabBar(tabs: tabs, selection: $tab, actionIcon: "camera.fill", actionLabel: "Identify a plant",
                              actionID: "cameraButton", action: takePhoto)
                }
                .navigationTitle("Plant ID")
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: UUID.self) { id in PlantDetailView(plantID: id) }
        }
        .toast($toast)
        .sheet(item: $paywall) { trigger in PaywallView(reason: trigger.reason) }
        .sheet(item: $addDraft, onDismiss: showPendingToast) { draft in
            AddPlantSheet(draft: draft) { plant, photo in
                garden.add(plant, photo: photo)
                Haptics.success()
                pendingToast = "Added to My Garden"
            }
        }
    }

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .garden:
            GardenHomeView(capture: captureActions, open: openPlant, water: water, add: startAdd, showPaywall: openPaywall)
        case .water:
            WaterView(open: openPlant, water: water, add: startAdd, showPaywall: { reason in
                paywall = PaywallTrigger(reason: reason)
            })
        case .light:
            LightMeterView()
        case .settings:
            SettingsView(showPaywall: openPaywall)
        }
    }

    private var captureActions: CaptureActions {
        CaptureActions(camera: takePhoto,
                       library: { showPhotoPicker = true },
                       files: { showImporter = true },
                       sample: { model.add([GardenStore.samplePhoto(hue: 0.3)]) })
    }

    // MARK: Actions

    private func openPlant(_ id: UUID) { path.append(id) }

    private func openPaywall() { paywall = PaywallTrigger(reason: nil) }

    private func openGarden() {
        path = []
        tab = .garden
        model.reset()
    }

    private func water(_ id: UUID) {
        garden.markWatered(id)
        Haptics.success()
        toast = "Marked as watered"
    }

    private func startAdd() {
        guard garden.canAdd(isPro: pro.isPro) else {
            paywall = PaywallTrigger(reason: "The free plan holds \(Config.freeGardenPlants) plants. Go Pro for an unlimited garden.")
            return
        }
        addDraft = PlantDraft(plant: GardenPlant(nickname: "", scientificName: ""), photo: nil, editableSpecies: true)
    }

    private func showPendingToast() {
        if let text = pendingToast {
            toast = text
            pendingToast = nil
        }
    }

    private func takePhoto() {
        // Leaving the light meter stops its capture session, which would otherwise hold the camera.
        if tab == .light { tab = .garden }
        guard CameraPicker.isAvailable else {
            showImporter = true
            return
        }
        // Without permission the camera would only show a black picture.
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted: cameraOff = true
        default: showCamera = true
        }
    }

    private func loadPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        Task {
            await model.load(count: items.count) { await PickedPhotos.load(items) }
            pickerItems = []
        }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, !urls.isEmpty else { return }
        Task { await model.load(count: urls.count) { await PickedPhotos.load(files: urls) } }
    }
}

enum PickedPhotos {
    /// Not on the main thread: a file in iCloud is downloaded first.
    static func load(files: [URL]) async -> [UIImage] {
        await Task.detached(priority: .userInitiated) { () -> [UIImage] in
            var images: [UIImage] = []
            for url in files.prefix(3) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url), let img = UIImage(data: data) { images.append(img) }
            }
            return images
        }.value
    }

    static func load(_ items: [PhotosPickerItem]) async -> [UIImage] {
        var images: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                images.append(img)
            }
        }
        return images
    }
}
