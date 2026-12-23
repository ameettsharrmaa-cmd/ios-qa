import Foundation

/// A plant saved in My Garden. Stored in garden.json; the photo is a separate JPEG file.
struct GardenPlant: Codable, Identifiable, Hashable {
    var id: UUID
    var nickname: String
    var scientificName: String
    var commonName: String
    var family: String
    var addedAt: Date
    var lastWatered: Date?
    var waterEveryDays: Int
    var remindersOn: Bool
    var notes: String
    var photoFile: String?

    init(id: UUID = UUID(), nickname: String, scientificName: String, commonName: String = "",
         family: String = "", addedAt: Date = Date(), lastWatered: Date? = nil, waterEveryDays: Int = 7,
         remindersOn: Bool = false, notes: String = "", photoFile: String? = nil) {
        self.id = id
        self.nickname = nickname
        self.scientificName = scientificName
        self.commonName = commonName
        self.family = family
        self.addedAt = addedAt
        self.lastWatered = lastWatered
        self.waterEveryDays = WateringSchedule.clampDays(waterEveryDays)
        self.remindersOn = remindersOn
        self.notes = notes
        self.photoFile = photoFile
    }

    /// Nickname, else common name, else scientific name.
    var title: String {
        let n = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { return n }
        return commonName.isEmpty ? scientificName : commonName
    }
}
