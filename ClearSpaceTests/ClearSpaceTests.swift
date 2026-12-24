import XCTest
import CryptoKit
@testable import ClearSpace

final class SimilarityClustererTests: XCTestCase {

    /// Distance = |value[i] - value[j]|, so close numbers count as "similar".
    private func groups(_ values: [Float], window: Int = 60, threshold: Float = 0.45) -> [[Int]] {
        SimilarityClusterer.cluster(count: values.count, window: window, threshold: threshold) { i, j in
            abs(values[i] - values[j])
        }
    }

    func testGroupsCloseItemsAndIgnoresSingles() {
        XCTAssertEqual(groups([0, 0.1, 5, 9, 9.2, 9.3]), [[0, 1], [3, 4, 5]])
    }

    func testEmptyAndSingleInputs() {
        XCTAssertEqual(groups([]), [])
        XCTAssertEqual(groups([1]), [])
    }

    func testEachItemBelongsToOneGroupOnly() {
        let result = groups([0, 0.2, 0.4, 0.6])
        let flat = result.flatMap { $0 }
        XCTAssertEqual(flat.count, Set(flat).count)
    }

    func testWindowLimitsComparisons() {
        // Item 0 and item 3 are identical but 3 apart; window 2 must not link them.
        XCTAssertEqual(groups([0, 50, 100, 0], window: 2), [])
        XCTAssertEqual(groups([0, 50, 100, 0], window: 3), [[0, 3]])
    }

    func testNilDistanceIsSkipped() {
        let result = SimilarityClusterer.cluster(count: 3, window: 5, threshold: 1) { i, j in
            (i, j) == (0, 1) ? nil : 0
        }
        XCTAssertEqual(result, [[0, 2]])
    }

    func testBestIndexPicksLargestThenNewest() {
        XCTAssertEqual(SimilarityClusterer.bestIndex(pixelCounts: [10, 30, 20]), 1)
        XCTAssertEqual(SimilarityClusterer.bestIndex(pixelCounts: [30, 10, 30]), 2)
        XCTAssertEqual(SimilarityClusterer.bestIndex(pixelCounts: []), 0)
    }

    func testFavoritesAreKept() {
        XCTAssertEqual(SimilarityClusterer.bestIndex(pixelCounts: [10, 30, 20], favorites: [0]), 0)
        XCTAssertEqual(SimilarityClusterer.bestIndex(pixelCounts: [10, 30, 20], favorites: [0, 2]), 2)
        XCTAssertEqual(SimilarityClusterer.extraIndices(count: 4, best: 2, favorites: [0, 2]), [1, 3])
        XCTAssertEqual(SimilarityClusterer.extraIndices(count: 2, best: 1, favorites: [0, 1]), [])
    }
}

final class FreeQuotaTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "FreeQuotaTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testAllowsUpToDailyLimit() {
        let quota = FreeQuota(defaults: defaults)
        XCTAssertTrue(quota.allows(FreeQuota.dailyLimit))
        XCTAssertFalse(quota.allows(FreeQuota.dailyLimit + 1))
        quota.record(10)
        XCTAssertEqual(quota.remainingToday, FreeQuota.dailyLimit - 10)
        XCTAssertTrue(quota.allows(FreeQuota.dailyLimit - 10))
        XCTAssertFalse(quota.allows(FreeQuota.dailyLimit - 9))
    }

    func testResetsNextDay() {
        var date = Date(timeIntervalSince1970: 1_700_000_000)
        let quota = FreeQuota(defaults: defaults, now: { date })
        quota.record(FreeQuota.dailyLimit)
        XCTAssertEqual(quota.remainingToday, 0)
        date = date.addingTimeInterval(86_400)
        XCTAssertEqual(quota.remainingToday, FreeQuota.dailyLimit)
    }
}

final class VaultItemTests: XCTestCase {
    func testDisplayNameStripsTimestamp() {
        let item = VaultItem(fileName: "1700000000_item_3.jpeg", sizeBytes: 1, addedAt: Date())
        XCTAssertEqual(item.displayName, "item_3.jpeg")
    }

    func testVideoIsRecognisedByExtension() {
        XCTAssertTrue(VaultItem(fileName: "1_item_1.MOV", sizeBytes: 1, addedAt: Date()).isVideo)
        XCTAssertFalse(VaultItem(fileName: "1_item_1.heic", sizeBytes: 1, addedAt: Date()).isVideo)
    }
}

final class VaultNameTests: XCTestCase {
    func testNextNumberSkipsNamesStillInUse() {
        func item(_ name: String) -> VaultItem { VaultItem(fileName: name, sizeBytes: 1, addedAt: Date()) }
        XCTAssertEqual(VaultItem.nextNumber(after: []), 1)
        // Item 1 and 2 were deleted, so counting the items would give "item_2" and later "item_3" again.
        XCTAssertEqual(VaultItem.nextNumber(after: [item("1700000000_item_3.jpeg")]), 4)
        XCTAssertEqual(VaultItem.nextNumber(after: [item("1700000000_other.jpeg")]), 1)
    }

    func testCopyIsOnlySavedWhenSmaller() {
        XCTAssertTrue(CompressResult(outputURL: nil, originalBytes: 10, compressedBytes: 5).worthSaving)
        XCTAssertFalse(CompressResult(outputURL: nil, originalBytes: 10, compressedBytes: 10).worthSaving)
        XCTAssertTrue(CompressResult(outputURL: nil, originalBytes: 0, compressedBytes: 10).worthSaving, "size unknown")
    }
}

final class VaultCryptoTests: XCTestCase {
    private var dir: URL!
    private let key = SymmetricKey(size: .bits256)
    private let piece = 100

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func file(_ name: String, _ data: Data = Data()) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func sealed(_ plain: Data) throws -> Data {
        let target = try file("sealed")
        try VaultCrypto.encrypt(file("plain", plain), to: target, key: key, pieceSize: piece)
        return try Data(contentsOf: target)
    }

    private func open(_ raw: Data, key: SymmetricKey? = nil) throws -> Data {
        let target = try file("opened")
        try VaultCrypto.decrypt(file("raw", raw), to: target, key: key ?? self.key, pieceSize: piece)
        return try Data(contentsOf: target)
    }

    func testRoundTripAtPieceBorders() throws {
        for count in [0, 1, 99, 100, 101, 200, 250] {
            let plain = Data((0..<count).map { UInt8($0 % 251) })
            XCTAssertEqual(try open(sealed(plain)), plain, "(count) bytes")
        }
    }

    func testItemsFromTheFirstVersionStillOpen() throws {
        let plain = Data((0..<250).map { UInt8($0) })
        let old = try XCTUnwrap(AES.GCM.seal(plain, using: key).combined)
        XCTAssertEqual(try open(old), plain)
    }

    func testCutMixedOrForeignFilesAreRefused() throws {
        let raw = try sealed(Data(repeating: 7, count: 300))
        let header = 24, step = piece + 28
        XCTAssertThrowsError(try open(raw.prefix(header + 2 * step)), "last piece missing")
        XCTAssertThrowsError(try open(raw.prefix(raw.count - 1)))
        let first = raw[header..<(header + step)], second = raw[(header + step)..<(header + 2 * step)]
        XCTAssertThrowsError(try open(raw.prefix(header) + second + first + raw.suffix(step)), "order changed")
        XCTAssertThrowsError(try open(raw, key: SymmetricKey(size: .bits256)), "other key")
    }
}

final class ScanTextTests: XCTestCase {
    func testProgressStopsCountingOnceEveryPhotoIsRead() {
        XCTAssertEqual(ScanText.progress(done: 11, total: 40), "Checking 11 of 40 photos")
        XCTAssertFalse(ScanText.progress(done: 40, total: 40).contains("40"))
    }

    func testCheckedMentionsPhotosThatCouldNotBeOpened() {
        XCTAssertEqual(ScanText.checked(scanned: 1, total: 1), "1 photo compared")
        XCTAssertEqual(ScanText.checked(scanned: 8, total: 10), "8 photos compared · 2 couldn't be opened here")
    }

    func testUnknownSizeIsNotShownAsClear() {
        XCTAssertEqual(ScanText.size(bytes: 0, count: 0), "None found")
        XCTAssertEqual(ScanText.size(bytes: 0, count: 3), "Size unknown")
        XCTAssertEqual(ScanText.size(bytes: 5_000_000, count: 3), ByteFormat.string(5_000_000))
    }

    func testMovedText() {
        XCTAssertEqual(ScanText.moved(count: 1, bytes: 0), "1 item moved to Recently Deleted")
        XCTAssertEqual(ScanText.moved(count: 2, bytes: 5_000_000), "2 items (\(ByteFormat.string(5_000_000))) moved to Recently Deleted")
    }
}

final class DeviceStorageTests: XCTestCase {
    func testUsedFraction() {
        let storage = DeviceStorage(total: 200, available: 50)
        XCTAssertEqual(storage.used, 150)
        XCTAssertEqual(storage.usedFraction, 0.75, accuracy: 0.0001)
        XCTAssertEqual(DeviceStorage(total: 0, available: 0).usedFraction, 0)
    }
}

final class SwipeSessionTests: XCTestCase {
    func testDecideUndoAndToDelete() {
        var s = SwipeSession(ids: ["a", "b", "c"])
        XCTAssertEqual(s.current, "a")
        s.decide(.delete)
        s.decide(.keep)
        XCTAssertEqual(s.current, "c")
        s.undo()
        XCTAssertEqual(s.current, "b")
        XCTAssertNil(s.decisions["b"])
        s.decide(.delete)
        s.decide(.delete)
        XCTAssertTrue(s.isFinished)
        XCTAssertEqual(s.toDelete, ["a", "b", "c"])
        s.rescue("b")
        XCTAssertEqual(s.toDelete, ["a", "c"])
        XCTAssertEqual(s.keptCount, 1)
    }

    func testUndoAtStartIsSafe() {
        var s = SwipeSession(ids: ["a"])
        s.undo()
        XCTAssertEqual(s.index, 0)
        XCTAssertEqual(s.current, "a")
    }
}

final class MonthBucketsTests: XCTestCase {
    func testGroupsByMonthNewestFirst() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func d(_ y: Int, _ m: Int, _ day: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: day))!
        }
        let buckets = MonthBuckets.make(dates: [d(2026, 1, 5), d(2025, 12, 1), d(2026, 1, 20), nil, d(2026, 3, 2)], calendar: cal)
        XCTAssertEqual(buckets.map(\.id), ["2026-3", "2026-1", "2025-12"])
        XCTAssertEqual(buckets[1].indices, [0, 2])
    }
}

final class BlurDetectorTests: XCTestCase {
    func testFlatImageHasZeroVariance() {
        let flat = [UInt8](repeating: 128, count: 20 * 20)
        XCTAssertEqual(BlurDetector.laplacianVariance(gray: flat, width: 20, height: 20), 0, accuracy: 0.0001)
        XCTAssertTrue(BlurDetector.isBlurry(variance: 0))
    }

    func testCheckerboardIsSharp() {
        var px = [UInt8](repeating: 0, count: 20 * 20)
        for y in 0..<20 { for x in 0..<20 where (x + y) % 2 == 0 { px[y * 20 + x] = 255 } }
        let v = BlurDetector.laplacianVariance(gray: px, width: 20, height: 20)
        XCTAssertFalse(BlurDetector.isBlurry(variance: v))
    }

    func testTinyImageReturnsZero() {
        XCTAssertEqual(BlurDetector.laplacianVariance(gray: [1, 2], width: 2, height: 1), 0)
    }
}

final class PerceptualHashTests: XCTestCase {
    func testGradientDirectionSetsBits() {
        let falling = (0..<8).flatMap { _ in (0..<9).map { UInt8(200 - $0 * 20) } }
        let rising = (0..<8).flatMap { _ in (0..<9).map { UInt8($0 * 20) } }
        XCTAssertEqual(PerceptualHash.dHash(grid: falling), UInt64.max)
        XCTAssertEqual(PerceptualHash.dHash(grid: rising), 0)
        XCTAssertEqual(PerceptualHash.distance(UInt64.max, 0), 64)
        XCTAssertEqual(PerceptualHash.distance(0b1011, 0b0001), 2)
    }
}
