import XCTest
import PDFKit
import UIKit
@testable import ChatVault

/// Big-chat stress tests: a 10-year group chat (~300,000 messages, 40 people, multi-line messages, system lines,
/// emoji, media lines) in both export formats, plus a .zip of it with 300 camera-sized photos. Every operation
/// runs on it: zip read, parse, import, reload, list/page, jump, search, stats, open media, star, export to text
/// and PDF, re-import of the export, delete. Each step prints a "LARGE:" line with time and peak memory, and fails
/// if memory grows past `limitMB` (an iPhone kills apps at roughly 1.5–3 GB) or the step runs past its time limit.
final class LargeFileTests: XCTestCase {

    private let limitMB = 700

    // MARK: Memory sampling

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    private final class Sampler {
        private let lock = NSLock()
        private var running = true
        private var peakMB = 0
        let baseMB = LargeFileTests.footprintMB()

        init() {
            Thread.detachNewThread { [self] in
                while true {
                    let now = LargeFileTests.footprintMB()
                    lock.lock()
                    peakMB = max(peakMB, now)
                    let go = running
                    lock.unlock()
                    if !go { return }
                    usleep(15_000)
                }
            }
        }

        func stop() -> Int {
            let now = LargeFileTests.footprintMB()
            lock.lock(); running = false; peakMB = max(peakMB, now); let p = peakMB; lock.unlock()
            return max(0, p - baseMB)
        }
    }

    private func check(_ name: String, _ sampler: Sampler, _ start: Date, _ seconds: TimeInterval, _ detail: String) {
        let grew = sampler.stop()
        let secs = Date().timeIntervalSince(start)
        print(String(format: "LARGE: %@ | %.1fs | +%d MB peak | %@", name, secs, grew, detail))
        XCTAssertLessThan(grew, limitMB, "\(name) used +\(grew) MB")
        XCTAssertLessThan(secs, seconds, "\(name) took \(Int(secs)) s (limit \(Int(seconds)) s)")
    }

    private func track<T>(_ name: String, seconds: TimeInterval, _ body: () throws -> T,
                          detail: (T) -> String) rethrows -> T {
        let s = Sampler(), t = Date()
        let r = try autoreleasepool { try body() }
        check(name, s, t, seconds, detail(r))
        return r
    }

    private func trackAsync<T>(_ name: String, seconds: TimeInterval, _ body: () async throws -> T,
                               detail: (T) -> String) async rethrows -> T {
        let s = Sampler(), t = Date()
        let r = try await body()
        check(name, s, t, seconds, detail(r))
        return r
    }

    // MARK: Inputs

    enum Style { case iPhone, android }

    struct Sample {
        let id: Int
        let sender: String?
        let text: String
        let date: Date
    }

    struct Fixture {
        var text = ""
        var photoNames: [String] = []
        var total = 0
        var system = 0
        var attachments = 0
        var omitted = 0
        var token = 0
        var cafe = 0
        var multiLine = 0
        var samples: [Sample] = []
        var first: Date?
        var last: Date?
    }

    struct Rng {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        mutating func next(_ upper: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(upper))
        }
    }

    static let rawNames: [String] = [
        "Arun Sharma", "Priya", "~ Rahul K", "Mom ❤️", "Dad", "Neha Verma", "Dr. Mehta", "Anaïs Dubois",
        "+91 98765 43210", "Sanjay", "Kavya Iyer", "Rohan", "Isha", "Vikram Singh", "Meera", "Arjun",
        "Pooja Nair", "~ Karan", "Sneha", "Aditya Rao", "Tanvi", "Nikhil", "Divya", "Manish Gupta",
        "Riya", "Siddharth", "Ananya", "Harsh", "Lakshmi", "Gaurav", "Shreya Das", "Varun",
        "Nisha", "Kunal", "Aarti", "Deepak", "Simran Kaur", "Yash", "Bhavna", "Uncle Ravi",
    ]

    static var names: [String] { rawNames.map(clean) }

    /// What the parser makes of a display name ("~ Rahul K" → "Rahul K").
    static func clean(_ raw: String) -> String { raw.hasPrefix("~ ") ? String(raw.dropFirst(2)) : raw }

    /// No word here contains "zebracorn" or "cafe", so those search counts are exact.
    static let words = [
        "hello", "dinner", "tomorrow", "weekend", "photos", "train", "office", "birthday", "cake", "movie",
        "market", "school", "cricket", "match", "rain", "traffic", "coffee", "holiday", "beach", "family",
        "plans", "tickets", "garden", "music", "doctor", "meeting", "project", "festival", "lunch", "sweets",
        "laptop", "phone", "flight", "hotel", "temple", "party", "gift", "recipe", "shopping", "evening",
    ]

    static let days = 3653          // 2015-01-01 … 2024-12-31
    static let perDay = 82          // 299,546 messages in all

    static let iPhoneChat = makeChat(.iPhone)

    private static func p2(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }

    private static func pad8(_ v: Int) -> String {
        let s = String(v)
        return String(repeating: "0", count: max(0, 8 - s.count)) + s
    }

    static func makeChat(_ style: Style) -> Fixture {
        var f = Fixture()
        f.text.reserveCapacity(days * perDay * 90)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        var rng = Rng()
        let start = cal.date(from: DateComponents(year: 2015, month: 1, day: 1))!
        let encrypted = "Messages and calls are end-to-end encrypted. No one outside of this chat can read or listen to them."
        var g = 0
        for dayIndex in 0..<days {
            let dayDate = cal.date(byAdding: .day, value: dayIndex, to: start)!
            let ymd = cal.dateComponents([.year, .month, .day], from: dayDate)
            let y = ymd.year!
            let mo = ymd.month!
            let d = ymd.day!
            for k in 0..<perDay {
                // 08:00–21:40, so no message falls into a daylight-saving gap.
                let secs = 8 * 3600 + k * 600 + rng.next(590)
                let h = secs / 3600
                let mi = (secs / 60) % 60
                let s = style == .iPhone ? secs % 60 : 0

                let header: String
                switch style {
                case .iPhone:
                    let h12 = h % 12 == 0 ? 12 : h % 12
                    let space = g % 2 == 0 ? "\u{202F}" : " "
                    header = "[\(d)/\(mo)/\(p2(y % 100)), \(h12):\(p2(mi)):\(p2(s))\(space)\(h < 12 ? "AM" : "PM")] "
                case .android:
                    header = "\(p2(d))/\(p2(mo))/\(y), \(p2(h)):\(p2(mi)) - "
                }

                var sender: String?
                let text: String
                let body: String
                if g == 0 || g % 500 == 0 {
                    text = g == 0 ? encrypted
                        : "\(clean(rawNames[rng.next(rawNames.count)])) added \(clean(rawNames[rng.next(rawNames.count)]))"
                    body = style == .iPhone ? "Family Group: \u{200E}" + text : text
                    f.system += 1
                } else {
                    let raw = g <= rawNames.count ? rawNames[g - 1] : rawNames[rng.next(rawNames.count)]
                    sender = clean(raw)
                    if g % 1000 == 7 {
                        let name: String
                        switch style {
                        case .iPhone:
                            name = "\(pad8(g))-PHOTO-\(y)-\(p2(mo))-\(p2(d))-\(p2(h))-\(p2(mi))-\(p2(s)).jpg"
                            text = ""
                            body = "\(raw): \u{200E}<attached: \(name)>"
                        case .android:
                            name = "IMG-\(y)\(p2(mo))\(p2(d))-WA\(g).jpg"
                            text = "Look at this 📸"
                            body = "\(raw): \(name) (file attached)\n\(text)"
                        }
                        f.photoNames.append(name)
                        f.attachments += 1
                    } else if g % 3001 == 11 {
                        text = ""
                        switch style {
                        case .iPhone: body = "\(raw): \u{200E}" + ((g / 3001) % 2 == 0 ? "image omitted" : "audio omitted")
                        case .android: body = "\(raw): <Media omitted>"
                        }
                        f.attachments += 1
                        f.omitted += 1
                    } else {
                        var t = ""
                        let count = 4 + rng.next(10)
                        for w in 0..<count {
                            if w > 0 { t += " " }
                            t += words[rng.next(words.count)]
                        }
                        if g % 997 == 0 { t += " zebracorn"; f.token += 1 }
                        if g % 1499 == 0 { t += " at the café"; f.cafe += 1 }
                        if g % 7 == 0 { t += " 😂" }
                        if g % 11 == 0 { t += " ❤️" }
                        if g % 13 == 0 { t += " 👍🏽" }
                        if g % 25 == 0 { t += "\nsecond line about the plan\n\nand a third one 🎉"; f.multiLine += 1 }
                        text = t
                        body = "\(raw): \(t)"
                    }
                }
                f.text += header
                f.text += body
                f.text += "\n"

                let isLast = dayIndex == days - 1 && k == perDay - 1
                if g == 0 || g % 7919 == 0 || isLast {
                    let date = cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
                    f.samples.append(Sample(id: g, sender: sender, text: text, date: date))
                    if g == 0 { f.first = date }
                    if isLast { f.last = date }
                }
                g += 1
            }
        }
        f.total = g
        return f
    }

    /// A camera-sized (3000×2000) JPEG; flat shapes keep the file small but a full decode is 24 MB.
    static func photoJPEG(variant: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 3000, height: 2000)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor(hue: CGFloat(variant) / 3, saturation: 0.5, brightness: 0.85, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            for i in 0..<40 {
                UIColor(white: CGFloat(i % 10) / 10, alpha: 0.6).setFill()
                let r = CGRect(x: CGFloat((i * 173) % 2800), y: CGFloat((i * 97) % 1800), width: 200, height: 200)
                UIBezierPath(ovalIn: r).fill()
            }
        }
    }

    private static var cachedZip: URL?

    /// "_chat.txt" plus one file per photo line, built with the app's own zip writer.
    static func bigZip() throws -> URL {
        if let u = cachedZip, FileManager.default.fileExists(atPath: u.path) { return u }
        let chat = iPhoneChat
        let photos = (0..<3).map { photoJPEG(variant: $0) }
        var files: [(name: String, data: Data)] = [(name: "_chat.txt", data: Data(chat.text.utf8))]
        for (i, name) in chat.photoNames.enumerated() {
            files.append((name: name, data: photos[i % 3]))
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chatvault-large-input", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("Messenger Chat - Family Group.zip")
        try autoreleasepool { try CVZipWriter.storedArchive(files).write(to: url) }
        cachedZip = url
        return url
    }

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("large-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    private func fileMB(_ url: URL) -> String {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return String(format: "%.1f MB", Double(size) / 1_048_576)
    }

    private func checkSamples(_ messages: [CVMessage], _ chat: Fixture, _ label: String) {
        XCTAssertGreaterThan(chat.samples.count, 30)
        for s in chat.samples {
            guard s.id < messages.count else { XCTFail("\(label): no message #\(s.id)"); continue }
            let m = messages[s.id]
            XCTAssertEqual(m.id, s.id, "\(label) #\(s.id)")
            XCTAssertEqual(m.sender, s.sender, "\(label) #\(s.id)")
            XCTAssertEqual(m.text, s.text, "\(label) #\(s.id)")
            XCTAssertEqual(m.date, s.date, "\(label) #\(s.id)")
        }
    }

    // MARK: Zip

    func testLargeZipReadsEveryEntry() throws {
        let chat = Self.iPhoneChat
        let zip = try Self.bigZip()
        print("LARGE: input zip | \(chat.total) messages, \(chat.photoNames.count) photos | \(fileMB(zip))")
        let extracted = try track("zip: directory + extract every entry (CRC)", seconds: 60, { () -> Int in
            let archive = try CVZipArchive(url: zip)
            XCTAssertEqual(archive.entries.count, chat.photoNames.count + 1)
            XCTAssertEqual(ChatImporter.chatTextEntry(in: archive)?.fileName, "_chat.txt")
            var ok = 0
            for e in archive.entries {
                let size: Int = try autoreleasepool { try archive.extract(e).count }
                if size == e.uncompressedSize { ok += 1 }
            }
            return ok
        }, detail: { "\($0) entries" })
        XCTAssertEqual(extracted, chat.photoNames.count + 1)
    }

    // MARK: Parser

    func testLargeIPhoneTextParses() {
        let chat = Self.iPhoneChat
        let r = track("parse iPhone text (\(chat.total) msgs, \(chat.text.utf8.count / 1_048_576) MB)", seconds: 120, {
            ChatParser.parse(chat.text)
        }, detail: { "\($0.messages.count) messages, \($0.participants.count) people" })

        XCTAssertEqual(r.messages.count, chat.total)
        XCTAssertEqual(r.style, .bracketed)
        XCTAssertEqual(r.dateOrder, .dayMonthYear)
        XCTAssertEqual(r.participants, Self.names)
        XCTAssertEqual(r.messages.lazy.filter { $0.isSystem }.count, chat.system)
        XCTAssertEqual(r.messages.lazy.filter { $0.attachment != nil }.count, chat.attachments)
        XCTAssertEqual(r.messages.lazy.filter { $0.attachment?.isOmitted == true }.count, chat.omitted)
        XCTAssertEqual(r.messages.lazy.filter { $0.text.contains("\n") }.count, chat.multiLine)
        XCTAssertEqual(r.messages.first?.date, chat.first)
        XCTAssertEqual(r.messages.last?.date, chat.last)
        XCTAssertEqual(r.messages.compactMap { $0.attachment?.fileName }, chat.photoNames)
        checkSamples(r.messages, chat, "iPhone parse")
    }

    @MainActor
    func testLargeAndroidTextParsesAndImports() async throws {
        let chat = Self.makeChat(.android)
        let r = track("parse Android text (\(chat.total) msgs)", seconds: 120, { ChatParser.parse(chat.text) },
                      detail: { "\($0.messages.count) messages" })
        XCTAssertEqual(r.messages.count, chat.total)
        XCTAssertEqual(r.style, .dashed)
        XCTAssertEqual(r.dateOrder, .dayMonthYear)
        XCTAssertEqual(r.participants, Self.names)
        XCTAssertEqual(r.messages.lazy.filter { $0.isSystem }.count, chat.system)
        XCTAssertEqual(r.messages.lazy.filter { $0.attachment?.isOmitted == true }.count, chat.omitted)
        XCTAssertEqual(r.messages.compactMap { $0.attachment?.fileName }, chat.photoNames)
        XCTAssertEqual(r.messages.last?.date, chat.last)
        checkSamples(r.messages, chat, "Android parse")

        let dir = try tempDir()
        let txt = dir.appendingPathComponent("Messenger Chat with Family Group.txt")
        try Data(chat.text.utf8).write(to: txt)
        let store = ChatStore(directory: dir.appendingPathComponent("chats"), arguments: [])
        let meta = try await trackAsync("import Android .txt", seconds: 180, { try await store.importChat(from: txt) },
                                        detail: { "\($0.messageCount) messages" })
        XCTAssertEqual(meta.title, "Family Group")
        XCTAssertEqual(meta.messageCount, chat.total - chat.system)
        XCTAssertEqual(meta.mediaCount, 0, "a bare .txt carries no media files")
        let messages = store.messages(for: meta.id)
        XCTAssertEqual(messages.count, chat.total)
        let photo = try XCTUnwrap(messages.first { $0.attachment?.fileName != nil })
        XCTAssertNil(store.mediaURL(chat: meta.id, fileName: photo.attachment?.fileName))
        store.delete(meta.id)
        XCTAssertTrue(store.chats.isEmpty)
    }

    // MARK: Every operation on the big .zip

    @MainActor
    func testLargeZipImportAndEveryOperation() async throws {
        let chat = Self.iPhoneChat
        let zip = try Self.bigZip()
        let root = try tempDir().appendingPathComponent("chats")
        let store = ChatStore(directory: root, arguments: [])
        let nonSystem = chat.total - chat.system

        // Import (share sheet → .zip with text + photos).
        let meta = try await trackAsync("import .zip (\(chat.total) msgs + \(chat.photoNames.count) photos)", seconds: 180, {
            try await store.importChat(from: zip)
        }, detail: { "\($0.messageCount) messages, \($0.mediaCount) media" })
        XCTAssertEqual(meta.title, "Family Group")
        XCTAssertEqual(meta.participants, Self.names)
        XCTAssertEqual(meta.messageCount, nonSystem)
        XCTAssertEqual(meta.mediaCount, chat.photoNames.count)
        XCTAssertEqual(meta.firstDate, chat.first)
        XCTAssertEqual(meta.lastDate, chat.last)
        XCTAssertTrue(meta.isGroup)
        XCTAssertEqual(store.chats.count, 1)
        print("LARGE: stored messages.json | \(fileMB(store.folder(meta.id).appendingPathComponent("messages.json")))")

        // Reopen the app: library + messages come back from disk.
        let reopened = track("reopen library + load messages.json", seconds: 60, { () -> [CVMessage] in
            let fresh = ChatStore(directory: root, arguments: [])
            XCTAssertEqual(fresh.chats.map(\.id), [meta.id])
            return fresh.messages(for: meta.id)
        }, detail: { "\($0.count) messages" })
        XCTAssertEqual(reopened.count, chat.total)
        XCTAssertNil(reopened.indices.first { reopened[$0].id != $0 }, "ids must be 0…n-1 in order")
        checkSamples(reopened, chat, "after reload")
        let messages = store.messages(for: meta.id)
        XCTAssertEqual(messages.count, chat.total)

        // List: the chat timeline (day separators + bubbles), then paging through it.
        let items = track("timeline build (list)", seconds: 60, { CVTimelineItem.build(messages) },
                          detail: { "\($0.count) rows" })
        XCTAssertEqual(items.count, messages.count + Self.days, "one day separator per day")
        let paged = track("page through timeline, 500 rows a page", seconds: 30, { () -> Int in
            var seen = 0
            var start = 0
            while start < items.count {
                for item in items[start..<min(start + 500, items.count)] {
                    if case .message(_, _) = item { seen += 1 }
                }
                start += 500
            }
            return seen
        }, detail: { "\($0) bubbles" })
        XCTAssertEqual(paged, messages.count)

        // Jump to date (same lookup ChatView uses).
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let june = cal.date(from: DateComponents(year: 2020, month: 6, day: 15))!
        let jumped = track("jump to 15 Jun 2020", seconds: 10, { messages.first(where: { $0.date >= june }) },
                           detail: { "#\($0?.id ?? -1)" })
        XCTAssertTrue(jumped.map { cal.isDate($0.date, inSameDayAs: june) } ?? false)

        // Search inside the chat.
        let hits = track("search in chat 'zebracorn'", seconds: 30, { ChatSearch.matchIDs(in: messages, query: "zebracorn") },
                         detail: { "\($0.count) hits" })
        XCTAssertEqual(hits.count, chat.token)
        let cafe = track("search in chat 'CAFE' (case + accent)", seconds: 30, { ChatSearch.matchIDs(in: messages, query: "CAFE") },
                         detail: { "\($0.count) hits" })
        XCTAssertEqual(cafe.count, chat.cafe)
        let party = track("search in chat '🎉'", seconds: 30, { ChatSearch.matchIDs(in: messages, query: "🎉") },
                          detail: { "\($0.count) hits" })
        XCTAssertEqual(party.count, chat.multiLine)
        XCTAssertTrue(ChatSearch.matchIDs(in: messages, query: "qxqxqxqx").isEmpty)
        let firstHit = try XCTUnwrap(hits.first)
        XCTAssertTrue(ChatSearch.segments(of: messages[firstHit].text, query: "zebracorn").contains { $0.isMatch })

        // Search across the library (capped at 60 hits).
        let global = track("search all chats", seconds: 30, { store.searchAll("zebracorn") }, detail: { "\($0.count) hits" })
        XCTAssertEqual(global.count, min(60, chat.token))
        XCTAssertTrue(global.allSatisfy { $0.chatID == meta.id && $0.message.text.contains("zebracorn") })

        // Stats.
        let stats = track("stats", seconds: 120, { ChatStatsEngine.compute(messages) },
                          detail: { "\($0.perPerson.count) people, \($0.activeDays) days" })
        XCTAssertEqual(stats.totalMessages, nonSystem)
        XCTAssertEqual(stats.perPerson.count, Self.names.count)
        XCTAssertEqual(stats.perPerson.reduce(0) { $0 + $1.count }, nonSystem)
        XCTAssertEqual(stats.byHour.reduce(0, +), nonSystem)
        XCTAssertEqual(stats.byWeekday.reduce(0, +), nonSystem)
        XCTAssertEqual(stats.mediaCount, chat.attachments)
        XCTAssertEqual(stats.activeDays, Self.days)
        XCTAssertEqual(stats.lastDate, chat.last)
        XCTAssertEqual(stats.topWords.count, 20)
        XCTAssertTrue(stats.topEmojis.contains { $0.name == "😂" })
        XCTAssertNotNil(stats.busiestHour)

        // Open media: every photo as a bubble thumbnail, a few full screen.
        let photoNames = messages.compactMap { m -> String? in m.attachment?.kind == .photo ? m.attachment?.fileName : nil }
        XCTAssertEqual(photoNames.count, chat.photoNames.count)
        let shown = track("open \(photoNames.count) photos (bubble thumbnails)", seconds: 120, { () -> Int in
            var ok = 0
            for name in photoNames {
                autoreleasepool {
                    if let url = store.mediaURL(chat: meta.id, fileName: name),
                       let image = ChatExporter.thumbnail(url, maxPixel: 700),
                       max(image.size.width, image.size.height) <= 700 { ok += 1 }
                }
            }
            return ok
        }, detail: { "\($0) shown" })
        XCTAssertEqual(shown, photoNames.count)
        let full = track("open 10 photos full screen", seconds: 30, { () -> Int in
            var ok = 0
            for name in photoNames.prefix(10) {
                autoreleasepool {
                    if let url = store.mediaURL(chat: meta.id, fileName: name),
                       ChatExporter.thumbnail(url, maxPixel: 2400) != nil { ok += 1 }
                }
            }
            return ok
        }, detail: { "\($0) shown" })
        XCTAssertEqual(full, 10)

        // Star, favorite, rename on the big chat.
        let starIDs = Array(stride(from: 1, to: messages.count, by: 3001))
        let starred = track("star \(starIDs.count) messages + starred list", seconds: 30, { () -> [CVSearchHit] in
            for id in starIDs { store.toggleStar(meta.id, message: id) }
            store.toggleFavorite(meta.id)
            return store.starredHits()
        }, detail: { "\($0.count) starred" })
        XCTAssertEqual(starred.count, starIDs.count)
        XCTAssertEqual(store.meta(meta.id)?.isFavorite, true)

        // Export to text, then import that export again (vice versa).
        let exported = track("export whole chat to text", seconds: 90, { ChatExporter.text(messages) },
                             detail: { String(format: "%.1f MB", Double($0.utf8.count) / 1_048_576) })
        let txtURL = try XCTUnwrap(ChatExporter.writeTemp(Data(exported.utf8), name: meta.title, ext: "txt"))
        addTeardownBlock { try? FileManager.default.removeItem(at: txtURL.deletingLastPathComponent()) }
        let again = try await trackAsync("re-import exported text", seconds: 180, { try await store.importChat(from: txtURL) },
                                         detail: { "\($0.messageCount) messages" })
        XCTAssertEqual(again.title, meta.title)
        XCTAssertEqual(again.messageCount, meta.messageCount)
        XCTAssertEqual(again.participants, meta.participants)
        let againMessages = store.messages(for: again.id)
        XCTAssertEqual(againMessages.count, messages.count)
        if againMessages.count == messages.count {
            let diff = messages.indices.first { messages[$0] != againMessages[$0] }
            XCTAssertNil(diff, "re-imported export differs at #\(diff ?? -1): \(diff.map { "\(messages[$0]) vs \(againMessages[$0])" } ?? "")")
        }

        // Export to PDF: six months with photos (streamed to a file), and one month as Data.
        let from = cal.date(from: DateComponents(year: 2024, month: 7, day: 1))!
        let to = cal.date(from: DateComponents(year: 2024, month: 12, day: 31))!
        let range = ChatExporter.filter(messages, from: from, to: to)
        XCTAssertEqual(range.count, 184 * Self.perDay)
        let pdfURL = try XCTUnwrap(ChatExporter.tempURL(name: meta.title, ext: "pdf"))
        addTeardownBlock { try? FileManager.default.removeItem(at: pdfURL.deletingLastPathComponent()) }
        let media = store.folder(meta.id).appendingPathComponent("media")
        try track("export PDF, 6 months + photos (\(range.count) msgs)", seconds: 300, { () -> Void in
            try ChatExporter.writePDF(range, title: meta.title, meName: Self.names[0], mediaFolder: media,
                                      includePhotos: true, to: pdfURL)
        }, detail: { _ in self.fileMB(pdfURL) })
        let pages = PDFDocument(url: pdfURL)?.pageCount ?? 0
        print("LARGE: 6-month PDF | \(pages) pages")
        XCTAssertGreaterThan(pages, 300)

        let december = ChatExporter.filter(messages, from: cal.date(from: DateComponents(year: 2024, month: 12, day: 1)), to: to)
        let monthPDF = track("export PDF, 1 month as Data (\(december.count) msgs)", seconds: 120, {
            ChatExporter.pdf(december, title: meta.title, meName: Self.names[0], mediaFolder: media, includePhotos: true)
        }, detail: { String(format: "%.1f MB", Double($0.count) / 1_048_576) })
        XCTAssertGreaterThan(PDFDocument(data: monthPDF)?.pageCount ?? 0, 20)

        // Delete both chats.
        let againID = again.id
        track("delete both chats", seconds: 30, { () -> Void in
            store.delete(meta.id)
            store.delete(againID)
        }, detail: { _ in "\(store.chats.count) left" })
        XCTAssertTrue(store.chats.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder(meta.id).path))
        XCTAssertLessThan(store.storageBytes(), 1_000_000)
    }
}
