import XCTest
@testable import ChatVault

/// Built with Node's zlib: a directory entry, a deflated _chat.txt written with a data descriptor
/// (sizes only in the central directory), and a deflated 300-byte "photo".
let fixtureZipBase64 = "UEsDBBQAAAgAAAAAIQAAAAAAAAAAAAAAAAAGAAAAbWVkaWEvUEsDBBQACAgIAAAAIQAAAAAAAAAAAAAAAAAJAAAAX2NoYXQudHh0izY00jc21Dcy1lGwtDIxtDIwfdSwPsA3VsExJ7XCSsEjsaCgUiEvtVyhMjWxSFHhw/y+Tq5oFD1GVgYGUD3BiblWCo8a+mwSS0oSkzNSU6wUDCDASDfAwz/EX9fIwMhY19BI19hQ18hQ18RI18BAL6sg3Y4r2lDfUN/IREfB0MDKwABipCPcGcGJuakKJfkKlfmlOiCOnoJPfkmxQn6aQklqRckoZ+RyuABQSwcIuoUyG6oAAADBAgAAUEsDBBQAAAgIAAAAIQARVub5EwEAACwBAAAmAAAAMDAwMDAwMDItUEhPVE8tMjAyMy0xMi0zMS0yMS00Mi0wMC5qcGdjUPXKn7LzHrOGb9H0PQ/ZtANKZ+1/wqkXXDH30HMew7DqBUdf8ZtE1i0+8VbIPKZx2ekPolbxLSvPfZawTWpfc/GbtENq1/orP+WcM3o3Xf+j6JY9Yeut/yqeeZN33GVS9ymctvsBq5Z/ycx9jzl0g8rnHHzGbRBaNf/ISz7jiNpFx98ImkU3LD31XsQyrnnF2U/iNoltqy98lbJP6Vx3+YesU3rPxmu/FVyz+rfc/KfskTtp+x1GNe+Cqbvus2j6Fc/Y+4hdJ7Bs9oGnXPohlfMOv+A1Cq9ZeOy1gGlU/ZKT74QtYpuWn/koZp3Quur8F0m75I61l77LOKZ1b7j6S94ls2/zjb9K7jkTt91mIMH/AFBLAQIUABQAAAgAAAAAIQAAAAAAAAAAAAAAAAAGAAAAAAAAAAAAAAAAAAAAAABtZWRpYS9QSwECFAAUAAgICAAAACEAuoUyG6oAAADBAgAACQAAAAAAAAAAAAAAAAAkAAAAX2NoYXQudHh0UEsBAhQAFAAACAgAAAAhABFW5vkTAQAALAEAACYAAAAAAAAAAAAAAAAABQEAADAwMDAwMDAyLVBIT1RPLTIwMjMtMTItMzEtMjEtNDItMDAuanBnUEsFBgAAAAADAAMAvwAAAFwCAAAAAA=="

let fixtureChatLength = 705
let fixtureChatCRC: UInt32 = 456295866
let fixturePhotoCRC: UInt32 = 4192622097
let fixturePhotoName = "00000002-PHOTO-2023-12-31-21-42-00.jpg"

func fixtureZip() -> Data { Data(base64Encoded: fixtureZipBase64)! }

func fixturePhotoBytes() -> Data {
    var bytes: [UInt8] = []
    for i in 0..<300 {
        let value: Int = (i * 37) % 256
        bytes.append(UInt8(value))
    }
    return Data(bytes)
}

final class ZipArchiveTests: XCTestCase {

    func testCRC32KnownValues() {
        XCTAssertEqual(CVCRC32.checksum(Data("123456789".utf8)), 3421780262)
        XCTAssertEqual(CVCRC32.checksum(Data()), 0)
        XCTAssertEqual(CVCRC32.checksum(Data("hello hello hello chat vault".utf8)), 2046717773)
    }

    func testInflateRawDeflate() throws {
        let raw: [UInt8] = [0xcb, 0x48, 0xcd, 0xc9, 0xc9, 0x57, 0xc8, 0x40, 0x22, 0x93, 0x33, 0x12, 0x4b, 0x14,
                            0xca, 0x12, 0x4b, 0x73, 0x4a, 0x00]
        let out = try CVZipArchive.inflate(Data(raw), expectedSize: 28)
        XCTAssertEqual(String(data: out, encoding: .utf8), "hello hello hello chat vault")
        XCTAssertEqual(try CVZipArchive.inflate(Data(), expectedSize: 0), Data())
        XCTAssertThrowsError(try CVZipArchive.inflate(Data([0xFF, 0xFF]), expectedSize: 10))
    }

    func testReadsDeflateFixtureWithDataDescriptor() throws {
        let archive = try CVZipArchive(data: fixtureZip())
        XCTAssertEqual(archive.entries.map(\.name), ["media/", "_chat.txt", fixturePhotoName])
        XCTAssertTrue(archive.entries[0].isDirectory)

        let chatEntry = try XCTUnwrap(archive.entry(named: "_chat.txt"))
        XCTAssertEqual(chatEntry.method, 8)
        XCTAssertEqual(chatEntry.flags & 8, 8, "Fixture uses a data descriptor")
        XCTAssertEqual(chatEntry.uncompressedSize, fixtureChatLength)
        XCTAssertEqual(chatEntry.crc32, fixtureChatCRC)
        let chat = try archive.extract(chatEntry)
        XCTAssertEqual(chat.count, fixtureChatLength)
        let text = try XCTUnwrap(String(data: chat, encoding: .utf8))
        let parsed = ChatParser.parse(text, timeZone: utc)
        XCTAssertEqual(parsed.participants, ["Alex", "Sam"])
        XCTAssertEqual(parsed.messages.count, 3)
        XCTAssertEqual(parsed.messages[1].attachment?.fileName, fixturePhotoName)

        let photoEntry = try XCTUnwrap(archive.entry(named: fixturePhotoName))
        XCTAssertEqual(photoEntry.crc32, fixturePhotoCRC)
        XCTAssertEqual(try archive.extract(photoEntry), fixturePhotoBytes())
    }

    func testWriterRoundTrip() throws {
        let a = Data("first file".utf8)
        let b = fixturePhotoBytes()
        let zip = CVZipWriter.storedArchive([(name: "_chat.txt", data: a), (name: "folder/pic.jpg", data: b)])
        XCTAssertTrue(CVZipArchive.looksLikeZip(zip))
        let archive = try CVZipArchive(data: zip)
        XCTAssertEqual(archive.entries.count, 2)
        XCTAssertEqual(archive.entries[1].method, 0)
        XCTAssertEqual(try archive.extract(archive.entries[0]), a)
        let pic = try XCTUnwrap(archive.entry(named: "pic.jpg"), "Lookup by last path component")
        XCTAssertEqual(try archive.extract(pic), b)
    }

    func testReadsArchiveFromNonZeroStartIndexSlice() throws {
        var padded = Data([1, 2, 3])
        padded.append(fixtureZip())
        let sliceOnly = padded[3...]
        XCTAssertNotEqual(sliceOnly.startIndex, 0)
        let fromSlice = try CVZipArchive(data: sliceOnly)
        XCTAssertEqual(try fromSlice.extract(fromSlice.entries[1]).count, fixtureChatLength)
    }

    func testRejectsNonZipAndTruncatedData() {
        XCTAssertFalse(CVZipArchive.looksLikeZip(Data("[1/1/24, 9:00:00 AM] A: hi".utf8)))
        XCTAssertThrowsError(try CVZipArchive(data: Data("not a zip at all, sorry".utf8))) { error in
            XCTAssertEqual(error as? CVZipError, .notAZip)
        }
        XCTAssertThrowsError(try CVZipArchive(data: Data()))
        let zip = fixtureZip()
        XCTAssertThrowsError(try CVZipArchive(data: zip.prefix(zip.count - 30)))
    }

    func testDetectsCorruptStoredData() throws {
        var zip = CVZipWriter.storedArchive([(name: "a.txt", data: Data("abcdefgh".utf8))])
        // Local header is 30 bytes + 5-byte name; flip the first data byte.
        let index = 35
        zip[index] = zip[index] ^ 0xFF
        let archive = try CVZipArchive(data: zip)
        XCTAssertThrowsError(try archive.extract(archive.entries[0])) { error in
            XCTAssertEqual(error as? CVZipError, .crcMismatch("a.txt"))
        }
    }

    func testLittleEndianReader() {
        let r = CVByteReader(data: Data([0x50, 0x4b, 0x03, 0x04, 0xFF, 0xFF, 0xFF, 0xFF, 0x01, 0x00, 0x00, 0x00]))
        XCTAssertEqual(r.u16(0), 19280)
        XCTAssertEqual(r.u32(0), 67324752)
        XCTAssertEqual(r.u32(4), 4294967295)
        XCTAssertEqual(r.u64(4), 8589934591)
        XCTAssertEqual(CVZipWriter.le16(513), [1, 2])
        XCTAssertEqual(CVZipWriter.le32(67324752), [0x50, 0x4b, 0x03, 0x04])
    }
}
