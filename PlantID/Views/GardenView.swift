import SwiftUI

/// The ways to start an identification.
struct CaptureActions {
    let camera: () -> Void
    let library: () -> Void
    let files: () -> Void
    /// Simulator QA only (`-mockAPI`, Debug builds).
    let sample: () -> Void
}

/// Home: a viewfinder to identify a plant, then the user's own plants as a photo garden.
@MainActor
struct GardenHomeView: View {
    let capture: CaptureActions
    let open: (UUID) -> Void
    let water: (UUID) -> Void
    let add: () -> Void
    let showPaywall: () -> Void

    @EnvironmentObject var garden: GardenStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var limiter: DailyLimiter
    @State private var pendingDelete: GardenPlant?

    var body: some View {
        HeroPage {
            KitHero(eyebrow: "Plant ID", title: "What plant is this?") {
                HeroCrown(action: showPaywall)
            } extra: {
                CapturePanel(capture: capture, remaining: pro.isPro ? nil : limiter.remaining, limit: limiter.limit)
            }
        } content: {
            if garden.plants.isEmpty {
                emptyGarden
            } else {
                fullGarden
            }
        }
        .confirmationDialog("Delete this plant?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible,
                            presenting: pendingDelete) { plant in
            Button("Delete \(plant.title)", role: .destructive) {
                garden.delete(plant.id)
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { _ in
            Text("Its photo, notes and reminders will be removed.")
        }
    }

    @ViewBuilder private var emptyGarden: some View {
        KitEmpty(systemName: "leaf", title: "Your garden is empty",
                 message: "Identify a plant and tap Add to My Garden, or add one yourself.")
        Button(action: add) { Label("Add Plant", systemImage: "plus") }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("emptyAddButton")
        PhotoTips()
    }

    @ViewBuilder private var fullGarden: some View {
        let due = WateringPlan(plants: garden.plants, now: Date()).due
        if !due.isEmpty {
            KitSectionTitle("Thirsty now")
            ThirstyStrip(plants: due, open: open, water: water)
        }
        HStack {
            KitSectionTitle("My Garden")
            Button(action: add) { KitCircleIcon(systemName: "plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Plant")
                .accessibilityIdentifier("addPlantButton")
        }
        GardenMosaic(plants: garden.plants, open: open, water: water, delete: { plant in pendingDelete = plant })
        if !pro.isPro {
            Text("\(garden.plants.count) of \(Config.freeGardenPlants) plants on the free plan.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("gardenCountText")
        }
    }
}

/// The camera frame in the hero, with the library and Files shortcuts under it.
@MainActor
struct CapturePanel: View {
    let capture: CaptureActions
    /// nil for Pro, where there is no daily limit.
    let remaining: Int?
    let limit: Int

    var body: some View {
        VStack(spacing: 14) {
            Button(action: capture.camera) { frame }
                .buttonStyle(.plain)
                .accessibilityLabel("Take Photo")
                .accessibilityIdentifier("takePhotoButton")
            HStack(spacing: 10) {
                Button(action: capture.library) { pill("Photos", "photo.on.rectangle") }
                    .accessibilityLabel("Choose Photos")
                    .accessibilityIdentifier("choosePhotosButton")
                Button(action: capture.files) { pill("Files", "folder") }
                    .accessibilityLabel("Import from Files")
                    .accessibilityIdentifier("importFilesButton")
                #if DEBUG
                if LaunchArgs.mockAPI || LaunchArgs.mockOffline {
                    Button(action: capture.sample) { pill("Sample", "wand.and.stars") }
                        .accessibilityLabel("Use Sample Photo")
                        .accessibilityIdentifier("samplePhotoButton")
                }
                #endif
            }
            .buttonStyle(.plain)
            if let remaining { meter(remaining) }
        }
    }

    private var frame: some View {
        VStack(spacing: 10) {
            Image(systemName: "camera.fill")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .frame(width: 80, height: 80)
                .background(Color.white, in: Circle())
                .shadow(color: .black.opacity(0.15), radius: 10, y: 5)
            Text("Take Photo").font(.headline)
        }
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .viewfinder()
        .contentShape(Rectangle())
    }

    private func pill(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Color.white.opacity(0.2), in: Capsule())
            .contentShape(Capsule())
    }

    private func meter(_ left: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<max(limit, 0), id: \.self) { i in
                    Circle().fill(Color.white.opacity(i < left ? 1 : 0.35)).frame(width: 7, height: 7)
                }
            }
            .accessibilityHidden(true)
            Text("\(left) of \(limit) free identifications left today")
                .font(.footnote)
                .accessibilityIdentifier("remainingText")
        }
        .frame(maxWidth: .infinity)
    }
}

/// Plants that need water now. One card fills the width, several scroll sideways.
@MainActor
struct ThirstyStrip: View {
    let plants: [GardenPlant]
    let open: (UUID) -> Void
    let water: (UUID) -> Void

    var body: some View {
        if let only = plants.first, plants.count == 1 {
            card(only)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(plants) { plant in card(plant).frame(width: 262) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .padding(.horizontal, -16)
            .padding(.vertical, -8)
        }
    }

    private func card(_ plant: GardenPlant) -> some View {
        WaterCard(plant: plant, due: true, open: { open(plant.id) }, water: { water(plant.id) })
    }
}

/// Photo wall: rows of one tall photo next to two smaller ones, changing sides on every row.
@MainActor
struct GardenMosaic: View {
    let plants: [GardenPlant]
    let open: (UUID) -> Void
    let water: (UUID) -> Void
    let delete: (GardenPlant) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Row: Identifiable {
        let id: Int
        let plants: [GardenPlant]
    }

    private static let tall: CGFloat = 270
    private static let gap: CGFloat = 10

    /// Very large text needs the full width, so every plant gets its own row then.
    private var rows: [Row] {
        let size = typeSize.isAccessibilitySize ? 1 : 3
        return stride(from: 0, to: plants.count, by: size).map { start in
            Row(id: start / size, plants: Array(plants[start..<min(start + size, plants.count)]))
        }
    }

    var body: some View {
        LazyVStack(spacing: Self.gap) {
            ForEach(rows) { row in rowView(row) }
        }
    }

    @ViewBuilder private func rowView(_ row: Row) -> some View {
        if row.plants.count == 3 {
            HStack(spacing: Self.gap) {
                if row.id % 2 == 0 {
                    tile(row.plants[0], Self.tall)
                    pair(row.plants[1], row.plants[2])
                } else {
                    pair(row.plants[0], row.plants[1])
                    tile(row.plants[2], Self.tall)
                }
            }
        } else if row.plants.count == 2 {
            HStack(spacing: Self.gap) {
                tile(row.plants[0], 200)
                tile(row.plants[1], 200)
            }
        } else if let plant = row.plants.first {
            tile(plant, 240)
        }
    }

    private func pair(_ first: GardenPlant, _ second: GardenPlant) -> some View {
        let height = (Self.tall - Self.gap) / 2
        return VStack(spacing: Self.gap) {
            tile(first, height)
            tile(second, height)
        }
    }

    private func tile(_ plant: GardenPlant, _ height: CGFloat) -> some View {
        Button { open(plant.id) } label: { GardenTile(plant: plant, height: height) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("plantRow")
            .contextMenu {
                Button { water(plant.id) } label: { Label("Watered", systemImage: "drop.fill") }
                Button(role: .destructive) { delete(plant) } label: { Label("Delete", systemImage: "trash") }
            }
            .accessibilityAction(named: "Watered") { water(plant.id) }
            .accessibilityAction(named: "Delete") { delete(plant) }
            .id(plant.id)
    }
}

/// One plant as a photo with its name and watering status on it.
@MainActor
struct GardenTile: View {
    let plant: GardenPlant
    let height: CGFloat

    private var due: Bool {
        WateringSchedule.isDue(lastWatered: plant.lastWatered, everyDays: plant.waterEveryDays, now: Date())
    }

    private var toxic: Bool { CareLibrary.shared.lookup(plant.scientificName)?.isToxicToPets ?? false }

    var body: some View {
        GardenPhoto(plant: plant)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) { caption }
            .overlay(alignment: .topTrailing) {
                if toxic { paw }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(plant.title).font(.subheadline.weight(.bold)).lineLimit(2).multilineTextAlignment(.leading)
            Label(WateringPlan.status(plant, now: Date()), systemImage: due ? "drop.fill" : "drop")
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, due ? 8 : 0)
                .padding(.vertical, due ? 4 : 0)
                .background(due ? Kit.blue : Color.clear, in: Capsule())
        }
        .foregroundStyle(.white)
        .padding(12)
    }

    private var paw: some View {
        Image(systemName: "pawprint.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(Theme.danger, in: Circle())
            .padding(9)
            .accessibilityLabel("Toxic to pets")
    }
}
