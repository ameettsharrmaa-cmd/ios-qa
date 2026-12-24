import Foundation
import Compression

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            for byte in buffer { c = table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFF_FFFF
    }
}

enum ZipError: Error, LocalizedError, Equatable {
    case notAZip
    case unsupported(String)
    case corrupt(String)
    case missingEntry(String)

    var errorDescription: String? {
        switch self {
        case .notAZip: return "This file isn't a valid .xlsx package."
        case .unsupported(let what): return "This file uses a ZIP feature that isn't supported (\(what))."
        case .corrupt(let what): return "The file is damaged (\(what))."
        case .missingEntry(let name): return "The file is missing \(name)."
        }
    }
}

struct ZipEntry: Equatable {
    let name: String
    let method: UInt16
    let crc: UInt32
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

/// Minimal ZIP reader: central directory, "stored" (0) and "deflate" (8) entries.
/// Deflate is decoded with the Compression framework's COMPRESSION_ZLIB, which is raw RFC 1951 DEFLATE.
struct ZipReader {
    private let bytes: [UInt8]
    private(set) var entries: [String: ZipEntry] = [:]
    private(set) var order: [String] = []

    init(data: Data) throws {
        bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw ZipError.notAZip }

        // End of central directory record: scan backwards past an optional comment.
        var eocd = -1
        let lowest = max(0, bytes.count - 22 - 65_535)
        var p = bytes.count - 22
        while p >= lowest {
            if bytes[p] == 0x50, bytes[p + 1] == 0x4B, bytes[p + 2] == 0x05, bytes[p + 3] == 0x06 { eocd = p; break }
            p -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }

        let count = Int(try u16(eocd + 10))
        let cdOffset = Int(try u32(eocd + 16))
        guard cdOffset != 0xFFFF_FFFF, count != 0xFFFF else { throw ZipError.unsupported("ZIP64") }

        var q = cdOffset
        for _ in 0..<count {
            guard try u32(q) == 0x0201_4B50 else { throw ZipError.corrupt("central directory") }
            let flags = try u16(q + 8)
            let method = try u16(q + 10)
            let crc = try u32(q + 16)
            let csize = Int(try u32(q + 20))
            let usize = Int(try u32(q + 24))
            let nameLen = Int(try u16(q + 28))
            let extraLen = Int(try u16(q + 30))
            let commentLen = Int(try u16(q + 32))
            let offset = Int(try u32(q + 42))
            guard q + 46 + nameLen <= bytes.count else { throw ZipError.corrupt("entry name") }
            let nameBytes = Array(bytes[(q + 46)..<(q + 46 + nameLen)])
            let name = (flags & 0x0800) != 0
                ? (String(bytes: nameBytes, encoding: .utf8) ?? "")
                : (String(bytes: nameBytes, encoding: .utf8) ?? String(bytes: nameBytes, encoding: .isoLatin1) ?? "")
            if (flags & 0x0001) != 0 { throw ZipError.unsupported("encryption") }
            entries[name] = ZipEntry(name: name, method: method, crc: crc, compressedSize: csize,
                                     uncompressedSize: usize, localHeaderOffset: offset)
            order.append(name)
            q += 46 + nameLen + extraLen + commentLen
        }
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    /// Finds an entry ignoring case and a leading slash (some writers differ).
    func entryName(matching name: String) -> String? {
        let wanted = name.hasPrefix("/") ? String(name.dropFirst()) : name
        if entries[wanted] != nil { return wanted }
        return order.first { $0.caseInsensitiveCompare(wanted) == .orderedSame }
    }

    func read(_ name: String) throws -> Data {
        guard let key = entryName(matching: name), let e = entries[key] else { throw ZipError.missingEntry(name) }
        let h = e.localHeaderOffset
        guard try u32(h) == 0x0403_4B50 else { throw ZipError.corrupt("local header") }
        let start = h + 30 + Int(try u16(h + 26)) + Int(try u16(h + 28))
        guard start + e.compressedSize <= bytes.count else { throw ZipError.corrupt("entry size") }
        let payload = bytes[start..<(start + e.compressedSize)]

        let data: Data
        switch e.method {
        case 0:
            data = Data(payload)
        case 8:
            data = try ZipReader.inflate(Array(payload), expectedSize: e.uncompressedSize)
        default:
            throw ZipError.unsupported("compression method \(e.method)")
        }
        guard CRC32.checksum(data) == e.crc else { throw ZipError.corrupt("checksum of \(name)") }
        return data
    }

    static func inflate(_ source: [UInt8], expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        guard !source.isEmpty else { throw ZipError.corrupt("empty deflate stream") }
        // The size comes from the file. Deflate can't shrink data more than about 1,032 times, so a bigger
        // claim is damage, and more than 1 GB would only get the app closed.
        guard expectedSize <= source.count * 1_032 + 1_024, expectedSize <= 1 << 30 else {
            throw ZipError.corrupt("entry size")
        }
        // One spare byte lets us notice a stream that is longer than its header claims.
        var destination = [UInt8](repeating: 0, count: expectedSize + 1)
        let written = source.withUnsafeBufferPointer { src -> Int in
            destination.withUnsafeMutableBufferPointer { dst -> Int in
                guard let s = src.baseAddress, let d = dst.baseAddress else { return 0 }
                return compression_decode_buffer(d, dst.count, s, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { throw ZipError.corrupt("deflate stream") }
        return Data(destination[0..<written])
    }

    private func u16(_ at: Int) throws -> UInt16 {
        guard at >= 0, at + 2 <= bytes.count else { throw ZipError.corrupt("truncated") }
        let lo = UInt16(bytes[at])
        let hi = UInt16(bytes[at + 1])
        return lo | (hi << 8)
    }

    private func u32(_ at: Int) throws -> UInt32 {
        guard at >= 0, at + 4 <= bytes.count else { throw ZipError.corrupt("truncated") }
        let b0 = UInt32(bytes[at])
        let b1 = UInt32(bytes[at + 1]) << 8
        let b2 = UInt32(bytes[at + 2]) << 16
        let b3 = UInt32(bytes[at + 3]) << 24
        return b0 | b1 | b2 | b3
    }
}

/// Minimal ZIP writer. Entries are "stored" (no compression) with a CRC-32 by default,
/// which every spreadsheet app accepts; `deflate: true` is available for callers that want it.
struct ZipWriter {
    private var body = Data()
    private var central = Data()
    private var count = 0
    private let dosTime: UInt16
    private let dosDate: UInt16

    init(date: Date = Date()) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year: Int = max(1980, min(2107, c.year ?? 1980))
        let month: Int = c.month ?? 1
        let day: Int = c.day ?? 1
        let hour: Int = c.hour ?? 0
        let minute: Int = c.minute ?? 0
        let second: Int = c.second ?? 0
        let t: Int = (hour << 11) | (minute << 5) | (second / 2)
        let d: Int = ((year - 1980) << 9) | (month << 5) | day
        dosTime = UInt16(truncatingIfNeeded: t)
        dosDate = UInt16(truncatingIfNeeded: d)
    }

    mutating func add(_ name: String, data: Data, deflate: Bool = false) {
        let nameBytes = Array(name.utf8)
        let crc = CRC32.checksum(data)
        var method: UInt16 = 0
        var payload = data
        if deflate, let packed = ZipWriter.deflate(data), packed.count < data.count {
            method = 8
            payload = packed
        }
        let offset = UInt32(body.count)

        var local = Data()
        local.le32(0x0403_4B50)
        local.le16(20)          // version needed
        local.le16(0x0800)      // UTF-8 names
        local.le16(method)
        local.le16(dosTime)
        local.le16(dosDate)
        local.le32(crc)
        local.le32(UInt32(payload.count))
        local.le32(UInt32(data.count))
        local.le16(UInt16(nameBytes.count))
        local.le16(0)           // extra length
        local.append(contentsOf: nameBytes)
        body.append(local)
        body.append(payload)

        central.le32(0x0201_4B50)
        central.le16(20)        // version made by
        central.le16(20)        // version needed
        central.le16(0x0800)
        central.le16(method)
        central.le16(dosTime)
        central.le16(dosDate)
        central.le32(crc)
        central.le32(UInt32(payload.count))
        central.le32(UInt32(data.count))
        central.le16(UInt16(nameBytes.count))
        central.le16(0)         // extra
        central.le16(0)         // comment
        central.le16(0)         // disk
        central.le16(0)         // internal attributes
        central.le32(0)         // external attributes
        central.le32(offset)
        central.append(contentsOf: nameBytes)
        count += 1
    }

    func finish() -> Data {
        var out = body
        let cdOffset = UInt32(out.count)
        out.append(central)
        out.le32(0x0605_4B50)
        out.le16(0)
        out.le16(0)
        out.le16(UInt16(count))
        out.le16(UInt16(count))
        out.le32(UInt32(central.count))
        out.le32(cdOffset)
        out.le16(0)
        return out
    }

    static func deflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let source = [UInt8](data)
        var destination = [UInt8](repeating: 0, count: source.count + 1024)
        let written = source.withUnsafeBufferPointer { src -> Int in
            destination.withUnsafeMutableBufferPointer { dst -> Int in
                guard let s = src.baseAddress, let d = dst.baseAddress else { return 0 }
                return compression_encode_buffer(d, dst.count, s, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return Data(destination[0..<written])
    }
}

extension Data {
    mutating func le16(_ v: UInt16) {
        let b0 = UInt8(truncatingIfNeeded: v)
        let b1 = UInt8(truncatingIfNeeded: v >> 8)
        append(contentsOf: [b0, b1])
    }

    mutating func le32(_ v: UInt32) {
        let b0 = UInt8(truncatingIfNeeded: v)
        let b1 = UInt8(truncatingIfNeeded: v >> 8)
        let b2 = UInt8(truncatingIfNeeded: v >> 16)
        let b3 = UInt8(truncatingIfNeeded: v >> 24)
        append(contentsOf: [b0, b1, b2, b3])
    }
}
