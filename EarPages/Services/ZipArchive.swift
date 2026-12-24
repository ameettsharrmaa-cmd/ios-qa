import Foundation
import Compression

enum EPZipError: Error, Equatable {
    case notAZip
    case truncated
    case encrypted
    case unsupportedMethod(Int)
    case tooLarge
    case corrupt
}

struct EPZipEntry: Equatable {
    let name: String
    let method: Int
    let flags: Int
    let crc32: UInt32
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

/// Little-endian reads. Callers check bounds first. Each step is a typed statement to keep the type checker fast.
struct EPByteReader {
    let data: Data

    var count: Int { data.count }

    func u8(_ offset: Int) -> Int {
        let index: Int = data.startIndex + offset
        return Int(data[index])
    }

    func u16(_ offset: Int) -> Int {
        let b0: Int = u8(offset)
        let b1: Int = u8(offset + 1)
        return b0 | (b1 << 8)
    }

    func u32(_ offset: Int) -> Int {
        let low: Int = u16(offset)
        let high: Int = u16(offset + 2)
        return low | (high << 16)
    }

    func u64(_ offset: Int) -> Int {
        let low: Int = u32(offset)
        let high: Int = u32(offset + 4)
        return low | (high << 32)
    }

    func bytes(_ offset: Int, _ length: Int) -> Data {
        let start: Int = data.startIndex + offset
        let end: Int = start + length
        return data.subdata(in: start..<end)
    }
}

/// A small read-only ZIP reader for EPUB files. The archive is memory-mapped and entries are unpacked one at a time,
/// only ever into memory: entry names are never used as file paths on disk.
final class EPZipArchive {
    static let localSignature = 0x04034b50
    static let centralSignature = 0x02014b50
    static let endSignature = 0x06054b50
    static let zip64EndSignature = 0x06064b50
    static let zip64LocatorSignature = 0x07064b50
    /// One chapter or cover picture never needs more than this; refuses hostile "zip bombs".
    static let maxEntrySize = 80_000_000

    private let reader: EPByteReader
    let entries: [EPZipEntry]
    private let byName: [String: Int]
    private let byLowerName: [String: Int]

    convenience init(url: URL) throws {
        try self.init(data: try Data(contentsOf: url, options: [.alwaysMapped]))
    }

    init(data: Data) throws {
        let r = EPByteReader(data: data)
        reader = r
        let list = try EPZipArchive.readCentralDirectory(r)
        entries = list
        var names: [String: Int] = [:]
        var lower: [String: Int] = [:]
        for (i, entry) in list.enumerated() {
            if names[entry.name] == nil { names[entry.name] = i }
            let key = entry.name.lowercased()
            if lower[key] == nil { lower[key] = i }
        }
        byName = names
        byLowerName = lower
    }

    func entry(named name: String) -> EPZipEntry? {
        if let i = byName[name] { return entries[i] }
        if let i = byLowerName[name.lowercased()] { return entries[i] }
        return nil
    }

    func data(named name: String) throws -> Data? {
        guard let entry = self.entry(named: name) else { return nil }
        return try extract(entry)
    }

    func extract(_ entry: EPZipEntry) throws -> Data {
        if entry.flags & 1 != 0 { throw EPZipError.encrypted }
        guard entry.uncompressedSize <= Self.maxEntrySize else { throw EPZipError.tooLarge }
        let offset = entry.localHeaderOffset
        guard offset + 30 <= reader.count else { throw EPZipError.truncated }
        guard reader.u32(offset) == Self.localSignature else { throw EPZipError.corrupt }
        let nameLength: Int = reader.u16(offset + 26)
        let extraLength: Int = reader.u16(offset + 28)
        let dataStart: Int = offset + 30 + nameLength + extraLength
        let dataEnd: Int = dataStart + entry.compressedSize
        guard dataEnd <= reader.count else { throw EPZipError.truncated }
        let raw = reader.bytes(dataStart, entry.compressedSize)

        let output: Data
        switch entry.method {
        case 0: output = raw
        case 8: output = try Self.inflate(raw, expectedSize: entry.uncompressedSize)
        default: throw EPZipError.unsupportedMethod(entry.method)
        }
        guard output.count == entry.uncompressedSize, EPCRC32.checksum(output) == entry.crc32 else {
            throw EPZipError.corrupt
        }
        return output
    }

    /// COMPRESSION_ZLIB is raw RFC 1951 deflate, which is what ZIP uses.
    static func inflate(_ source: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        guard !source.isEmpty else { throw EPZipError.corrupt }
        var output = Data(count: expectedSize)
        let sourceCount = source.count
        let written: Int = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            source.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let dstBase = dst.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dstBase, expectedSize, srcBase, sourceCount, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { throw EPZipError.corrupt }
        return output
    }

    // MARK: - Central directory

    private static func findEndRecord(_ r: EPByteReader) -> Int? {
        guard r.count >= 22 else { return nil }
        let lastStart: Int = r.count - 22
        let floor: Int = max(0, lastStart - 65535)
        var i = lastStart
        while i >= floor {
            if r.u32(i) == endSignature { return i }
            i -= 1
        }
        return nil
    }

    private static func readCentralDirectory(_ r: EPByteReader) throws -> [EPZipEntry] {
        guard let end = findEndRecord(r) else { throw EPZipError.notAZip }
        var total: Int = r.u16(end + 10)
        var directorySize: Int = r.u32(end + 12)
        var directoryOffset: Int = r.u32(end + 16)

        let needs64 = total == 0xFFFF || directorySize == 0xFFFFFFFF || directoryOffset == 0xFFFFFFFF
        if needs64, end >= 20, r.u32(end - 20) == zip64LocatorSignature {
            let record: Int = r.u64(end - 12)
            // Compared this way round so a hostile offset near Int.max can't overflow.
            if record >= 0, record <= r.count - 56, r.u32(record) == zip64EndSignature {
                total = r.u64(record + 32)
                directorySize = r.u64(record + 40)
                directoryOffset = r.u64(record + 48)
            }
        }
        guard total >= 0, directorySize >= 0, directoryOffset >= 0,
              directorySize <= r.count, directoryOffset <= r.count,
              directoryOffset + directorySize <= r.count else { throw EPZipError.truncated }

        var entries: [EPZipEntry] = []
        entries.reserveCapacity(min(total, 10_000))
        var p = directoryOffset
        for _ in 0..<total {
            guard p + 46 <= r.count else { throw EPZipError.truncated }
            guard r.u32(p) == centralSignature else { throw EPZipError.corrupt }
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
            guard next <= r.count else { throw EPZipError.truncated }

            let nameData = r.bytes(nameStart, nameLength)
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1) ?? ""

            // ZIP64 extended information (id 0x0001).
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
                  compressed <= r.count, localOffset <= r.count else { throw EPZipError.truncated }
            entries.append(EPZipEntry(name: name, method: method, flags: flags, crc32: UInt32(crcValue),
                                      compressedSize: compressed, uncompressedSize: uncompressed,
                                      localHeaderOffset: localOffset))
            p = next
        }
        return entries
    }
}

enum EPCRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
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
