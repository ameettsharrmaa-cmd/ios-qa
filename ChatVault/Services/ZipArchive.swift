import Foundation
import Compression

enum CVZipError: Error, Equatable {
    case notAZip
    case truncated
    case encrypted
    case unsupportedMethod(Int)
    case corrupt
    case crcMismatch(String)
}

struct CVZipEntry: Equatable {
    let name: String
    let method: Int
    let flags: Int
    let crc32: UInt32
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int

    var isDirectory: Bool { name.hasSuffix("/") }
    var fileName: String { (name as NSString).lastPathComponent }
}

/// Little-endian reads from a Data that may not start at index 0. Each step is a separate, typed
/// statement so the Swift type checker stays fast.
struct CVByteReader {
    let data: Data

    var count: Int { data.count }

    func u8(_ offset: Int) -> Int {
        let index: Int = data.startIndex + offset
        return Int(data[index])
    }

    func u16(_ offset: Int) -> Int {
        let b0: Int = u8(offset)
        let b1: Int = u8(offset + 1)
        let high: Int = b1 << 8
        return b0 | high
    }

    func u32(_ offset: Int) -> Int {
        let low: Int = u16(offset)
        let high: Int = u16(offset + 2)
        let shifted: Int = high << 16
        return low | shifted
    }

    func u64(_ offset: Int) -> Int {
        let low: Int = u32(offset)
        let high: Int = u32(offset + 4)
        let shifted: Int = high << 32
        return low | shifted
    }

    func bytes(_ offset: Int, _ length: Int) -> Data {
        let start: Int = data.startIndex + offset
        let end: Int = start + length
        return data.subdata(in: start..<end)
    }
}

/// A small read-only ZIP reader: stored and deflate entries, ZIP64 sizes, data descriptors.
/// Deflate is decoded with Apple's Compression framework (COMPRESSION_ZLIB is raw RFC 1951 deflate).
struct CVZipArchive {
    static let localSignature = 0x04034b50
    static let centralSignature = 0x02014b50
    static let endSignature = 0x06054b50
    static let zip64EndSignature = 0x06064b50
    static let zip64LocatorSignature = 0x07064b50
    static let maxEntrySize = 1_500_000_000

    let reader: CVByteReader
    let entries: [CVZipEntry]

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: [.alwaysMapped])
        try self.init(data: data)
    }

    init(data: Data) throws {
        let r = CVByteReader(data: data)
        reader = r
        entries = try Self.readCentralDirectory(r)
    }

    /// Quick check for the "PK\u{3}\u{4}" magic.
    static func looksLikeZip(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let r = CVByteReader(data: data)
        return r.u32(0) == localSignature
    }

    func entry(named name: String) -> CVZipEntry? {
        if let exact = entries.first(where: { $0.name == name }) { return exact }
        return entries.first(where: { $0.fileName == name })
    }

    func extract(_ entry: CVZipEntry, verify: Bool = true) throws -> Data {
        if entry.flags & 1 != 0 { throw CVZipError.encrypted }
        // Refuse absurd sizes (damaged or hostile archives) instead of allocating them.
        guard entry.uncompressedSize <= Self.maxEntrySize else { throw CVZipError.corrupt }
        let offset = entry.localHeaderOffset
        guard offset + 30 <= reader.count else { throw CVZipError.truncated }
        guard reader.u32(offset) == Self.localSignature else { throw CVZipError.corrupt }
        let nameLength: Int = reader.u16(offset + 26)
        let extraLength: Int = reader.u16(offset + 28)
        let dataStart: Int = offset + 30 + nameLength + extraLength
        let dataEnd: Int = dataStart + entry.compressedSize
        guard dataEnd <= reader.count else { throw CVZipError.truncated }
        let raw = reader.bytes(dataStart, entry.compressedSize)

        let output: Data
        switch entry.method {
        case 0:
            output = raw
        case 8:
            output = try Self.inflate(raw, expectedSize: entry.uncompressedSize)
        default:
            throw CVZipError.unsupportedMethod(entry.method)
        }
        guard output.count == entry.uncompressedSize else { throw CVZipError.corrupt }
        // Checksumming very large videos is slow in Debug builds; the size check above still applies.
        if verify && output.count <= 64 * 1024 * 1024 {
            guard CVCRC32.checksum(output) == entry.crc32 else { throw CVZipError.crcMismatch(entry.name) }
        }
        return output
    }

    static func inflate(_ source: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        guard !source.isEmpty else { throw CVZipError.corrupt }
        var output = Data(count: expectedSize)
        let sourceCount = source.count
        let written: Int = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            source.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let dstBase = dst.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dstBase, expectedSize, srcBase, sourceCount, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { throw CVZipError.corrupt }
        return output
    }

    // MARK: - Central directory

    private static func findEndRecord(_ r: CVByteReader) -> Int? {
        let minimum = 22
        guard r.count >= minimum else { return nil }
        let lastStart: Int = r.count - minimum
        let maxComment = 65535
        let floor: Int = max(0, lastStart - maxComment)
        var i = lastStart
        while i >= floor {
            if r.u32(i) == endSignature { return i }
            i -= 1
        }
        return nil
    }

    private static func readCentralDirectory(_ r: CVByteReader) throws -> [CVZipEntry] {
        guard let end = findEndRecord(r) else { throw CVZipError.notAZip }
        var total: Int = r.u16(end + 10)
        var directorySize: Int = r.u32(end + 12)
        var directoryOffset: Int = r.u32(end + 16)

        // ZIP64: the real values live in the ZIP64 end record, found through the locator just before.
        let needs64 = total == 0xFFFF || directorySize == 0xFFFFFFFF || directoryOffset == 0xFFFFFFFF
        if needs64, end >= 20, r.u32(end - 20) == zip64LocatorSignature {
            let record: Int = r.u64(end - 20 + 8)
            if record + 56 <= r.count, r.u32(record) == zip64EndSignature {
                total = r.u64(record + 32)
                directorySize = r.u64(record + 40)
                directoryOffset = r.u64(record + 48)
            }
        }
        guard total >= 0, directorySize >= 0, directoryOffset >= 0,
              directorySize <= r.count, directoryOffset <= r.count,
              directoryOffset + directorySize <= r.count else { throw CVZipError.truncated }

        var entries: [CVZipEntry] = []
        entries.reserveCapacity(min(total, 10_000))
        var p = directoryOffset
        for _ in 0..<total {
            guard p + 46 <= r.count else { throw CVZipError.truncated }
            guard r.u32(p) == centralSignature else { throw CVZipError.corrupt }
            let flags: Int = r.u16(p + 8)
            let method: Int = r.u16(p + 10)
            let crcValue: Int = r.u32(p + 16)
            var compressed: Int = r.u32(p + 20)
            var uncompressed: Int = r.u32(p + 24)
            let nameLength: Int = r.u16(p + 28)
            let extraLength: Int = r.u16(p + 30)
            let commentLength: Int = r.u16(p + 32)
            var localOffset: Int = r.u32(p + 42)
            let nameStart: Int = p + 46
            let extraStart: Int = nameStart + nameLength
            let next: Int = extraStart + extraLength + commentLength
            guard next <= r.count else { throw CVZipError.truncated }

            let nameData = r.bytes(nameStart, nameLength)
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1) ?? ""

            // ZIP64 extended information extra field (id 0x0001).
            var e = extraStart
            let extraEnd: Int = extraStart + extraLength
            while e + 4 <= extraEnd {
                let fieldID: Int = r.u16(e)
                let fieldSize: Int = r.u16(e + 2)
                if fieldID == 0x0001 {
                    var q: Int = e + 4
                    if uncompressed == 0xFFFFFFFF, q + 8 <= extraEnd { uncompressed = r.u64(q); q += 8 }
                    if compressed == 0xFFFFFFFF, q + 8 <= extraEnd { compressed = r.u64(q); q += 8 }
                    if localOffset == 0xFFFFFFFF, q + 8 <= extraEnd { localOffset = r.u64(q); q += 8 }
                }
                e += 4 + fieldSize
            }

            guard compressed >= 0, uncompressed >= 0, localOffset >= 0,
                  compressed <= r.count, localOffset <= r.count else { throw CVZipError.truncated }
            entries.append(CVZipEntry(name: name, method: method, flags: flags, crc32: UInt32(crcValue),
                                      compressedSize: compressed, uncompressedSize: uncompressed,
                                      localHeaderOffset: localOffset))
            p = next
        }
        return entries
    }
}

enum CVCRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            if c & 1 != 0 {
                c = 0xEDB88320 ^ (c >> 1)
            } else {
                c = c >> 1
            }
        }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        let t = table
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            for byte in buffer {
                let index = Int((crc ^ UInt32(byte)) & 0xFF)
                crc = t[index] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFFFFFF
    }
}

/// Writes "stored" (uncompressed) ZIP archives. Used for the sample chats and in tests.
enum CVZipWriter {
    static func storedArchive(_ files: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        for file in files {
            let nameData = Data(file.name.utf8)
            let crc = CVCRC32.checksum(file.data)
            let size = UInt32(file.data.count)
            let offset = UInt32(out.count)

            out.append(contentsOf: le32(UInt32(CVZipArchive.localSignature)))
            out.append(contentsOf: le16(20))          // version needed
            out.append(contentsOf: le16(0x0800))      // flags: UTF-8 names
            out.append(contentsOf: le16(0))           // method: stored
            out.append(contentsOf: le16(0))           // time
            out.append(contentsOf: le16(33))          // date: 1980-01-01
            out.append(contentsOf: le32(crc))
            out.append(contentsOf: le32(size))
            out.append(contentsOf: le32(size))
            out.append(contentsOf: le16(nameData.count))
            out.append(contentsOf: le16(0))           // extra length
            out.append(nameData)
            out.append(file.data)

            central.append(contentsOf: le32(UInt32(CVZipArchive.centralSignature)))
            central.append(contentsOf: le16(20))      // version made by
            central.append(contentsOf: le16(20))      // version needed
            central.append(contentsOf: le16(0x0800))
            central.append(contentsOf: le16(0))
            central.append(contentsOf: le16(0))
            central.append(contentsOf: le16(33))
            central.append(contentsOf: le32(crc))
            central.append(contentsOf: le32(size))
            central.append(contentsOf: le32(size))
            central.append(contentsOf: le16(nameData.count))
            central.append(contentsOf: le16(0))       // extra
            central.append(contentsOf: le16(0))       // comment
            central.append(contentsOf: le16(0))       // disk
            central.append(contentsOf: le16(0))       // internal attributes
            central.append(contentsOf: le32(0))       // external attributes
            central.append(contentsOf: le32(offset))
            central.append(nameData)
        }
        let directoryOffset = UInt32(out.count)
        let directorySize = UInt32(central.count)
        out.append(central)
        out.append(contentsOf: le32(UInt32(CVZipArchive.endSignature)))
        out.append(contentsOf: le16(0))
        out.append(contentsOf: le16(0))
        out.append(contentsOf: le16(files.count))
        out.append(contentsOf: le16(files.count))
        out.append(contentsOf: le32(directorySize))
        out.append(contentsOf: le32(directoryOffset))
        out.append(contentsOf: le16(0))
        return out
    }

    static func le16(_ value: Int) -> [UInt8] {
        let low = UInt8(value & 0xFF)
        let high = UInt8((value >> 8) & 0xFF)
        return [low, high]
    }

    static func le32(_ value: UInt32) -> [UInt8] {
        let b0 = UInt8(value & 0xFF)
        let b1 = UInt8((value >> 8) & 0xFF)
        let b2 = UInt8((value >> 16) & 0xFF)
        let b3 = UInt8((value >> 24) & 0xFF)
        return [b0, b1, b2, b3]
    }
}
