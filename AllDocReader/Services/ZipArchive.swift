import Foundation
import Compression

/// CRC-32 (IEEE 802.3, reflected polynomial 0xEDB88320), as used by ZIP.
enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        checksum([UInt8](data))
    }

    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes {
            c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8)
        }
        return c ^ 0xFFFF_FFFF
    }
}

enum ZipError: Error, Equatable {
    case notAZip
    case truncated
    case zip64Unsupported
    case corrupt(String)
}

struct ZipEntry: Equatable {
    let name: String
    let data: Data
}

/// Minimal ZIP reader: central directory walk, "stored" (0) and "deflate" (8) methods.
/// Deflate data is raw RFC 1951, which is exactly what Compression's COMPRESSION_ZLIB decodes.
enum ZipReader {
    static func entries(_ data: Data) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for e in try read(data) { out[e.name] = e.data }
        return out
    }

    static func read(_ data: Data) throws -> [ZipEntry] {
        let b = [UInt8](data)
        guard b.count >= 22 else { throw ZipError.notAZip }

        // End of central directory record: scan backwards (it may be followed by a comment).
        var eocd = -1
        var i = b.count - 22
        let lowest = max(0, b.count - 22 - 65_535)
        while i >= lowest {
            if b[i] == 0x50 && b[i + 1] == 0x4B && b[i + 2] == 0x05 && b[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }

        let count = Int(u16(b, eocd + 10))
        let cdOffset = Int(u32(b, eocd + 16))
        if count == 0xFFFF || cdOffset == 0xFFFF_FFFF { throw ZipError.zip64Unsupported }
        guard cdOffset <= b.count else { throw ZipError.truncated }

        var entries: [ZipEntry] = []
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(b, p) == 0x0201_4B50 else { throw ZipError.corrupt("central directory") }
            let method = u16(b, p + 10)
            let compressedSize = Int(u32(b, p + 20))
            let size = Int(u32(b, p + 24))
            let nameLength = Int(u16(b, p + 28))
            let extraLength = Int(u16(b, p + 30))
            let commentLength = Int(u16(b, p + 32))
            let localOffset = Int(u32(b, p + 42))
            guard p + 46 + nameLength <= b.count else { throw ZipError.truncated }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            p += 46 + nameLength + extraLength + commentLength

            if name.hasSuffix("/") { continue } // directory
            guard localOffset + 30 <= b.count, u32(b, localOffset) == 0x0403_4B50 else {
                throw ZipError.corrupt("local header")
            }
            let start = localOffset + 30 + Int(u16(b, localOffset + 26)) + Int(u16(b, localOffset + 28))
            guard start + compressedSize <= b.count else { throw ZipError.truncated }
            // Slice, don't copy: the old Array(...) + Data(...) pair held every entry twice (big photos, 10 MB XML).
            let raw = b[start..<(start + compressedSize)]

            switch method {
            case 0:
                entries.append(ZipEntry(name: name, data: Data(raw)))
            case 8:
                entries.append(ZipEntry(name: name, data: try inflateData(raw, expectedSize: size)))
            default:
                continue // unsupported method: skip the entry rather than failing the whole archive
            }
        }
        return entries
    }

    static func inflate(_ src: [UInt8], expectedSize: Int) throws -> [UInt8] {
        try [UInt8](inflateData(src[...], expectedSize: expectedSize))
    }

    /// Inflates straight into the Data that is kept (no second full-size copy of the output).
    static func inflateData(_ src: ArraySlice<UInt8>, expectedSize: Int) throws -> Data {
        if expectedSize == 0 || src.isEmpty { return Data() }
        var capacity = max(expectedSize, 64)
        for _ in 0..<8 {
            var dst = Data(count: capacity)
            let written = dst.withUnsafeMutableBytes { (d: UnsafeMutableRawBufferPointer) -> Int in
                src.withUnsafeBufferPointer { (s: UnsafeBufferPointer<UInt8>) -> Int in
                    guard let db = d.bindMemory(to: UInt8.self).baseAddress, let sb = s.baseAddress else { return 0 }
                    return compression_decode_buffer(db, d.count, sb, s.count, nil, COMPRESSION_ZLIB)
                }
            }
            if written == 0 { throw ZipError.corrupt("deflate stream") }
            if written < capacity || written == expectedSize {
                if written < capacity { dst.count = written }
                return dst
            }
            capacity *= 4 // header lied about the size: grow and retry
        }
        throw ZipError.corrupt("deflate size")
    }

    private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }
}

/// Minimal ZIP writer. The app writes .docx with the "stored" method (CRC-32, no compression);
/// `.deflated` exists so tests can build archives the way Word does.
struct ZipWriter {
    enum Method { case stored, deflated }

    private var body: [UInt8] = []
    private var central: [UInt8] = []
    private var count = 0
    private let dosTime: UInt16
    private let dosDate: UInt16

    init(date: Date = Date()) {
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone.current, from: date)
        let year: Int = max(1980, min(2107, c.year ?? 1980))
        let hour: Int = c.hour ?? 0, minute: Int = c.minute ?? 0, second: Int = c.second ?? 0
        let month: Int = c.month ?? 1, dayOfMonth: Int = c.day ?? 1
        let time: Int = (hour << 11) | (minute << 5) | (second / 2)
        let day: Int = ((year - 1980) << 9) | (month << 5) | dayOfMonth
        dosTime = UInt16(truncatingIfNeeded: time)
        dosDate = UInt16(truncatingIfNeeded: day)
    }

    var entryCount: Int { count }

    mutating func add(_ name: String, _ data: Data, method: Method = .stored) {
        let bytes = [UInt8](data)
        let crc = CRC32.checksum(bytes)
        var payload = bytes
        var methodCode: UInt16 = 0
        if method == .deflated, let packed = Self.deflate(bytes), packed.count < bytes.count {
            payload = packed
            methodCode = 8
        }
        let nameBytes = Array(name.utf8)
        let offset = UInt32(body.count)

        var local: [UInt8] = []
        local.le32(0x0403_4B50)
        local.le16(20)            // version needed
        local.le16(0x0800)        // flags: UTF-8 names
        local.le16(methodCode)
        local.le16(dosTime)
        local.le16(dosDate)
        local.le32(crc)
        local.le32(UInt32(payload.count))
        local.le32(UInt32(bytes.count))
        local.le16(UInt16(nameBytes.count))
        local.le16(0)             // extra length
        body += local
        body += nameBytes
        body += payload

        var entry: [UInt8] = []
        entry.le32(0x0201_4B50)
        entry.le16(20)            // version made by
        entry.le16(20)            // version needed
        entry.le16(0x0800)
        entry.le16(methodCode)
        entry.le16(dosTime)
        entry.le16(dosDate)
        entry.le32(crc)
        entry.le32(UInt32(payload.count))
        entry.le32(UInt32(bytes.count))
        entry.le16(UInt16(nameBytes.count))
        entry.le16(0)             // extra
        entry.le16(0)             // comment
        entry.le16(0)             // disk number
        entry.le16(0)             // internal attributes
        entry.le32(0)             // external attributes
        entry.le32(offset)
        central += entry
        central += nameBytes
        count += 1
    }

    func finish() -> Data {
        var end: [UInt8] = []
        end.le32(0x0605_4B50)
        end.le16(0)
        end.le16(0)
        end.le16(UInt16(count))
        end.le16(UInt16(count))
        end.le32(UInt32(central.count))
        end.le32(UInt32(body.count))
        end.le16(0)
        // One buffer: `Data(body + central + end)` built a temporary array first (3x the archive at peak).
        var out = Data(capacity: body.count + central.count + end.count)
        out.append(contentsOf: body)
        out.append(contentsOf: central)
        out.append(contentsOf: end)
        return out
    }

    static func deflate(_ src: [UInt8]) -> [UInt8]? {
        guard !src.isEmpty else { return nil }
        var dst = [UInt8](repeating: 0, count: src.count + 1024)
        let n = dst.withUnsafeMutableBufferPointer { d -> Int in
            src.withUnsafeBufferPointer { s -> Int in
                guard let db = d.baseAddress, let sb = s.baseAddress else { return 0 }
                return compression_encode_buffer(db, d.count, sb, s.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n > 0 ? Array(dst[0..<n]) : nil
    }
}

private extension Array where Element == UInt8 {
    mutating func le16(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8(v >> 8))
    }

    mutating func le32(_ v: UInt32) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8(v >> 24))
    }
}
