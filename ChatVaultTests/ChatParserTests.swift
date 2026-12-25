import XCTest
@testable import ChatVault

let utc = TimeZone(identifier: "UTC")!

func utcComponents(_ date: Date) -> DateComponents {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = utc
    return cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
}

func parseUTC(_ text: String) -> CVParseResult { ChatParser.parse(text, timeZone: utc) }

final class ChatParserTests: XCTestCase {

    private func assertDate(_ date: Date, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0,
                            file: StaticString = #filePath, line: UInt = #line) {
        let c = utcComponents(date)
        XCTAssertEqual(c.year, y, "year", file: file, line: line)
        XCTAssertEqual(c.month, mo, "month", file: file, line: line)
        XCTAssertEqual(c.day, d, "day", file: file, line: line)
        XCTAssertEqual(c.hour, h, "hour", file: file, line: line)
        XCTAssertEqual(c.minute, mi, "minute", file: file, line: line)
        XCTAssertEqual(c.second, s, "second", file: file, line: line)
    }

    // MARK: Formats

    func testIOSBracketedFormat() {
        let r = parseUTC("[12/31/23, 9:41:05 PM] Alex: Hello there")
        XCTAssertEqual(r.messages.count, 1)
        XCTAssertEqual(r.style, .bracketed)
        XCTAssertEqual(r.dateOrder, .monthDayYear)
        let m = r.messages[0]
        XCTAssertEqual(m.sender, "Alex")
        XCTAssertEqual(m.text, "Hello there")
        assertDate(m.date, 2023, 12, 31, 21, 41, 5)
    }

    func testNarrowNoBreakSpaceAndLRMPrefix() {
        let r = parseUTC("\u{200E}[12/31/23, 9:41:05\u{202F}PM] Alex: Hi\n[12/31/23, 9:42:10\u{00A0}PM] Sam: Yo")
        XCTAssertEqual(r.messages.count, 2)
        XCTAssertEqual(r.messages.map { $0.sender }, ["Alex", "Sam"])
        assertDate(r.messages[0].date, 2023, 12, 31, 21, 41, 5)
        assertDate(r.messages[1].date, 2023, 12, 31, 21, 42, 10)
    }

    func testAndroidDashed24Hour() {
        let r = parseUTC("31/12/2023, 21:41 - Sam: Hey\n31/12/2023, 21:45 - Alex: Hi Sam")
        XCTAssertEqual(r.style, .dashed)
        XCTAssertEqual(r.dateOrder, .dayMonthYear)
        XCTAssertEqual(r.messages.count, 2)
        XCTAssertEqual(r.messages[0].sender, "Sam")
        XCTAssertEqual(r.messages[0].text, "Hey")
        assertDate(r.messages[0].date, 2023, 12, 31, 21, 41)
    }

    func testAndroidDashed12Hour() {
        let r = parseUTC("12/31/23, 9:41 PM - Sam: Hey\n12/31/23, 9:43\u{202F}pm - Alex: Hi")
        XCTAssertEqual(r.dateOrder, .monthDayYear)
        assertDate(r.messages[0].date, 2023, 12, 31, 21, 41)
        assertDate(r.messages[1].date, 2023, 12, 31, 21, 43)
    }

    func testTimeBeforeTheDate() {
        let r = parseUTC("[19:05:42, 09/03/2024] Maya: hello\n[19:06:10, 09/03/2024] Sam: hi\nsecond line\n7:15 PM, 13/03/2024 - Maya: later\n")
        XCTAssertEqual(r.messages.count, 3)
        XCTAssertEqual(r.messages[0].sender, "Maya")
        XCTAssertEqual(r.messages[0].text, "hello")
        XCTAssertEqual(r.messages[1].text, "hi\nsecond line")
        XCTAssertEqual(r.dateOrder, .dayMonthYear)
        assertDate(r.messages[0].date, 2024, 3, 9, 19, 5, 42)
        assertDate(r.messages[2].date, 2024, 3, 13, 19, 15)
        // A date-first line that looks a little like it must still be read the old way.
        XCTAssertEqual(parseUTC("09.03.24 19.05 - Maya: hi\n").messages.first?.sender, "Maya")
    }

    func testDayFirstTwoDigitYearBracketed24h() {
        let r = parseUTC("[31/12/23, 21:41:05] Alex: x\n[01/01/24, 08:00:00] Sam: y")
        XCTAssertEqual(r.dateOrder, .dayMonthYear)
        assertDate(r.messages[0].date, 2023, 12, 31, 21, 41, 5)
        assertDate(r.messages[1].date, 2024, 1, 1, 8, 0, 0)
    }

    func testDottedDatesAndDottedMeridiem() {
        let r = parseUTC("31.12.23, 21:41 - Max: Hallo\n[1/2/24, 7:05:00 p.m.] Ana: Hola")
        XCTAssertEqual(r.messages.count, 2)
        XCTAssertEqual(r.messages[0].sender, "Max")
        XCTAssertEqual(r.messages[1].sender, "Ana")
        XCTAssertEqual(utcComponents(r.messages[1].date).hour, 19)
    }

    func testYearFirst() {
        let r = parseUTC("[2024-03-02, 19:01:42] Maya: hi")
        XCTAssertEqual(r.dateOrder, .yearMonthDay)
        assertDate(r.messages[0].date, 2024, 3, 2, 19, 1, 42)
    }

    func testMidnightAndNoon() {
        let r = parseUTC("[1/15/24, 12:05:00 AM] A: night\n[1/15/24, 12:05:00 PM] A: noon")
        XCTAssertEqual(utcComponents(r.messages[0].date).hour, 0)
        XCTAssertEqual(utcComponents(r.messages[1].date).hour, 12)
    }

    // MARK: Date order detection

    func testDateOrderFromValuesOver12() {
        XCTAssertEqual(parseUTC("13/01/23, 10:00 - A: x").dateOrder, .dayMonthYear)
        XCTAssertEqual(parseUTC("01/13/23, 10:00 - A: x").dateOrder, .monthDayYear)
    }

    func testDateOrderFromSequenceWhenAmbiguous() {
        // Read day-first these go Jan 5 → Jan 6 → Feb 1; month-first would jump backwards.
        let dmy = "05/01/23, 10:00 - A: one\n06/01/23, 10:00 - B: two\n01/02/23, 10:00 - A: three"
        let r1 = parseUTC(dmy)
        XCTAssertEqual(r1.dateOrder, .dayMonthYear)
        assertDate(r1.messages[2].date, 2023, 2, 1, 10, 0)

        let mdy = "01/05/23, 10:00 - A: one\n01/06/23, 10:00 - B: two\n02/01/23, 10:00 - A: three"
        let r2 = parseUTC(mdy)
        XCTAssertEqual(r2.dateOrder, .monthDayYear)
        assertDate(r2.messages[2].date, 2023, 2, 1, 10, 0)
    }

    func testDateOrderTieBreaker() {
        XCTAssertEqual(parseUTC("[01/02/23, 9:00:00 AM] A: x").dateOrder, .monthDayYear)
        XCTAssertEqual(parseUTC("01/02/23, 09:00 - A: x").dateOrder, .dayMonthYear)
    }

    func testDetectDateOrderDirectly() {
        let h1 = CVHeader(a: 3, b: 4, c: 24, aDigits: 1, hour: 1, minute: 0, second: 0, meridiem: nil, body: "", style: .dashed)
        let h2 = CVHeader(a: 3, b: 25, c: 24, aDigits: 1, hour: 1, minute: 0, second: 0, meridiem: nil, body: "", style: .dashed)
        XCTAssertEqual(ChatParser.detectDateOrder([h1, h2]), .monthDayYear)
        XCTAssertEqual(ChatParser.fullYear(23), 2023)
        XCTAssertEqual(ChatParser.fullYear(1999), 1999)
        XCTAssertEqual(ChatParser.hour24(12, meridiem: "a"), 0)
        XCTAssertEqual(ChatParser.hour24(1, meridiem: "p"), 13)
        XCTAssertEqual(ChatParser.hour24(17, meridiem: nil), 17)
    }

    // MARK: Multi-line, system, attachments

    func testMultiLineMessages() {
        let text = """
        [3/9/24, 10:43:50 PM] Priya: Shortlist:
        1. The Quiet Orchard

        2. Salt and Starlight
        [3/10/24, 9:02:15 AM] Jordan: I vote 2


        """
        let r = parseUTC(text)
        XCTAssertEqual(r.messages.count, 2)
        XCTAssertEqual(r.messages[0].text, "Shortlist:\n1. The Quiet Orchard\n\n2. Salt and Starlight")
        XCTAssertEqual(r.messages[1].text, "I vote 2", "Trailing blank lines are trimmed")
    }

    func testLinesBeforeFirstHeaderAreIgnoredAndInvalidHeadersAreContinuations() {
        let r = parseUTC("garbage line\n[1/1/24, 9:00:00 AM] A: first\n25/25/24, 25:99 - not a header")
        XCTAssertEqual(r.messages.count, 1)
        XCTAssertEqual(r.messages[0].text, "first\n25/25/24, 25:99 - not a header")
    }

    func testCRLFAndBOM() {
        let r = parseUTC("\u{FEFF}[1/1/24, 9:00:00 AM] A: one\r\nmore\r\n[1/1/24, 9:01:00 AM] B: two\r\n")
        XCTAssertEqual(r.messages.count, 2)
        XCTAssertEqual(r.messages[0].text, "one\nmore")
        XCTAssertEqual(r.participants, ["A", "B"])
    }

    func testIOSSystemMessagesUseTheLRMMarker() {
        let text = "\u{200E}[3/2/24, 6:58:10 PM] Book Club: \u{200E}Maya created group \u{201C}Book Club\u{201D}\n"
            + "[3/2/24, 7:01:42 PM] Maya: Welcome!\n"
            + "[3/2/24, 7:02:00 PM] Leo: \u{200E}This message was deleted."
        let r = parseUTC(text)
        XCTAssertEqual(r.messages.count, 3)
        XCTAssertNil(r.messages[0].sender)
        XCTAssertTrue(r.messages[0].isSystem)
        XCTAssertEqual(r.messages[0].text, "Maya created group \u{201C}Book Club\u{201D}")
        XCTAssertEqual(r.messages[2].sender, "Leo", "Deleted markers stay with their sender")
        XCTAssertEqual(r.participants, ["Maya", "Leo"], "The group name is not a participant")
    }

    func testAndroidSystemMessages() {
        let text = """
        12/31/23, 21:40 - Messages and calls are end-to-end encrypted. Tap to learn more.
        12/31/23, 21:41 - Alex added Sam
        12/31/23, 21:42 - Alex changed the subject to "Trip: Day 1"
        12/31/23, 21:43 - Sam: Thanks for adding me
        """
        let r = parseUTC(text)
        XCTAssertEqual(r.messages.count, 4)
        XCTAssertEqual(r.messages.filter(\.isSystem).count, 3)
        XCTAssertEqual(r.participants, ["Sam"])
    }

    func testIOSAttachments() {
        let text = "[12/31/23, 9:41:05 PM] Sam: \u{200E}<attached: 00000012-PHOTO-2023-12-31-21-41-05.jpg>\n"
            + "[12/31/23, 9:42:05 PM] Sam: \u{200E}<attached: 00000013-VIDEO-2023-12-31-21-42-05.mp4>\n"
            + "[12/31/23, 9:43:05 PM] Alex: \u{200E}<attached: 00000014-AUDIO-2023-12-31-21-43-05.opus>\n"
            + "[12/31/23, 9:44:05 PM] Alex: \u{200E}<attached: 00000015-Report.pdf>"
        let r = parseUTC(text)
        XCTAssertEqual(r.messages.count, 4)
        XCTAssertEqual(r.messages[0].attachment, CVAttachment(fileName: "00000012-PHOTO-2023-12-31-21-41-05.jpg", kind: .photo))
        XCTAssertEqual(r.messages[0].sender, "Sam", "Attachments keep their sender despite the LRM")
        XCTAssertEqual(r.messages[0].text, "")
        XCTAssertEqual(r.messages[1].attachment?.kind, .video)
        XCTAssertEqual(r.messages[2].attachment?.kind, .audio)
        XCTAssertEqual(r.messages[3].attachment?.kind, .document)
    }

    func testAndroidAttachmentWithCaption() {
        let r = parseUTC("12/31/23, 21:41 - Sam: IMG-20231231-WA0001.jpg (file attached)\nLook at this view")
        let m = r.messages[0]
        XCTAssertEqual(m.attachment?.fileName, "IMG-20231231-WA0001.jpg")
        XCTAssertEqual(m.attachment?.kind, .photo)
        XCTAssertEqual(m.text, "Look at this view")
    }

    func testOmittedMedia() {
        let r = parseUTC("[1/1/24, 9:00:00 AM] A: \u{200E}image omitted\n1/1/24, 09:01 - B: <Media omitted>\n"
                         + "[1/1/24, 9:02:00 AM] A: \u{200E}Report.pdf \u{2022} \u{200E}3 pages \u{200E}document omitted")
        XCTAssertEqual(r.messages.count, 3)
        XCTAssertEqual(r.messages[0].attachment, CVAttachment(fileName: nil, kind: .photo))
        XCTAssertEqual(r.messages[0].sender, "A")
        XCTAssertTrue(r.messages[0].attachment?.isOmitted == true)
        XCTAssertEqual(r.messages[1].attachment?.kind, .other)
        XCTAssertEqual(r.messages[2].attachment?.kind, .document)
    }

    func testMediaKindFromFileName() {
        XCTAssertEqual(CVMediaKind.from(fileName: "a.JPG"), .photo)
        XCTAssertEqual(CVMediaKind.from(fileName: "a.webp"), .sticker)
        XCTAssertEqual(CVMediaKind.from(fileName: "a.mov"), .video)
        XCTAssertEqual(CVMediaKind.from(fileName: "a.m4a"), .audio)
        XCTAssertEqual(CVMediaKind.from(fileName: "a.vcf"), .contact)
        XCTAssertEqual(CVMediaKind.from(fileName: "a.docx"), .document)
        XCTAssertEqual(CVMediaKind.from(fileName: "noext"), .other)
    }

    func testSenderNamesAreCleaned() {
        let r = parseUTC("1/1/24, 09:00 - \u{2068}~\u{202F}Alex\u{2069}: hi")
        XCTAssertEqual(r.messages[0].sender, "Alex")
        XCTAssertFalse(ChatParser.plausibleSender("Alex changed the group description to something long"))
        XCTAssertTrue(ChatParser.plausibleSender("+1 555 010 0000"))
    }

    func testIdsAndParticipantsOrder() {
        let r = parseUTC("[1/1/24, 9:00:00 AM] B: 1\n[1/1/24, 9:01:00 AM] A: 2\n[1/1/24, 9:02:00 AM] B: 3")
        XCTAssertEqual(r.messages.map(\.id), [0, 1, 2])
        XCTAssertEqual(r.participants, ["B", "A"])
    }

    func testEmptyTextAndNameWithColonAtLineEnd() {
        let r = parseUTC("[1/1/24, 9:00:00 AM] A:\nsecond line")
        XCTAssertEqual(r.messages[0].sender, "A")
        XCTAssertEqual(r.messages[0].text, "\nsecond line")
    }

    // MARK: Other languages

    func testDatesInOtherLanguages() {
        let cases: [(line: String, hour: Int, sender: String)] = [
            ("[2024/3/9 下午7:05:00] 小明: 你好", 19, "小明"),
            ("[2024. 3. 9. 오전 12:05:00] 민수: 안녕", 0, "민수"),
            ("2024/3/9 下午7:05 - 小明: 你好", 19, "小明"),
            ("09/03/2024 à 19:05 - Zoé: salut", 19, "Zoé"),
            ("9.3.2024 klo 19.05 - Aino: moi", 19, "Aino"),
            ("9. 3. 2024 19:05 - Eva: ahoj", 19, "Eva"),
            ("[٩\u{200F}/٣\u{200F}/٢٠٢٤، ٧:٠٥:٠٠ م] علي: مرحبا", 19, "علي"),
            ("9/3/24, 7:05 μ.μ. - Νίκος: γεια", 19, "Νίκος"),
        ]
        for c in cases {
            let r = parseUTC(c.line)
            XCTAssertEqual(r.messages.count, 1, c.line)
            guard let m = r.messages.first else { continue }
            XCTAssertEqual(m.sender, c.sender, c.line)
            assertDate(m.date, 2024, 3, 9, c.hour, 5)
        }
    }

    func testMarksBehindTheDateStillShowSystemLines() {
        XCTAssertEqual(ChatParser.header(in: "\u{200E}[1/1/24, 9:00:00 AM] A: \u{200E}x")?.body, "A: \u{200E}x")
        XCTAssertEqual(ChatParser.header(in: "1/1/24, 09:00 - \u{200E}IMG-1.jpg")?.body, "\u{200E}IMG-1.jpg")
    }

    func testAttachmentsInOtherLanguages() {
        let r = parseUTC("[1/1/24, 9:00:00] Ana: \u{200E}<adjunto: 00000012-PHOTO-2024-01-01.jpg>\n"
                         + "[1/1/24, 9:01:00] Ana: Mira \u{200E}<adjunto: 00000013-VIDEO-2024-01-01.mp4>\n"
                         + "[1/1/24, 9:02:00] Ana: \u{200E}imagen omitida\n"
                         + "[1/1/24, 9:03:00] Ana: \u{200E}Dokument weggelassen\n"
                         + "1/1/24, 09:04 - Ana: IMG-20240101-WA0001.jpg (archivo adjunto)\nhola\n"
                         + "1/1/24, 09:05 - Ana: <Multimedia omitido>\n"
                         + "1/1/24, 09:06 - Ana: mira informe.pdf (la última versión)")
        XCTAssertEqual(r.messages.map(\.sender), Array(repeating: "Ana", count: 7))
        XCTAssertEqual(r.messages[0].attachment?.fileName, "00000012-PHOTO-2024-01-01.jpg")
        XCTAssertEqual(r.messages[1].attachment?.kind, .video)
        XCTAssertEqual(r.messages[1].text, "Mira")
        XCTAssertEqual(r.messages[2].attachment, CVAttachment(fileName: nil, kind: .photo))
        XCTAssertEqual(r.messages[3].attachment, CVAttachment(fileName: nil, kind: .document))
        XCTAssertEqual(r.messages[4].attachment?.fileName, "IMG-20240101-WA0001.jpg")
        XCTAssertEqual(r.messages[4].text, "hola")
        XCTAssertEqual(r.messages[5].attachment?.kind, .other)
        XCTAssertNil(r.messages[6].attachment, "typed by a person")
    }

    func testPollsAndUnknownMarkedLinesKeepTheirSender() {
        let r = parseUTC("[1/1/24, 9:00:00 AM] Trip: \u{200E}Ana creó el grupo\n"
                         + "[1/1/24, 9:01:00 AM] Ana: \u{200E}POLL:\n\u{200E}Where?\n\u{200E}OPTION: Rome (1 vote)\n"
                         + "[1/1/24, 9:02:00 AM] Ben: \u{200E}Ubicación: https://maps.example.com\n"
                         + "[1/1/24, 9:03:00 AM] Ben: hi\n"
                         + "[1/1/24, 9:04:00 AM] Ben: \u{200E}Messages and calls are end-to-end encrypted.")
        XCTAssertEqual(r.messages.map(\.sender), [nil, "Ana", "Ben", "Ben", nil])
        XCTAssertEqual(r.messages[1].text, "POLL:\nWhere?\nOPTION: Rome (1 vote)")
        XCTAssertEqual(r.participants, ["Ana", "Ben"])
    }

    func testLongNamesInIPhoneExports() {
        let name = "Dr. Maria del Carmen de la Cruz y Santos Lopez"
        XCTAssertEqual(parseUTC("[1/1/24, 9:00:00 AM] \(name): hi").messages.first?.sender, name)
    }

    // MARK: Titles, me guess, samples

    func testTitleFromFileName() {
        XCTAssertEqual(ChatParser.title(fromFileName: "Messenger Chat - Book Club.zip"), "Book Club")
        XCTAssertEqual(ChatParser.title(fromFileName: "Messenger Chat with Alex.txt"), "Alex")
        XCTAssertEqual(ChatParser.title(fromFileName: "_chat.txt"), "Imported Chat")
        XCTAssertEqual(ChatParser.title(fromFileName: "Family.zip"), "Family")
    }

    func testGuessMe() {
        XCTAssertEqual(ChatParser.guessMe(participants: ["Alex", "Sam"], title: "Alex"), "Sam")
        XCTAssertEqual(ChatParser.guessMe(participants: ["Alex", "Sam"], title: "sam"), "Alex")
        XCTAssertEqual(ChatParser.guessMe(participants: ["Maya", "You", "Leo"], title: "Club"), "You")
        XCTAssertNil(ChatParser.guessMe(participants: ["Maya", "Leo", "Priya"], title: "Club"))
    }

    func testSampleChatsParse() {
        let book = parseUTC(SampleChats.bookClubText)
        XCTAssertEqual(book.participants, ["Maya", "Leo", "Jordan", "Priya"])
        XCTAssertEqual(book.messages.filter(\.isSystem).count, 2)
        XCTAssertEqual(book.messages.compactMap { $0.attachment?.fileName }, [SampleChats.photoName])
        XCTAssertTrue(book.messages.contains { $0.text.contains("1. The Quiet Orchard") })

        let hike = parseUTC(SampleChats.alexSamText)
        XCTAssertEqual(hike.participants, ["Alex", "Sam"])
        XCTAssertEqual(hike.messages.filter(\.isSystem).count, 1)
        XCTAssertTrue(hike.messages.contains { $0.attachment == CVAttachment(fileName: nil, kind: .audio) })
        XCTAssertFalse(SampleChats.bookClubText.localizedCaseInsensitiveContains("whats" + "app"))
    }
}
