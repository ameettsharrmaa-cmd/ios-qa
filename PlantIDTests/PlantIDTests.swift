import XCTest
import UIKit
@testable import PlantID

private var utc: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}

private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
    var parts = DateComponents()
    parts.year = y
    parts.month = m
    parts.day = d
    parts.hour = h
    parts.minute = min
    return utc.date(from: parts)!
}

final class DecodingTests: XCTestCase {

    func testDecodesSlimProxyResponseBestFirst() throws {
        let json = """
        [
          {"scientificName":"Epipremnum aureum","commonNames":["Golden pothos"],"family":"Araceae","genus":"Epipremnum","score":0.05,"images":[]},
          {"scientificName":"Monstera deliciosa","commonNames":["Swiss cheese plant","Monstera"],"family":"Araceae","genus":"Monstera",
           "score":0.91,"images":["https://bs.plantnet.org/image/m/abc.jpg","not a url","ftp://x.org/a.jpg"]}
        ]
        """
        let list = try PlantMatch.decodeList(Data(json.utf8))
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].scientificName, "Monstera deliciosa")
        XCTAssertEqual(list[0].displayName, "Swiss cheese plant")
        XCTAssertEqual(list[0].percent, 91)
        XCTAssertEqual(list[0].family, "Araceae")
        XCTAssertEqual(list[0].genus, "Monstera")
        XCTAssertEqual(list[0].images.map(\.absoluteString), ["https://bs.plantnet.org/image/m/abc.jpg"])
        XCTAssertEqual(list[1].displayName, "Golden pothos")
    }

    func testMissingOptionalFieldsAndClampedScore() throws {
        let json = #"[{"scientificName":"Ficus lyrata","score":1.7},{"scientificName":"Hedera helix"}]"#
        let list = try PlantMatch.decodeList(Data(json.utf8))
        XCTAssertEqual(list[0].score, 1)
        XCTAssertEqual(list[0].displayName, "Ficus lyrata")
        XCTAssertTrue(list[0].commonNames.isEmpty)
        XCTAssertEqual(list[1].score, 0)
        XCTAssertEqual(list[1].family, "")
    }

    func testRejectsMissingScientificName() {
        XCTAssertThrowsError(try PlantMatch.decodeList(Data(#"[{"score":0.5}]"#.utf8)))
        XCTAssertThrowsError(try PlantMatch.decodeList(Data(#"{"error":"x"}"#.utf8)))
    }

    func testEncodeRoundTrip() throws {
        let m = PlantMatch(scientificName: "Aloe vera", commonNames: ["Aloe"], family: "Asphodelaceae", genus: "Aloe",
                           score: 0.5, images: [URL(string: "https://example.org/a.jpg")!])
        let back = try PlantMatch.decodeList(JSONEncoder().encode([m]))
        XCTAssertEqual(back, [m])
    }

    func testBundledMockResults() {
        let list = MockIdentifier.sampleResults(bundle: Bundle(for: GardenStore.self))
        XCTAssertEqual(list.first?.scientificName, "Monstera deliciosa")
        XCTAssertEqual(list.count, 3)
    }

    func testStatusMapping() {
        XCTAssertNil(IdentifyError.from(status: 200))
        XCTAssertEqual(IdentifyError.from(status: 401), .unauthorized)
        XCTAssertEqual(IdentifyError.from(status: 404), .notAPlant)
        XCTAssertEqual(IdentifyError.from(status: 429), .rateLimited)
        XCTAssertEqual(IdentifyError.from(status: 502), .server(502))
    }

    func testMultipartAndRequest() throws {
        var form = MultipartForm(boundary: "BOUND")
        form.addFile(name: "images", filename: "a.jpg", mimeType: "image/jpeg", data: Data([0xFF, 0xD8, 0xFF]))
        form.addField(name: "organ", value: "leaf")
        let text = String(decoding: form.finished, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("--BOUND\r\n"))
        XCTAssertTrue(text.contains("name=\"images\"; filename=\"a.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"))
        XCTAssertTrue(text.contains("name=\"organ\"\r\n\r\nleaf\r\n"))
        XCTAssertTrue(text.hasSuffix("--BOUND--\r\n"))
        XCTAssertEqual(form.contentType, "multipart/form-data; boundary=BOUND")

        let remote = RemoteIdentifier(baseURL: URL(string: "https://example.org/plantid")!, token: "tok")
        let req = remote.makeRequest(images: [Data([1, 2, 3])], organ: .flower)
        XCTAssertEqual(req.url?.absoluteString, "https://example.org/plantid/v1/identify")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-App-Token"), "tok")
        XCTAssertTrue(req.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        let body = String(decoding: try XCTUnwrap(req.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("flower"))
    }

    func testImagePrepGeometry() {
        XCTAssertEqual(ImagePrep.scaledSize(for: CGSize(width: 4000, height: 3000)), CGSize(width: 1600, height: 1200))
        XCTAssertEqual(ImagePrep.scaledSize(for: CGSize(width: 800, height: 600)), CGSize(width: 800, height: 600))
        XCTAssertEqual(ImagePrep.centerSquareRect(for: CGSize(width: 400, height: 300)), CGRect(x: 50, y: 0, width: 300, height: 300))
        let img = GardenStore.samplePhoto(hue: 0.3)
        XCTAssertNotNil(ImagePrep.jpegForUpload(img))
        XCTAssertEqual(ImagePrep.cropCenterSquare(img).size.width, ImagePrep.cropCenterSquare(img).size.height)
    }
}

/// Waits like a slow network, then answers. Never fails when cancelled, like a late answer.
private struct SlowIdentifier: PlantIdentifying {
    func identify(images: [Data], organ: PlantOrgan) async throws -> [PlantMatch] {
        try? await Task.sleep(nanoseconds: 300_000_000)
        return MockIdentifier.sampleResults(bundle: Bundle(for: GardenStore.self))
    }
}

@MainActor
final class IdentifyModelTests: XCTestCase {
    private let photo = GardenStore.samplePhoto(hue: 0.3)

    func testIdentifyShowsResults() async {
        let model = IdentifyModel(service: SlowIdentifier())
        model.add([photo])
        let success = await model.identify()
        XCTAssertTrue(success)
        XCTAssertEqual(model.phase, .results)
        XCTAssertEqual(model.matches.count, 3)
    }

    func testCancelKeepsThePhotosAndIgnoresTheLateAnswer() async throws {
        let model = IdentifyModel(service: SlowIdentifier())
        model.add([photo])
        let running = Task { await model.identify() }
        while model.phase != .identifying { try await Task.sleep(nanoseconds: 5_000_000) }
        model.cancel()
        XCTAssertEqual(model.phase, .confirm)
        let success = await running.value
        XCTAssertFalse(success, "Not counted")
        XCTAssertEqual(model.phase, .confirm)
        XCTAssertEqual(model.photos.count, 1)
    }

    func testPhotosThatLoadLate() async throws {
        let model = IdentifyModel(service: SlowIdentifier())
        model.add([photo])
        let late = photo
        let loading = Task {
            await model.load(count: 1) {
                try? await Task.sleep(nanoseconds: 200_000_000)
                return [late]
            }
        }
        while !model.isLoading { try await Task.sleep(nanoseconds: 5_000_000) }
        let success = await model.identify()
        XCTAssertFalse(success, "Identify waits for the photos")
        model.reset()
        XCTAssertFalse(model.isLoading)
        await loading.value
        XCTAssertEqual(model.phase, .pick, "Start Over is not undone by a late photo")
        XCTAssertTrue(model.photos.isEmpty)
    }

    func testPhotoThatCannotBeOpened() async {
        let model = IdentifyModel(service: SlowIdentifier())
        await model.load(count: 1) { [] }
        XCTAssertNotNil(model.photoProblem)
        XCTAssertEqual(model.phase, .pick)
    }
}

@MainActor
final class DailyLimiterTests: XCTestCase {

    func testThreePerDayThenResetsTomorrow() {
        let suite = "plantid-limiter-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var now = date(2026, 12, 18, 10)
        let limiter = DailyLimiter(limit: 3, defaults: defaults, calendar: utc, now: { now })

        XCTAssertEqual(limiter.remaining, 3)
        for _ in 0..<3 {
            XCTAssertTrue(limiter.canIdentify(isPro: false))
            limiter.recordUse(isPro: false)
        }
        XCTAssertFalse(limiter.canIdentify(isPro: false))
        XCTAssertTrue(limiter.canIdentify(isPro: true))
        XCTAssertEqual(limiter.remaining, 0)

        // Persists across instances on the same day.
        let again = DailyLimiter(limit: 3, defaults: defaults, calendar: utc, now: { now })
        XCTAssertEqual(again.usedToday, 3)

        now = date(2026, 12, 19, 0, 5)
        limiter.refresh()
        XCTAssertEqual(limiter.usedToday, 0)
        XCTAssertTrue(limiter.canIdentify(isPro: false))
    }

    func testProUseIsNotCounted() {
        let suite = "plantid-limiter-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let limiter = DailyLimiter(limit: 3, defaults: defaults, calendar: utc, now: { date(2026, 12, 18) })
        limiter.recordUse(isPro: true)
        XCTAssertEqual(limiter.usedToday, 0)
    }

    func testDayStamp() {
        XCTAssertEqual(DailyLimiter.dayStamp(date(2026, 3, 7, 23, 59), calendar: utc), "2026-03-07")
    }
}

@MainActor
final class GardenStoreTests: XCTestCase {

    private func tempStore() -> (GardenStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("garden-\(UUID().uuidString)")
        return (GardenStore(directory: dir), dir)
    }

    func testDamagedFileIsKeptAside() throws {
        let (first, dir) = tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("not json".utf8).write(to: first.dir.appendingPathComponent("garden.json"))
        let store = GardenStore(directory: dir)
        XCTAssertTrue(store.plants.isEmpty)
        store.add(GardenPlant(nickname: "Monty", scientificName: ""), photo: nil)
        XCTAssertEqual(GardenStore(directory: dir).plants.count, 1)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names.filter { $0.hasPrefix("garden-unreadable") }.count, 1)
    }

    func testAddUpdateWaterDeleteAndPersist() throws {
        let (store, dir) = tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(store.plants.isEmpty)

        let a = store.add(GardenPlant(nickname: "Monty", scientificName: "Monstera deliciosa"), photo: GardenStore.samplePhoto(hue: 0.3))
        store.add(GardenPlant(nickname: "", scientificName: "Hedera helix", commonName: "English ivy"), photo: nil)
        XCTAssertEqual(store.plants.count, 2)
        XCTAssertEqual(store.plants[0].title, "English ivy")
        XCTAssertNotNil(store.photo(for: a))

        var edited = try XCTUnwrap(store.plant(a.id))
        edited.notes = "East window"
        edited.waterEveryDays = 500
        store.update(edited)
        XCTAssertEqual(store.plant(a.id)?.notes, "East window")
        XCTAssertEqual(store.plant(a.id)?.waterEveryDays, WateringSchedule.maxDays)

        let watered = date(2026, 12, 18, 8)
        store.markWatered(a.id, at: watered)
        XCTAssertEqual(store.plant(a.id)?.lastWatered, watered)

        let reloaded = GardenStore(directory: dir)
        XCTAssertEqual(reloaded.plants.count, 2)
        XCTAssertEqual(reloaded.plant(a.id)?.notes, "East window")
        XCTAssertEqual(reloaded.plant(a.id)?.lastWatered, watered)

        let photoURL = try XCTUnwrap(reloaded.photoURL(for: try XCTUnwrap(reloaded.plant(a.id))))
        reloaded.delete(a.id)
        XCTAssertEqual(reloaded.plants.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: photoURL.path))
        XCTAssertEqual(GardenStore(directory: dir).plants.count, 1)
    }

    func testFreeLimit() {
        XCTAssertTrue(GardenStore.canAdd(count: 2, isPro: false))
        XCTAssertFalse(GardenStore.canAdd(count: 3, isPro: false))
        XCTAssertTrue(GardenStore.canAdd(count: 50, isPro: true))
    }

    func testTitleFallbacks() {
        XCTAssertEqual(GardenPlant(nickname: "  Bob ", scientificName: "Aloe vera").title, "Bob")
        XCTAssertEqual(GardenPlant(nickname: " ", scientificName: "Aloe vera").title, "Aloe vera")
    }
}

final class CareLibraryTests: XCTestCase {

    private let library = CareLibrary.load(bundle: Bundle(for: GardenStore.self))

    func testBundledDataIsComplete() {
        XCTAssertGreaterThanOrEqual(library.entries.count, 55)
        for e in library.entries {
            XCTAssertFalse(e.commonName.isEmpty, e.scientificName)
            XCTAssertFalse(e.light.isEmpty, e.scientificName)
            XCTAssertFalse(e.water.isEmpty, e.scientificName)
            XCTAssertFalse(e.humidity.isEmpty, e.scientificName)
            XCTAssertTrue((1...60).contains(e.waterEveryDays), e.scientificName)
        }
        XCTAssertEqual(Set(library.entries.map(\.scientificName)).count, library.entries.count)
    }

    func testNormalize() {
        XCTAssertEqual(CareLibrary.normalize("Monstera deliciosa Liebm."), "monstera deliciosa")
        XCTAssertEqual(CareLibrary.normalize("Alocasia × amazonica"), "alocasia amazonica")
        XCTAssertEqual(CareLibrary.normalize("Alocasia x amazonica"), "alocasia amazonica")
        XCTAssertEqual(CareLibrary.normalize("Epipremnum aureum 'Marble Queen'"), "epipremnum aureum")
        XCTAssertEqual(CareLibrary.genus(of: "Ficus lyrata Warb."), "ficus")
    }

    func testLookupBySpeciesSynonymAndGenus() {
        XCTAssertEqual(library.lookup("Monstera deliciosa Liebm.")?.commonName, "Swiss cheese plant")
        XCTAssertEqual(library.lookup("Sansevieria trifasciata Prain")?.commonName, "Snake plant")
        XCTAssertEqual(library.lookup("Philodendron bipinnatifidum")?.commonName, "Lacy tree philodendron")
        XCTAssertEqual(library.lookup("Phalaenopsis aphrodite")?.commonName, "Moth orchid")
        XCTAssertNil(library.lookup("Ficus carica"), "No genus-level Ficus entry; must not guess a species")
        XCTAssertNil(library.lookup("Quercus robur"))
        XCTAssertNil(library.lookup(""))
    }

    func testToxicityFlags() {
        let monstera = library.lookup("Monstera deliciosa")
        XCTAssertEqual(monstera?.isToxicToPets, true)
        XCTAssertEqual(monstera?.toxicityText, "Toxic to cats and dogs")
        let spider = library.lookup("Chlorophytum comosum")
        XCTAssertEqual(spider?.isToxicToPets, false)
        XCTAssertEqual(library.lookup("Cycas revoluta")?.toxicToDogs, true)
        XCTAssertEqual(library.lookup("Spathiphyllum wallisii")?.toxicToCats, true)
    }
}

final class WateringScheduleTests: XCTestCase {

    func testNextWateringIsEveryNDaysAtNine() {
        let next = WateringSchedule.nextWatering(lastWatered: date(2026, 12, 1, 15), everyDays: 7,
                                                 now: date(2026, 12, 2, 10), calendar: utc)
        XCTAssertEqual(next, date(2026, 12, 8, 9))
    }

    func testOverdueGoesToNextNineAfterNow() {
        let early = WateringSchedule.nextWatering(lastWatered: date(2026, 12, 1), everyDays: 7,
                                                  now: date(2026, 12, 10, 8), calendar: utc)
        XCTAssertEqual(early, date(2026, 12, 10, 9))
        let late = WateringSchedule.nextWatering(lastWatered: date(2026, 12, 1), everyDays: 7,
                                                 now: date(2026, 12, 10, 10), calendar: utc)
        XCTAssertEqual(late, date(2026, 12, 11, 9))
    }

    func testNeverWateredStartsFromNow() {
        let next = WateringSchedule.nextWatering(lastWatered: nil, everyDays: 3, now: date(2026, 12, 18, 20), calendar: utc)
        XCTAssertEqual(next, date(2026, 12, 21, 9))
    }

    func testUpcomingSpacingAcrossMonthEnd() {
        let dates = WateringSchedule.upcoming(lastWatered: date(2026, 12, 20), everyDays: 5,
                                              now: date(2026, 12, 21), count: 3, calendar: utc)
        XCTAssertEqual(dates, [date(2026, 12, 25, 9), date(2026, 12, 30, 9), date(2027, 1, 4, 9)])
    }

    func testClampAndLabels() {
        XCTAssertEqual(WateringSchedule.clampDays(0), 1)
        XCTAssertEqual(WateringSchedule.clampDays(99), 60)
        let now = date(2026, 12, 18, 12)
        XCTAssertEqual(WateringSchedule.label(lastWatered: nil, everyDays: 7, now: now, calendar: utc), "Not watered yet")
        XCTAssertEqual(WateringSchedule.label(lastWatered: date(2026, 12, 11), everyDays: 7, now: now, calendar: utc), "Water today")
        XCTAssertEqual(WateringSchedule.label(lastWatered: date(2026, 12, 12), everyDays: 7, now: now, calendar: utc), "Water tomorrow")
        XCTAssertEqual(WateringSchedule.label(lastWatered: date(2026, 12, 18), everyDays: 7, now: now, calendar: utc), "Water in 7 days")
        XCTAssertEqual(WateringSchedule.daysUntil(date(2026, 12, 20, 1), now: now, calendar: utc), 2)
    }

    func testReminderIdentifiersPerPlant() {
        let id = UUID()
        let ids = WateringReminders.identifiers(for: id)
        XCTAssertEqual(ids.count, WateringReminders.perPlant)
        XCTAssertEqual(Set(ids).count, ids.count)
    }
}

final class LightLevelTests: XCTestCase {
    func testClassifyAndEstimate() {
        XCTAssertEqual(LightLevel.classify(lux: 300), .low)
        XCTAssertEqual(LightLevel.classify(lux: 5_000), .medium)
        XCTAssertEqual(LightLevel.classify(lux: 15_000), .brightIndirect)
        XCTAssertEqual(LightLevel.classify(lux: 60_000), .direct)
        // f/2, 1/100 s, ISO 100 -> EV100 = log2(400) -> 2.5 * 400 = 1000 lux.
        XCTAssertEqual(LightLevel.estimateLux(aperture: 2, exposureSeconds: 0.01, iso: 100), 1000, accuracy: 0.5)
        XCTAssertEqual(LightLevel.estimateLux(aperture: 0, exposureSeconds: 0.01, iso: 100), 0)
    }
}

final class WateringPlanTests: XCTestCase {
    private let now = date(2026, 12, 18, 12)

    private func plant(_ name: String, _ last: Date?, _ every: Int) -> GardenPlant {
        GardenPlant(nickname: name, scientificName: "Aloe vera", lastWatered: last, waterEveryDays: every)
    }

    func testSplitsDueAndUpcoming() {
        let plan = WateringPlan(plants: [
            plant("today", date(2026, 12, 11), 7),
            plant("soon", date(2026, 12, 16), 6),
            plant("late", date(2026, 12, 8), 7),
            plant("tomorrow", date(2026, 12, 12), 7),
            plant("far", date(2026, 12, 18), 30)
        ], now: now, calendar: utc)
        XCTAssertEqual(plan.due.map(\.nickname), ["late", "today"])
        XCTAssertEqual(plan.upcoming.map(\.plant.nickname), ["tomorrow", "soon", "far"])
        XCTAssertEqual(plan.upcoming.map(\.daysLeft), [1, 4, 30])
        XCTAssertEqual(plan.week.map(\.count), [2, 1, 0, 0, 1, 0, 0])
        XCTAssertEqual(plan.week.first?.date, date(2026, 12, 18, 0))
    }

    func testNeverWateredIsDueButNotLate() {
        let p = plant("new", nil, 7)
        XCTAssertEqual(WateringPlan(plants: [p], now: now, calendar: utc).due.count, 1)
        XCTAssertEqual(WateringPlan.status(p, now: now, calendar: utc), "Not watered yet")
        XCTAssertEqual(WateringPlan.remainingFraction(p, now: now, calendar: utc), 0)
    }

    func testStatusAndFraction() {
        XCTAssertEqual(WateringPlan.status(plant("a", date(2026, 12, 10), 7), now: now, calendar: utc), "1 day late")
        XCTAssertEqual(WateringPlan.status(plant("a", date(2026, 12, 8), 7), now: now, calendar: utc), "3 days late")
        XCTAssertEqual(WateringPlan.status(plant("a", date(2026, 12, 11), 7), now: now, calendar: utc), "Water today")
        XCTAssertEqual(WateringPlan.status(plant("a", date(2026, 12, 16), 4), now: now, calendar: utc), "Water in 2 days")
        XCTAssertEqual(WateringPlan.remainingFraction(plant("a", now, 7), now: now, calendar: utc), 1)
        XCTAssertEqual(WateringPlan.remainingFraction(plant("a", date(2026, 12, 16), 4), now: now, calendar: utc), 0.5, accuracy: 0.001)
        XCTAssertEqual(WateringPlan.remainingFraction(plant("a", date(2026, 12, 1), 4), now: now, calendar: utc), 0)
    }
}

final class MatchConfidenceTests: XCTestCase {
    func testLevelsAndAdvice() {
        XCTAssertEqual(MatchConfidence(score: 0.87), .strong)
        XCTAssertEqual(MatchConfidence(score: 0.5), .likely)
        XCTAssertEqual(MatchConfidence(score: 0.49), .uncertain)
        XCTAssertEqual(MatchConfidence(score: 0.19), .low)
        XCTAssertNil(MatchConfidence(score: 0.8).advice)
        XCTAssertNotNil(MatchConfidence(score: 0.3).advice)
        XCTAssertNotNil(MatchConfidence(score: 0).advice)
    }
}

final class ThumbnailTests: XCTestCase {
    func testDownsampleKeepsShapeAndLimitsSize() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("thumb-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(ImagePrep.jpegForUpload(GardenStore.samplePhoto(hue: 0.3))).write(to: url)
        let small = try XCTUnwrap(PlantThumbnails.downsample(url: url, maxPixels: 200))
        XCTAssertEqual(small.size.width, 200)
        XCTAssertEqual(small.size.height, 200)
        XCTAssertNil(PlantThumbnails.downsample(url: url.appendingPathExtension("missing"), maxPixels: 200))
    }
}
