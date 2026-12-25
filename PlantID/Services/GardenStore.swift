import Foundation
import UIKit

/// My Garden: plants.json plus one JPEG per plant, in Application Support/Garden. On-device only.
@MainActor
final class GardenStore: ObservableObject {
    @Published private(set) var plants: [GardenPlant] = []
    let dir: URL
    private let remindersEnabled: Bool
    /// The last save failed, for example because the iPhone is full. Shown as an alert.
    @Published var saveFailed = false
    private var toldAboutSaving = false
    private var unsaved = false
    /// The file is there but can't be read yet (the iPhone is locked). It must not be written over.
    private var unread = false

    var photosDir: URL { dir.appendingPathComponent("photos", isDirectory: true) }
    private var fileURL: URL { dir.appendingPathComponent("garden.json") }

    /// `directory` is injected by unit tests (which also disable notifications).
    init(directory: URL? = nil, remindersEnabled: Bool = true) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = directory ?? base.appendingPathComponent("Garden", isDirectory: true)
        self.remindersEnabled = remindersEnabled && directory == nil
        if directory == nil && LaunchArgs.resetData {
            try? FileManager.default.removeItem(at: dir)
        }
        try? FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
        load()
        if directory == nil && LaunchArgs.sampleData && plants.isEmpty { seedSamples() }
    }

    nonisolated static func canAdd(count: Int, isPro: Bool) -> Bool {
        isPro || count < Config.freeGardenPlants
    }

    func canAdd(isPro: Bool) -> Bool { Self.canAdd(count: plants.count, isPro: isPro) }

    func plant(_ id: UUID) -> GardenPlant? { plants.first { $0.id == id } }

    func photoURL(for plant: GardenPlant) -> URL? {
        guard let file = plant.photoFile else { return nil }
        return photosDir.appendingPathComponent(file)
    }

    func photo(for plant: GardenPlant) -> UIImage? {
        guard let url = photoURL(for: plant), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    @discardableResult
    func add(_ plant: GardenPlant, photo: UIImage?) -> GardenPlant {
        var p = plant
        if let photo, let data = ImagePrep.jpegForUpload(photo) {
            let name = "\(p.id.uuidString).jpg"
            do {
                try data.write(to: photosDir.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
                p.photoFile = name
            } catch {
                p.photoFile = nil
            }
        }
        plants.insert(p, at: 0)
        save()
        return p
    }

    func update(_ plant: GardenPlant) {
        guard let i = plants.firstIndex(where: { $0.id == plant.id }) else { return }
        var p = plant
        p.waterEveryDays = WateringSchedule.clampDays(p.waterEveryDays)
        plants[i] = p
        save()
        reschedule(p)
    }

    func markWatered(_ id: UUID, at date: Date = Date()) {
        guard var p = plant(id) else { return }
        p.lastWatered = date
        update(p)
    }

    func delete(_ id: UUID) {
        guard let i = plants.firstIndex(where: { $0.id == id }) else { return }
        let p = plants.remove(at: i)
        if let url = photoURL(for: p) { try? FileManager.default.removeItem(at: url) }
        if remindersEnabled { WateringReminders.cancel(p.id) }
        save()
    }

    /// Reminders are a Pro feature; without Pro all pending ones are removed.
    func rescheduleReminders(isPro: Bool) {
        guard remindersEnabled else { return }
        for p in plants {
            if isPro { WateringReminders.schedule(p) } else { WateringReminders.cancel(p.id) }
        }
    }

    private func reschedule(_ p: GardenPlant) {
        guard remindersEnabled else { return }
        WateringReminders.schedule(p)
    }

    // MARK: Persistence

    func load() {
        unread = false
        guard FileManager.default.fileExists(atPath: fileURL.path) else { plants = []; return }
        guard let data = try? Data(contentsOf: fileURL) else { unread = true; return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let list = try? decoder.decode([GardenPlant].self, from: data) else {
            // Keep a copy of the damaged file: the next save replaces it. The size in the name avoids a copy per launch.
            try? FileManager.default.copyItem(at: fileURL, to: dir.appendingPathComponent("garden-unreadable-\(data.count).json"))
            plants = []
            return
        }
        plants = list
    }

    /// The app is in front again: read or write what was not possible while the iPhone was locked.
    func catchUp() {
        if unread {
            let new = plants
            load()
            guard !unread, !new.isEmpty else { return }
            plants = new + plants
            save()
        } else if unsaved {
            save()
        }
    }

    private func save() {
        guard !unread else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(plants) else { return }
        do {
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            unsaved = false
            toldAboutSaving = false
        } catch {
            unsaved = true
            // On a locked iPhone writing never works; `catchUp` tries again.
            guard !toldAboutSaving, UIApplication.shared.isProtectedDataAvailable else { return }
            toldAboutSaving = true
            saveFailed = true
        }
    }

    // MARK: Sample data for QA and screenshots

    nonisolated static func samplePhoto(hue: CGFloat) -> UIImage {
        let size = CGSize(width: 600, height: 600)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(hue: hue, saturation: 0.35, brightness: 0.92, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: 0.08, saturation: 0.55, brightness: 0.55, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 200, y: 420, width: 200, height: 150), cornerRadius: 18).fill()
            UIColor(hue: 0.37, saturation: 0.75, brightness: 0.62, alpha: 1).setFill()
            for i in 0..<5 {
                let angle = CGFloat(i) * 0.5 - 1.0
                let leaf = UIBezierPath(ovalIn: CGRect(x: -45, y: -150, width: 90, height: 170))
                leaf.apply(CGAffineTransform(rotationAngle: angle))
                leaf.apply(CGAffineTransform(translationX: 300, y: 410))
                leaf.fill()
            }
        }
    }

    private func seedSamples() {
        let cal = Calendar.current
        let now = Date()
        let samples: [(GardenPlant, CGFloat)] = [
            (GardenPlant(nickname: "Monty", scientificName: "Monstera deliciosa", commonName: "Swiss cheese plant",
                         family: "Araceae", lastWatered: cal.date(byAdding: .day, value: -8, to: now),
                         waterEveryDays: 7, notes: "Living room, east window."), 0.30),
            (GardenPlant(nickname: "Spidey", scientificName: "Chlorophytum comosum", commonName: "Spider plant",
                         family: "Asparagaceae", lastWatered: cal.date(byAdding: .day, value: -2, to: now),
                         waterEveryDays: 6, notes: "Hanging basket in the kitchen."), 0.15),
            (GardenPlant(nickname: "", scientificName: "Zamioculcas zamiifolia", commonName: "ZZ plant",
                         family: "Araceae", lastWatered: cal.date(byAdding: .day, value: -5, to: now),
                         waterEveryDays: 14), 0.55),
        ]
        for (plant, hue) in samples.reversed() {
            add(plant, photo: Self.samplePhoto(hue: hue))
        }
    }
}
