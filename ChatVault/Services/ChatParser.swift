import Foundation

enum CVDateOrder: String, Codable, Equatable {
    case dayMonthYear, monthDayYear, yearMonthDay
}

/// `[12/31/23, 9:41:05 PM] Name: text` (iPhone export) or `12/31/23, 21:41 - Name: text` (Android export).
enum CVExportStyle: String, Equatable {
    case bracketed, dashed
}

/// The date/time prefix of one message line, before the date order is known.
struct CVHeader: Equatable {
    var a: Int
    var b: Int
    var c: Int
    var aDigits: Int
    var hour: Int
    var minute: Int
    var second: Int
    /// "a" or "p" for 12-hour times, nil for 24-hour times.
    var meridiem: Character?
    /// Everything after the date/time prefix.
    var body: String
    var style: CVExportStyle
    /// Written in another language (local word for AM/PM, local digits), so the American
    /// month/day order is not a sensible guess.
    var localized = false
}

struct CVParseResult {
    var messages: [CVMessage]
    /// Senders in order of first appearance (system messages excluded).
    var participants: [String]
    var dateOrder: CVDateOrder
    var style: CVExportStyle?
}

/// Parses the text file produced by a messaging app's "Export Chat". Pure and unit-tested.
enum ChatParser {

    /// Direction marks and isolates exports sprinkle around names and system lines, plus the BOM.
    static let directionMarks: Set<UInt32> = [
        0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
        0x2066, 0x2067, 0x2068, 0x2069, 0xFEFF,
    ]

    // Also "2024. 3. 9.", "09/03/2024 à 19:05" and "9.3.2024 klo 19.05". \d matches the digits of every script.
    private static let datePart = #"(\d{1,4})[/.\-]\s?(\d{1,2})[/.\-]\s?(\d{1,4})\.?[,،]?\s+(?:(?:à|às|a las|alle|klo|kl\.?|um|at|om)\s+)?"#
    /// Words for AM and PM that stand in front of the time ("下午7:05").
    private static let wordsBeforeTime = "上午|凌晨|清晨|早上|午前|오전|ÖÖ|下午|中午|晚上|午後|오후|ÖS"
    private static let afternoonWords: Set<String> = ["下午", "中午", "晚上", "午後", "오후", "ÖS"]
    private static let timePart = "(?:(" + wordsBeforeTime + #")\s*)?(\d{1,2})[:.](\d{2})(?:[:.](\d{2}))?(?:\s*([AaPp]\.?\s*[Mm]\.?|[صم]|[πμΠΜ]\.?\s?[μΜ]\.?))?"#

    private static let bracketedRegex: NSRegularExpression = {
        let pattern = #"^\["# + datePart + timePart + #"\]\s?(.*)$"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let dashedRegex: NSRegularExpression = {
        let pattern = "^" + datePart + timePart + #"\s+[-–]\s(.*)$"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    /// Some exports put the time first: "[19:05:42, 09/03/2024] Maya: hi" and "19:05, 09/03/2024 - Maya: hi".
    private static let dateOnly = #"(\d{1,4})[/.\-]\s?(\d{1,2})[/.\-]\s?(\d{1,4})\.?"#

    private static let bracketedTimeFirstRegex: NSRegularExpression = {
        let pattern = #"^\["# + timePart + #"[,،]?\s+"# + dateOnly + #"\]\s?(.*)$"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let dashedTimeFirstRegex: NSRegularExpression = {
        let pattern = "^" + timePart + #"[,،]?\s+"# + dateOnly + #"\s+[-–]\s(.*)$"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let iosAttachmentRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"<attached:\s*([^>]+)>"#, options: [.caseInsensitive])
    }()

    private static let androidAttachmentRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"^(.+\.[A-Za-z0-9]{2,5})\s+\(file attached\)\s*$"#, options: [.caseInsensitive])
    }()

    /// The same in other languages: "<adjunto: 0001-PHOTO.jpg>", "<附件：0001-PHOTO.jpg>".
    private static let iosLocalAttachmentRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"(?:^|[\u200E\u200F])\s*<[^<>:：\n]{2,40}[:：]\s*([^<>\n]+\.[A-Za-z0-9]{1,8})>"#, options: [])
    }()

    /// "IMG-20231231-WA0001.jpg (archivo adjunto)".
    private static let androidLocalAttachmentRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"^(.+\.[A-Za-z0-9]{2,5})\s+[(（][^()（）]{2,40}[)）]\s*$"#, options: [])
    }()

    /// File names only the exporting app makes, so the words behind them don't matter.
    private static let androidNameRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"^(?:IMG|VID|AUD|PTT|STK|DOC)-\d{8}-WA\d+\."#, options: [])
    }()

    // MARK: - Public API

    static func parse(_ text: String, timeZone: TimeZone = .current) -> CVParseResult {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        // Lines are walked in place: no second normalized copy of the file and no [String] of every line
        // (a 10-year group export is tens of MB and hundreds of thousands of lines).
        var pendings: [Pending] = []
        forEachLine(text) { slice in
            let line = String(slice)
            if let h = header(in: line) {
                pendings.append(makePending(h))
            } else if !pendings.isEmpty {
                pendings[pendings.count - 1].extra.append(line)
            }
        }

        let order = detectDateOrder(pendings.map { $0.header })
        var messages: [CVMessage] = []
        messages.reserveCapacity(pendings.count)
        var participants: [String] = []
        var seen = Set<String>()
        var lastDate = Date(timeIntervalSince1970: 0)
        var bracketedCount = 0
        let people = realSenders(pendings)

        for p in pendings {
            if p.header.style == .bracketed { bracketedCount += 1 }
            let date = makeDate(p.header, order: order, calendar: calendar) ?? lastDate
            lastDate = date

            var bodyLines = [p.firstText] + p.extra
            while bodyLines.count > 1, bodyLines[bodyLines.count - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                bodyLines.removeLast()
            }
            let joined = bodyLines.joined(separator: "\n")
            let extracted = extractAttachment(from: joined, marked: p.leadingMark)

            var sender = p.sender
            // iPhone exports put a left-to-right mark in front of system lines ("‎Alex added Sam"),
            // but also in front of attachments, polls, places and deleted messages. Those stay with their
            // sender: only a known notice, or a name that never writes itself (the group), is a system line.
            let markedLine = p.header.style == .bracketed && p.leadingMark
            if let name = sender, markedLine, extracted.attachment == nil, !isSenderEvent(extracted.text),
               !people.contains(name) || isSystemNotice(extracted.text) {
                sender = nil
            }
            let text = sender == nil || markedLine ? removeMarks(extracted.text).trimmingCharacters(in: .whitespaces) : extracted.text

            if let s = sender, !seen.contains(s) {
                seen.insert(s)
                participants.append(s)
            }
            messages.append(CVMessage(id: messages.count, date: date, sender: sender, text: text,
                                      attachment: extracted.attachment))
        }

        let style: CVExportStyle?
        if pendings.isEmpty {
            style = nil
        } else {
            style = bracketedCount * 2 >= pendings.count ? .bracketed : .dashed
        }
        return CVParseResult(messages: messages, participants: participants, dateOrder: order, style: style)
    }

    /// Names with at least one message that can't be a system line.
    private static func realSenders(_ pendings: [Pending]) -> Set<String> {
        var names = Set<String>()
        for p in pendings {
            guard let name = p.sender, !names.contains(name) else { continue }
            if !p.leadingMark || p.header.style == .dashed || isSenderEvent(p.firstText)
                || extractAttachment(from: p.firstText, marked: true).attachment != nil {
                names.insert(name)
            }
        }
        return names
    }

    /// Calls `body` for each line, splitting on \n, \r\n and \r (empty lines included, like the old split).
    static func forEachLine(_ source: String, _ body: (Substring) -> Void) {
        var text = source
        text.makeContiguousUTF8() // no-op for native strings; UTF-16 decoded text is bridged and slow to walk
        let utf8 = text.utf8
        var start = utf8.startIndex
        var i = start
        while i != utf8.endIndex {
            let byte = utf8[i]
            if byte == 0x0A || byte == 0x0D {
                body(text[start..<i])
                var next = utf8.index(after: i)
                if byte == 0x0D, next != utf8.endIndex, utf8[next] == 0x0A { next = utf8.index(after: next) }
                start = next
                i = next
            } else {
                i = utf8.index(after: i)
            }
        }
        body(text[start..<utf8.endIndex])
    }

    /// Matches the date/time prefix of a line. Returns nil for continuation lines.
    static func header(in rawLine: String) -> CVHeader? {
        let line = normalizeHeaderLine(rawLine)
        guard let first = line.first, first == "[" || first.isNumber else { return nil }
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)

        var style = CVExportStyle.bracketed
        var match = bracketedRegex.firstMatch(in: line, options: [], range: full)
        if match == nil {
            match = dashedRegex.firstMatch(in: line, options: [], range: full)
            style = .dashed
        }
        // Group numbers: date 1-3, word before the time 4, time 5-7, AM/PM 8. With the time first they move.
        var timeFirst = false
        if match == nil {
            match = bracketedTimeFirstRegex.firstMatch(in: line, options: [], range: full)
            style = .bracketed
            timeFirst = match != nil
        }
        if match == nil {
            match = dashedTimeFirstRegex.firstMatch(in: line, options: [], range: full)
            style = .dashed
            timeFirst = match != nil
        }
        guard let m = match else { return nil }
        let dateAt = timeFirst ? 6 : 1, timeAt = timeFirst ? 1 : 4

        func group(_ i: Int) -> String? {
            let r = m.range(at: i)
            if r.location == NSNotFound { return nil }
            return ns.substring(with: r)
        }

        guard let aText = group(dateAt), let bText = group(dateAt + 1), let cText = group(dateAt + 2),
              let hourText = group(timeAt + 1), let minuteText = group(timeAt + 2),
              let a = number(aText), let b = number(bText), let c = number(cText),
              let hour = number(hourText), let minute = number(minuteText) else { return nil }
        let second: Int = group(timeAt + 3).flatMap { number($0) } ?? 0
        let before = group(timeAt)
        let after = group(timeAt + 4)
        var meridiem: Character?
        if let before {
            // "下午19:05" is a 24-hour time already.
            if hour <= 12 { meridiem = afternoonWords.contains(before) ? "p" : "a" }
        } else if let first = after?.lowercased().first {
            meridiem = "aصπ".contains(first) ? "a" : "p"
        }
        let body = group(9) ?? ""

        if after != nil {
            guard hour >= 1 && hour <= 12 else { return nil }
        } else {
            guard hour <= 23 else { return nil }
        }
        guard minute <= 59, second <= 59 else { return nil }

        return CVHeader(a: a, b: b, c: c, aDigits: aText.count, hour: hour, minute: minute, second: second,
                        meridiem: meridiem, body: body, style: style,
                        localized: before != nil || after?.first?.isASCII == false || aText.first?.isASCII == false)
    }

    /// Reads the digits of any script ("٢٠٢٤" too).
    static func number(_ text: String) -> Int? {
        var value = 0
        for ch in text {
            guard let digit = ch.wholeNumberValue, digit < 10 else { return nil }
            value = value * 10 + digit
        }
        return text.isEmpty ? nil : value
    }

    /// Works out whether dates are day/month, month/day or year-first, using every line in the file.
    static func detectDateOrder(_ headers: [CVHeader]) -> CVDateOrder {
        if headers.contains(where: { $0.aDigits == 4 }) { return .yearMonthDay }
        var firstOver12 = 0
        var secondOver12 = 0
        for h in headers {
            if h.a > 12 { firstOver12 += 1 }
            if h.b > 12 { secondOver12 += 1 }
        }
        if firstOver12 > 0 || secondOver12 > 0 {
            return firstOver12 >= secondOver12 ? .dayMonthYear : .monthDayYear
        }
        // Every value fits both ways: prefer the reading where the chat moves forward in time.
        let dmyBack = backwardSteps(headers, order: .dayMonthYear)
        let mdyBack = backwardSteps(headers, order: .monthDayYear)
        if dmyBack != mdyBack { return dmyBack < mdyBack ? .dayMonthYear : .monthDayYear }
        let uses12Hour = headers.contains { $0.meridiem != nil && !$0.localized }
        return uses12Hour ? .monthDayYear : .dayMonthYear
    }

    /// How many times the date would go backwards if read in `order`.
    static func backwardSteps(_ headers: [CVHeader], order: CVDateOrder) -> Int {
        var steps = 0
        var previous = -1
        for h in headers {
            let p = ymd(h, order)
            let yearPart: Int = p.year * 500
            let monthPart: Int = p.month * 40
            let key: Int = yearPart + monthPart + p.day
            if previous >= 0 && key < previous { steps += 1 }
            previous = key
        }
        return steps
    }

    static func ymd(_ h: CVHeader, _ order: CVDateOrder) -> (year: Int, month: Int, day: Int) {
        switch order {
        case .dayMonthYear: return (fullYear(h.c), h.b, h.a)
        case .monthDayYear: return (fullYear(h.c), h.a, h.b)
        case .yearMonthDay: return (fullYear(h.a), h.b, h.c)
        }
    }

    static func fullYear(_ y: Int) -> Int { y < 100 ? 2000 + y : y }

    static func hour24(_ hour: Int, meridiem: Character?) -> Int {
        guard let m = meridiem else { return hour }
        if m == "a" { return hour == 12 ? 0 : hour }
        return hour == 12 ? 12 : hour + 12
    }

    static func makeDate(_ h: CVHeader, order: CVDateOrder, calendar: Calendar) -> Date? {
        let p = ymd(h, order)
        guard p.month >= 1 && p.month <= 12, p.day >= 1 && p.day <= 31 else { return nil }
        var comps = DateComponents()
        comps.year = p.year
        comps.month = p.month
        comps.day = p.day
        comps.hour = hour24(h.hour, meridiem: h.meridiem)
        comps.minute = h.minute
        comps.second = h.second
        return calendar.date(from: comps)
    }

    /// Finds an attachment marker and returns it with the remaining caption text.
    /// `marked`: the export put a direction mark in front, so the app wrote this line, not a person.
    static func extractAttachment(from text: String, marked: Bool = false) -> (attachment: CVAttachment?, text: String) {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)

        // iPhone: "<attached: 00000012-PHOTO-2023-12-31-21-41-05.jpg>"
        var iosMatch = iosAttachmentRegex.firstMatch(in: text, options: [], range: full)
        if iosMatch == nil, marked || text.contains("\u{200E}<") {
            iosMatch = iosLocalAttachmentRegex.firstMatch(in: text, options: [], range: full)
        }
        if let m = iosMatch {
            let rawName = ns.substring(with: m.range(at: 1))
            let name = removeMarks(rawName).trimmingCharacters(in: .whitespaces)
            let rest = removeMarks(ns.replacingCharacters(in: m.range, with: ""))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                return (CVAttachment(fileName: name, kind: .from(fileName: name)), rest)
            }
        }

        var lines = text.components(separatedBy: "\n")
        let firstLine = removeMarks(lines.first ?? "").trimmingCharacters(in: .whitespaces)
        let firstNS = firstLine as NSString

        // Android: "IMG-20231231-WA0001.jpg (file attached)", caption on the next lines.
        let firstFull = NSRange(location: 0, length: firstNS.length)
        var androidMatch = androidAttachmentRegex.firstMatch(in: firstLine, options: [], range: firstFull)
        if androidMatch == nil, firstLine.hasSuffix(")") || firstLine.hasSuffix("）"),
           marked || androidNameRegex.firstMatch(in: firstLine, options: [], range: firstFull) != nil {
            androidMatch = androidLocalAttachmentRegex.firstMatch(in: firstLine, options: [], range: firstFull)
        }
        if let m = androidMatch {
            let name = firstNS.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            lines.removeFirst()
            let rest = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return (CVAttachment(fileName: name, kind: .from(fileName: name)), rest)
        }

        // Exported "without media": "image omitted", "<Media omitted>", "Report.pdf • 3 pages document omitted".
        if let kind = omittedKind(firstLine) ?? (marked ? localOmittedKind(firstLine) : nil) {
            lines.removeFirst()
            let rest = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return (CVAttachment(fileName: nil, kind: kind), rest)
        }
        return (nil, text)
    }

    static func omittedKind(_ line: String) -> CVMediaKind? {
        let l = line.lowercased().trimmingCharacters(in: .whitespaces)
        switch l {
        case "image omitted": return .photo
        case "video omitted", "gif omitted": return .video
        case "audio omitted": return .audio
        case "sticker omitted": return .sticker
        case "contact card omitted": return .contact
        case "<media omitted>", "<multimedia omitido>", "<medien ausgeschlossen>", "<médias omis>", "<mídia oculta>",
             "<media omessi>", "<media weggelaten>", "<без медиафайлов>", "<medya dahil edilmedi>",
             "<media tidak disertakan>", "<pominięto multimedia>", "<تم استبعاد الوسائط>", "<मीडिया के बिना>",
             "<省略多媒体文件>", "<媒體已略去>", "<メディアは含まれていません>", "<미디어 파일 제외됨>": return .other
        default: break
        }
        if l.hasSuffix("document omitted") { return .document }
        return nil
    }

    /// "imagen omitida", "Bild weggelassen": a word for "left out" together with a word for the kind of file.
    /// Only for lines the app wrote itself, never for what people type.
    static func localOmittedKind(_ line: String) -> CVMediaKind? {
        let l = line.lowercased()
        let leftOut = ["omitid", "ocultad", "weggelassen", "ausgelassen", "omess", "absent", "omis", "weggelaten",
                       "utelämna", "udelad", "utelatt", "pominięt", "пропущен", "atlandı", "忽略", "省略", "생략"]
        guard l.count <= 120, leftOut.contains(where: { l.contains($0) }) else { return nil }
        let kinds: [(words: [String], kind: CVMediaKind)] = [
            (["document", "dokument", "documento", "документ", "belge", "文件", "文档", "문서"], .document),
            (["sticker", "figurinha", "autocollant", "стикер", "çıkartma", "贴图", "貼圖", "ステッカー", "스티커"], .sticker),
            (["contact", "kontakt", "contatto", "contato", "контакт", "联系人", "聯絡人", "連絡先", "연락처"], .contact),
            (["audio", "áudio", "аудио", "音频", "音訊", "音声", "오디오"], .audio),
            (["video", "vídeo", "vidéo", "gif", "видео", "视频", "影片", "動画", "비디오", "동영상"], .video),
            (["image", "imagen", "imagem", "immagin", "bild", "afbeelding", "изображение", "görüntü", "obraz",
              "图像", "图片", "圖片", "画像", "이미지", "사진"], .photo),
        ]
        return kinds.first { entry in entry.words.contains { l.contains($0) } }?.kind
    }

    /// Per-sender events that iPhone exports also prefix with a left-to-right mark.
    static func isSenderEvent(_ text: String) -> Bool {
        let l = removeMarks(text).lowercased()
        let phrases = ["this message was deleted", "you deleted this message", "missed voice call",
                       "missed video call", "voice call", "video call", "this message was edited",
                       "poll:", "location:", "live location", "waiting for this message", "you received a view once"]
        return phrases.contains { l.hasPrefix($0) }
    }

    /// Notices that a one-to-one chat shows under the name of the other person.
    static func isSystemNotice(_ text: String) -> Bool {
        let l = removeMarks(text).lowercased()
        if l.count > 400 { return false }
        let parts = [
            "end-to-end", "messages in this chat", "messages to this chat", "security code", "disappearing messages",
            "blocked this contact", "is a contact", "changed their phone number", "changed to a new number",
            "business account", "pinned a message",
            // "End-to-end encrypted" in other languages.
            "extremo a extremo", "ponta a ponta", "ende-zu-ende", "bout en bout", "crittografat", "eind-tot-eind",
            "сквозн", "uçtan uca", "端到端", "端對端", "エンドツーエンド", "종단간", "एंड-टू-एंड",
        ]
        return parts.contains { l.contains($0) }
    }

    // MARK: - Titles and "me"

    /// "Xyz Chat - Book Club.zip" / "Xyz Chat with Alex.txt" → "Book Club" / "Alex".
    static func title(fromFileName name: String) -> String {
        var base = (name as NSString).deletingPathExtension
        if let r = base.range(of: #"^\S+ Chat (?:- |with )"#, options: .regularExpression) {
            base.removeSubrange(r)
        }
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty || base == "_chat" { return "Imported Chat" }
        return base
    }

    /// A sensible first guess for which participant exported the chat.
    static func guessMe(participants: [String], title: String) -> String? {
        if let you = participants.first(where: { $0.caseInsensitiveCompare("You") == .orderedSame }) { return you }
        if participants.count == 2 {
            if participants[0].caseInsensitiveCompare(title) == .orderedSame { return participants[1] }
            if participants[1].caseInsensitiveCompare(title) == .orderedSame { return participants[0] }
        }
        return nil
    }

    // MARK: - Helpers

    private struct Pending {
        var header: CVHeader
        var sender: String?
        var firstText: String
        var leadingMark: Bool
        var extra: [String]
    }

    private static func makePending(_ h: CVHeader) -> Pending {
        // iPhone exports always name the sender, so a long name is a name. Android system lines have none.
        if let split = splitSender(h.body, long: h.style == .bracketed) {
            let stripped = stripLeadingMarks(split.text)
            return Pending(header: h, sender: split.name, firstText: stripped.text, leadingMark: stripped.hadMark, extra: [])
        }
        let stripped = stripLeadingMarks(h.body)
        return Pending(header: h, sender: nil, firstText: stripped.text, leadingMark: stripped.hadMark, extra: [])
    }

    static func splitSender(_ body: String, long: Bool = false) -> (name: String, text: String)? {
        if let r = body.range(of: ": ") {
            let name = cleanName(String(body[..<r.lowerBound]))
            guard plausibleSender(name, long: long) else { return nil }
            return (name, String(body[r.upperBound...]))
        }
        if body.hasSuffix(":") {
            let name = cleanName(String(body.dropLast()))
            guard plausibleSender(name, long: long) else { return nil }
            return (name, "")
        }
        return nil
    }

    static func plausibleSender(_ name: String, long: Bool = false) -> Bool {
        if name.isEmpty || name.count > (long ? 100 : 60) { return false }
        if name.contains("\"") || name.contains("\u{201C}") || name.contains("\u{201D}") { return false }
        let words = name.split(separator: " ")
        return words.count <= (long ? 15 : 6)
    }

    static func cleanName(_ raw: String) -> String {
        var name = removeMarks(raw).trimmingCharacters(in: .whitespaces)
        if name.hasPrefix("~") {
            name = String(name.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return name
    }

    static func removeMarks(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in s.unicodeScalars where !directionMarks.contains(scalar.value) {
            out.append(scalar)
        }
        return String(out)
    }

    static func stripLeadingMarks(_ s: String) -> (text: String, hadMark: Bool) {
        let scalars = Array(s.unicodeScalars)
        var start = 0
        while start < scalars.count, directionMarks.contains(scalars[start].value) {
            start += 1
        }
        if start == 0 { return (s, false) }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: scalars[start...])
        return (String(out), true)
    }

    /// Narrow and normal no-break spaces become plain spaces. Direction marks go up to the end of the
    /// date and time (Arabic exports have them inside the date), but stay in the text behind it.
    static func normalizeHeaderLine(_ line: String) -> String {
        var out = String.UnicodeScalarView()
        var inHeader = true
        var previous: UInt32 = 0
        for scalar in line.unicodeScalars {
            if inHeader {
                if directionMarks.contains(scalar.value) { continue }
                let dash = (scalar.value == 0x2D || scalar.value == 0x2013) && previous == 0x20
                if scalar.value == 0x5D || dash { inHeader = false }
            }
            switch scalar.value {
            case 0x202F, 0x00A0, 0x2009, 0x2007:
                out.append(Unicode.Scalar(UInt8(32)))
                previous = 0x20
            default:
                out.append(scalar)
                previous = scalar.value
            }
        }
        return String(out)
    }
}
