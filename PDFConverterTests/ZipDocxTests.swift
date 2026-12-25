import XCTest
@testable import PDFConverter

/// Minimal ZIP reader used only to verify `ZipWriter` output (walks the central directory).
private struct ZipEntry {
    let name: String
    let method: UInt16
    let crc: UInt32
    let data: Data
}

private func le16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
private func le32(_ b: [UInt8], _ i: Int) -> UInt32 {
    UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
}

private func readZip(_ data: Data) throws -> [ZipEntry] {
    let b = [UInt8](data)
    // End of central directory record is the last 22 bytes (no comment).
    let eocd = b.count - 22
    XCTAssertGreaterThanOrEqual(eocd, 0)
    XCTAssertEqual(le32(b, eocd), 0x0605_4B50, "EOCD signature")
    let count = Int(le16(b, eocd + 10))
    XCTAssertEqual(Int(le16(b, eocd + 8)), count)
    let cdSize = Int(le32(b, eocd + 12))
    var p = Int(le32(b, eocd + 16))
    XCTAssertEqual(p + cdSize, eocd, "central directory ends right before EOCD")

    var entries: [ZipEntry] = []
    for _ in 0..<count {
        XCTAssertEqual(le32(b, p), 0x0201_4B50, "central header signature")
        let method = le16(b, p + 10)
        let crc = le32(b, p + 16)
        let compSize = Int(le32(b, p + 20))
        let size = Int(le32(b, p + 24))
        let nameLen = Int(le16(b, p + 28))
        let extraLen = Int(le16(b, p + 30))
        let commentLen = Int(le16(b, p + 32))
        let offset = Int(le32(b, p + 42))
        let name = String(decoding: b[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
        XCTAssertEqual(compSize, size, "stored entries are not compressed")

        // Local header must agree with the central directory.
        XCTAssertEqual(le32(b, offset), 0x0403_4B50, "local header signature")
        XCTAssertEqual(le16(b, offset + 8), method)
        XCTAssertEqual(le32(b, offset + 14), crc)
        let localNameLen = Int(le16(b, offset + 26))
        let localExtraLen = Int(le16(b, offset + 28))
        let start = offset + 30 + localNameLen + localExtraLen
        let payload = Data(b[start..<(start + size)])
        entries.append(ZipEntry(name: name, method: method, crc: crc, data: payload))
        p += 46 + nameLen + extraLen + commentLen
    }
    return entries
}

final class CRC32Tests: XCTestCase {
    func testKnownVectors() {
        XCTAssertEqual(CRC32.checksum(Data()), 0)
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(CRC32.checksum(Data("The quick brown fox jumps over the lazy dog".utf8)), 0x414F_A339)
        XCTAssertEqual(CRC32.checksum(Data("a".utf8)), 0xE8B7_BE43)
    }

    func testSliceOfLargerDataMatchesCopy() {
        let big = Data("xx123456789yy".utf8)
        let slice = big[big.index(big.startIndex, offsetBy: 2)..<big.index(big.startIndex, offsetBy: 11)]
        XCTAssertEqual(CRC32.checksum(slice), 0xCBF4_3926, "Data slices with non-zero startIndex must work")
    }
}

final class ZipWriterTests: XCTestCase {
    func testEmptyArchiveIsJustEOCD() throws {
        let data = ZipWriter().finalize()
        XCTAssertEqual(data.count, 22)
        XCTAssertTrue(try readZip(data).isEmpty)
    }

    func testRoundTripStoredEntries() throws {
        var zip = ZipWriter(date: Date(timeIntervalSince1970: 1_700_000_000))
        zip.add("hello.txt", text: "Hello, world!")
        zip.add("folder/data.bin", data: Data((0..<256).map { UInt8($0) }))
        zip.add("ünïcode.txt", text: "✓")
        zip.add("empty.txt", data: Data())
        XCTAssertEqual(zip.count, 4)

        let entries = try readZip(zip.finalize())
        XCTAssertEqual(entries.map(\.name), ["hello.txt", "folder/data.bin", "ünïcode.txt", "empty.txt"])
        XCTAssertEqual(entries[0].data, Data("Hello, world!".utf8))
        XCTAssertEqual(entries[1].data.count, 256)
        XCTAssertEqual(entries[2].data, Data("✓".utf8))
        XCTAssertEqual(entries[3].data.count, 0)
        for e in entries {
            XCTAssertEqual(e.method, 0, "stored method")
            XCTAssertEqual(e.crc, CRC32.checksum(e.data), "CRC of \(e.name)")
        }
    }

    func testOutputIsDeterministicForSameDate() {
        func build() -> Data {
            var z = ZipWriter(date: Date(timeIntervalSince1970: 0))
            z.add("a.txt", text: "A")
            return z.finalize()
        }
        XCTAssertEqual(build(), build())
    }

    func testDosDateTime() {
        // 2024-03-15 13:45:30 UTC
        var c = DateComponents()
        c.year = 2024; c.month = 3; c.day = 15; c.hour = 13; c.minute = 45; c.second = 30
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let stamp = ZipWriter.dosDateTime(cal.date(from: c)!)
        XCTAssertEqual(stamp.date, UInt16(22639))
        XCTAssertEqual(stamp.time, UInt16(28079))
        // Dates before 1980 are clamped, not crashed on.
        XCTAssertEqual(ZipWriter.dosDateTime(Date(timeIntervalSince1970: 0)).date >> 9, 0)
    }
}

final class DocxWriterTests: XCTestCase {
    func testPackageHasRequiredParts() throws {
        let docx = DocxWriter.document(title: "Report", pages: [["First paragraph."], ["Second page."]])
        let entries = try readZip(docx)
        let names = Set(entries.map(\.name))
        XCTAssertEqual(names, ["[Content_Types].xml", "_rels/.rels", "word/document.xml"])
        XCTAssertEqual(entries.first?.name, "[Content_Types].xml", "content types should come first")

        let types = String(decoding: entries.first { $0.name == "[Content_Types].xml" }!.data, as: UTF8.self)
        XCTAssertTrue(types.contains("wordprocessingml.document.main+xml"))
        let rels = String(decoding: entries.first { $0.name == "_rels/.rels" }!.data, as: UTF8.self)
        XCTAssertTrue(rels.contains("Target=\"word/document.xml\""))
    }

    func testDocumentXMLIsWellFormedAndHasPageBreaks() throws {
        let xml = DocxWriter.documentXML(title: "Q&A <Notes>", pages: [["A & B", "x < y > z"], ["\"quoted\" 'single'"], ["Last"]])
        XCTAssertTrue(xml.contains("Q&amp;A &lt;Notes&gt;"))
        XCTAssertTrue(xml.contains("A &amp; B"))
        XCTAssertTrue(xml.contains("&quot;quoted&quot; &apos;single&apos;"))
        XCTAssertEqual(xml.components(separatedBy: "w:type=\"page\"").count - 1, 2, "one break between each page")

        let parser = XMLParser(data: Data(xml.utf8))
        XCTAssertTrue(parser.parse(), "document.xml must be valid XML: \(String(describing: parser.parserError))")

        for part in [DocxWriter.contentTypes, DocxWriter.rootRels] {
            XCTAssertTrue(XMLParser(data: Data(part.utf8)).parse())
        }
    }

    func testEscapeDropsInvalidXMLCharacters() {
        XCTAssertEqual(DocxWriter.escape("a\u{0}b\u{1F}c\u{FFFE}d"), "abcd")
        XCTAssertEqual(DocxWriter.escape("tab\there"), "tab here")
        XCTAssertEqual(DocxWriter.escape("line\nbreak"), "line break")
        XCTAssertEqual(DocxWriter.escape("emoji 😀 ok"), "emoji 😀 ok")
    }

    func testEmptyDocumentStillValid() throws {
        let xml = DocxWriter.documentXML(title: nil, pages: [])
        XCTAssertTrue(xml.contains("<w:p/>"))
        XCTAssertTrue(XMLParser(data: Data(xml.utf8)).parse())
        XCTAssertEqual(try readZip(DocxWriter.document(pages: [])).count, 3)
    }

    func testParagraphsFromPDFLines() {
        let text = """
        Quarterly results were strong
        across all regions this year.
        Revenue grew by twelve per-
        cent.

        Next steps:
        Hire two engineers
        """
        XCTAssertEqual(DocxWriter.paragraphs(from: text), [
            "Quarterly results were strong across all regions this year.",
            "Revenue grew by twelve percent.",
            "Next steps:",
            "Hire two engineers",
        ])
        XCTAssertEqual(DocxWriter.paragraphs(from: "  \n\n "), [])
        XCTAssertEqual(DocxWriter.paragraphs(from: "One\r\nTwo."), ["One Two."])
    }
}
