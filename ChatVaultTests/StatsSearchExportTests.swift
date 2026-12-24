import XCTest
import PDFKit
@testable import ChatVault

private var utcCalendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = utc
    return c
}

/// 2024-01-01 00:00:00 UTC was a Monday.
private let jan1: TimeInterval = 1_704_067_200

private func msg(_ id: Int, _ sender: String?, _ text: String, minutes: Int,
                 attachment: CVAttachment? = nil) -> CVMessage {
    CVMessage(id: id, date: Date(timeIntervalSince1970: jan1 + TimeInterval(minutes * 60)), sender: sender,
              text: text, attachment: attachment)
}

private let sample: [CVMessage] = [
    msg(0, nil, "Alex created group", minutes: 540),
    msg(1, "Alex", "Pizza tonight? 🍕🍕", minutes: 570),
    msg(2, "Sam", "Yes! Pizza and a movie ❤️", minutes: 600),
    msg(3, "Alex", "Great, the movie starts at 8 https://example.com/tickets", minutes: 1260),
    msg(4, "Sam", "", minutes: 1272, attachment: CVAttachment(fileName: "a.jpg", kind: .photo)),
    msg(5, "Alex", "Café was closed, so pizza again 😂", minutes: 2220),
]

final class ChatStatsTests: XCTestCase {

    func testCountsPerPersonAndSystemExcluded() {
        let s = ChatStatsEngine.compute(sample, calendar: utcCalendar)
        XCTAssertEqual(s.totalMessages, 5)
        XCTAssertEqual(s.perPerson, [CVCount(name: "Alex", count: 3), CVCount(name: "Sam", count: 2)])
        XCTAssertEqual(s.mediaCount, 1)
        XCTAssertEqual(s.activeDays, 2)
        XCTAssertEqual(s.busiestDayCount, 4)
        XCTAssertEqual(s.busiestDay, Date(timeIntervalSince1970: jan1))
        XCTAssertEqual(s.firstDate, sample[1].date)
        XCTAssertEqual(s.lastDate, sample[5].date)
    }

    func testHoursAndWeekdays() {
        let s = ChatStatsEngine.compute(sample, calendar: utcCalendar)
        XCTAssertEqual(s.byHour.count, 24)
        XCTAssertEqual(s.byHour[9], 1)
        XCTAssertEqual(s.byHour[10], 1)
        XCTAssertEqual(s.byHour[21], 2)
        XCTAssertEqual(s.byHour[13], 1)
        XCTAssertEqual(s.busiestHour, 21)
        // Index 0 = Sunday; Jan 1 2024 = Monday (index 1), Jan 2 = Tuesday (index 2).
        XCTAssertEqual(s.byWeekday, [0, 4, 1, 0, 0, 0, 0])
        XCTAssertEqual(s.busiestWeekday, 1)
    }

    func testTopWordsAreStopWordFilteredAndLinksDropped() {
        let s = ChatStatsEngine.compute(sample, calendar: utcCalendar)
        XCTAssertEqual(s.topWords.first, CVCount(name: "pizza", count: 3))
        XCTAssertEqual(s.topWords.first { $0.name == "movie" }?.count, 2)
        let names = Set(s.topWords.map(\.name))
        XCTAssertFalse(names.contains("the"))
        XCTAssertFalse(names.contains("and"))
        XCTAssertFalse(names.contains("example"), "Links are skipped")
        XCTAssertFalse(names.contains("https"))
        XCTAssertTrue(names.contains("café"))
        XCTAssertEqual(ChatStatsEngine.tokens("I'm going to Sam's place, it's great!"), ["sam's", "place", "great"])
    }

    func testTopEmojis() {
        let s = ChatStatsEngine.compute(sample, calendar: utcCalendar)
        XCTAssertEqual(s.topEmojis.first, CVCount(name: "🍕", count: 2))
        XCTAssertTrue(s.topEmojis.contains(CVCount(name: "❤️", count: 1)))
        XCTAssertTrue(s.topEmojis.contains(CVCount(name: "😂", count: 1)))
        XCTAssertTrue(ChatStatsEngine.isEmoji("👍🏽"))
        XCTAssertTrue(ChatStatsEngine.isEmoji("👨‍👩‍👧"))
        XCTAssertFalse(ChatStatsEngine.isEmoji("8"))
        XCTAssertFalse(ChatStatsEngine.isEmoji("#"))
        XCTAssertFalse(ChatStatsEngine.isEmoji("a"))
    }

    func testEmptyChatStats() {
        let s = ChatStatsEngine.compute([], calendar: utcCalendar)
        XCTAssertEqual(s.totalMessages, 0)
        XCTAssertNil(s.firstDate)
        XCTAssertNil(s.busiestHour)
        XCTAssertTrue(s.topWords.isEmpty)
    }

    func testActivityByDayKeepsQuietDays() {
        let day: TimeInterval = 86_400
        let first = Date(timeIntervalSince1970: jan1)
        let days: [Date: Int] = [first: 4, first.addingTimeInterval(3 * day): 2]
        let a = ChatStatsEngine.activity(days: days, calendar: utcCalendar)
        XCTAssertEqual(a.unit, .day)
        XCTAssertEqual(a.points.map(\.count), [4, 0, 0, 2])
        XCTAssertEqual(a.points.first?.date, first)
    }

    func testActivityByMonthAndYear() {
        let day: TimeInterval = 86_400
        let first = Date(timeIntervalSince1970: jan1)
        // Jan 1, Jan 31 and Apr 10 2024.
        let months = ChatStatsEngine.activity(days: [first: 1, first.addingTimeInterval(30 * day): 2,
                                                     first.addingTimeInterval(100 * day): 5], calendar: utcCalendar)
        XCTAssertEqual(months.unit, .month)
        XCTAssertEqual(months.points.map(\.count), [3, 0, 0, 5])
        let years = ChatStatsEngine.activity(days: [first.addingTimeInterval(-5_500 * day): 7, first: 1], calendar: utcCalendar)
        XCTAssertEqual(years.unit, .year)
        XCTAssertEqual(years.points.reduce(0) { $0 + $1.count }, 8)
        XCTAssertEqual(years.points.last?.count, 1)
        XCTAssertTrue(ChatStatsEngine.activity(days: [:], calendar: utcCalendar).points.isEmpty)
    }

    func testRankedIsStable() {
        let r = ChatStatsEngine.ranked(["b": 2, "a": 2, "c": 5], limit: 2)
        XCTAssertEqual(r.map(\.name), ["c", "a"])
        XCTAssertEqual(ChatStatsEngine.hourLabel(0), "12a")
        XCTAssertEqual(ChatStatsEngine.hourLabel(13), "1p")
    }
}

final class ChatSearchTests: XCTestCase {

    func testMatchIDsAreCaseAndDiacriticInsensitive() {
        XCTAssertEqual(ChatSearch.matchIDs(in: sample, query: "PIZZA"), [1, 2, 5])
        XCTAssertEqual(ChatSearch.matchIDs(in: sample, query: "cafe"), [5])
        XCTAssertEqual(ChatSearch.matchIDs(in: sample, query: "a.jpg"), [4], "Attachment names are searchable")
        XCTAssertEqual(ChatSearch.matchIDs(in: sample, query: "   "), [])
    }

    func testRangesAndSegments() {
        let text = "Pizza, pizza and more PIZZA"
        XCTAssertEqual(ChatSearch.ranges(of: "pizza", in: text).count, 3)
        let segs = ChatSearch.segments(of: text, query: "pizza")
        XCTAssertEqual(segs.map { $0.text }, ["Pizza", ", ", "pizza", " and more ", "PIZZA"])
        XCTAssertEqual(segs.map { $0.isMatch }, [true, false, true, false, true])
        XCTAssertEqual(segs.map { $0.text }.joined(), text)
        let none = ChatSearch.segments(of: "hello", query: "xyz")
        XCTAssertEqual(none.count, 1)
        XCTAssertFalse(none[0].isMatch)
    }

    func testHitsAcrossChats() {
        let a = CVChatMeta(id: UUID(), title: "A", importedAt: Date(), participants: [], messageCount: 0, mediaCount: 0,
                           firstDate: nil, lastDate: nil, meName: nil, meConfirmed: false, isFavorite: false,
                           starred: [], lastPreview: "", sourceFileName: "a.txt")
        var b = a
        b.id = UUID()
        b.title = "B"
        let hits = ChatSearch.hits(in: [(meta: a, messages: sample), (meta: b, messages: sample)], query: "movie")
        XCTAssertEqual(hits.count, 4)
        XCTAssertEqual(hits.first?.chatTitle, "A")
        XCTAssertEqual(ChatSearch.hits(in: [(meta: a, messages: sample)], query: "p").count, 0, "One letter is too short")
        XCTAssertEqual(ChatSearch.hits(in: [(meta: a, messages: sample), (meta: b, messages: sample)], query: "pizza", limit: 4).count, 4)
    }

    func testTimelineDaySeparators() {
        let items = CVTimelineItem.build(sample, calendar: utcCalendar)
        let days = items.filter { if case .day = $0 { return true } else { return false } }
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(items.count, sample.count + 2)
        if case .message(let m, let show) = items[2] {
            XCTAssertEqual(m.id, 1)
            XCTAssertTrue(show)
        } else {
            XCTFail("Expected a message")
        }
        if case .message(_, let show) = items[4] {
            XCTAssertTrue(show, "Sender changed")
        }
    }
}

final class ChatExporterTests: XCTestCase {

    func testTextExportRoundTripsThroughTheParser() {
        let text = ChatExporter.text(sample, timeZone: utc)
        XCTAssertTrue(text.hasPrefix("[2024-01-01, 09:00:00] Alex created group\n"))
        XCTAssertTrue(text.contains("[2024-01-01, 21:12:00] Sam: <attached: a.jpg>"))
        let reparsed = ChatParser.parse(text, timeZone: utc)
        XCTAssertEqual(reparsed.messages.count, sample.count)
        XCTAssertEqual(reparsed.messages.map(\.sender), sample.map(\.sender))
        XCTAssertEqual(reparsed.messages.map(\.text), sample.map(\.text))
        XCTAssertEqual(reparsed.messages.map(\.date), sample.map(\.date))
        XCTAssertEqual(reparsed.messages[4].attachment, sample[4].attachment)
    }

    func testOmittedAndMultilineRoundTrip() {
        let messages = [
            msg(0, "A", "line one\nline two", minutes: 60),
            msg(1, "B", "", minutes: 120, attachment: CVAttachment(fileName: nil, kind: .video)),
        ]
        let reparsed = ChatParser.parse(ChatExporter.text(messages, timeZone: utc), timeZone: utc)
        XCTAssertEqual(reparsed.messages[0].text, "line one\nline two")
        XCTAssertEqual(reparsed.messages[1].attachment, CVAttachment(fileName: nil, kind: .video))
    }

    func testDateRangeFilter() {
        let day2 = Date(timeIntervalSince1970: jan1 + 86_400 + 60)
        XCTAssertEqual(ChatExporter.filter(sample, from: day2, to: day2, calendar: utcCalendar).map(\.id), [5])
        XCTAssertEqual(ChatExporter.filter(sample, from: nil, to: Date(timeIntervalSince1970: jan1), calendar: utcCalendar).count, 5)
        XCTAssertEqual(ChatExporter.filter(sample, from: nil, to: nil).count, sample.count)
    }

    func testChunksKeepEveryCharacter() {
        let long = String(repeating: "word ", count: 600)
        let parts = ChatExporter.chunks(long, maxLength: 1200)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 1200 })
        XCTAssertEqual(parts.joined(separator: " ").count, long.count)
        XCTAssertEqual(ChatExporter.chunks("short"), ["short"])
        let unbroken = String(repeating: "x", count: 3000)
        XCTAssertEqual(ChatExporter.chunks(unbroken, maxLength: 1200).map(\.count), [1200, 1200, 600])
    }

    func testChunksAlsoLimitTheNumberOfLines() {
        let list = (0..<100).map { "\($0)" }.joined(separator: "\n")
        let parts = ChatExporter.chunks(list)
        XCTAssertEqual(parts.map { $0.components(separatedBy: "\n").count }, [45, 45, 10])
        XCTAssertEqual(parts.joined(separator: "\n"), list)
    }

    func testPDFExportPaginates() throws {
        let small = ChatExporter.pdf(sample, title: "Test", meName: "Sam", mediaFolder: nil, includePhotos: false)
        XCTAssertEqual(String(data: small.prefix(4), encoding: .ascii), "%PDF")
        XCTAssertEqual(PDFDocument(data: small)?.pageCount, 1)

        var many: [CVMessage] = []
        for i in 0..<200 {
            let sender = i % 2 == 0 ? "Alex" : "Sam"
            many.append(msg(i, sender, "Message number \(i) with a little bit of text to wrap around", minutes: i * 60))
        }
        many.append(msg(200, "Alex", String(repeating: "very long ", count: 900), minutes: 18000))
        let big = ChatExporter.pdf(many, title: "Big", meName: "Sam", mediaFolder: nil, includePhotos: false)
        let doc = try XCTUnwrap(PDFDocument(data: big))
        XCTAssertGreaterThan(doc.pageCount, 5)
        XCTAssertEqual(doc.page(at: 0)?.bounds(for: .mediaBox).size, ChatExporter.pageSize)
        XCTAssertTrue(doc.string?.contains("Message number 0") == true)
    }

    func testSafeExportName() {
        XCTAssertEqual(ChatExporter.safeExportName("Alex / Sam: trip"), "Alex - Sam- trip")
        XCTAssertEqual(ChatExporter.safeExportName("   "), "Chat")
    }
}

final class MediaLibraryTests: XCTestCase {

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chatvault-media-\(UUID().uuidString)")

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["a.jpg", "b.mp4", "c.opus", "d.pdf", "e.webp", "f.jpg"] {
            try Data([1]).write(to: folder.appendingPathComponent(name))
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testFolderListingAndCounts() {
        let files = CVMediaLibrary.files(in: folder)
        XCTAssertEqual(files.map(\.url.lastPathComponent), ["a.jpg", "b.mp4", "c.opus", "d.pdf", "e.webp", "f.jpg"])
        XCTAssertEqual(CVMediaLibrary.photoCount(in: folder), 2)
        XCTAssertEqual(CVMediaLibrary.counts(files), [.photos: 3, .videos: 1, .voice: 1, .files: 1])
        XCTAssertTrue(CVMediaLibrary.files(in: folder.appendingPathComponent("missing")).isEmpty)
    }

    func testFilesFromMessagesAreNewestFirstAndGroupedByMonth() {
        let monthLater = 40 * 24 * 60
        let messages = [
            msg(0, "Alex", "", minutes: 0, attachment: CVAttachment(fileName: "a.jpg", kind: .photo)),
            msg(1, "Alex", "hi", minutes: 5),
            msg(2, "Sam", "", minutes: 10, attachment: CVAttachment(fileName: nil, kind: .photo)),
            msg(3, "Sam", "", minutes: 20, attachment: CVAttachment(fileName: "gone.jpg", kind: .photo)),
            msg(4, "Sam", "", minutes: monthLater, attachment: CVAttachment(fileName: "b.mp4", kind: .video)),
            msg(5, "Sam", "", minutes: monthLater + 1, attachment: CVAttachment(fileName: "f.jpg", kind: .photo)),
        ]
        let files = CVMediaLibrary.files(from: messages, in: folder)
        XCTAssertEqual(files.map(\.messageID), [5, 4, 0])
        let months = CVMediaLibrary.months(files, calendar: utcCalendar)
        XCTAssertEqual(months.map(\.files.count), [2, 1])
        XCTAssertEqual(months.last?.start, Date(timeIntervalSince1970: jan1))
    }

    func testDateRangeAndSpanTexts() {
        let day: TimeInterval = 86_400
        let first = Date(timeIntervalSince1970: jan1)
        let english = Locale(identifier: "en_US")
        let short = CVFormat.range(first, first.addingTimeInterval(9 * day), calendar: utcCalendar, locale: english)
        XCTAssertTrue(short.hasPrefix("Jan 1"), short)
        XCTAssertTrue(short.contains("10") && short.contains("2024"), short)
        let long = CVFormat.range(first, first.addingTimeInterval(800 * day), calendar: utcCalendar, locale: english)
        XCTAssertTrue(long.contains("Jan 2024") && long.contains("Mar 2026"), long)
        XCTAssertEqual(CVFormat.range(nil, first), "No dates")

        XCTAssertEqual(CVFormat.span(first, first, calendar: utcCalendar), "1 day")
        XCTAssertEqual(CVFormat.span(first, first.addingTimeInterval(9 * day), calendar: utcCalendar), "10 days")
        XCTAssertEqual(CVFormat.span(first, first.addingTimeInterval(200 * day), calendar: utcCalendar), "6 months")
        XCTAssertEqual(CVFormat.span(first, first.addingTimeInterval(800 * day), calendar: utcCalendar), "2 years")
    }
}
