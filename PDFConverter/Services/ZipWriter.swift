import Foundation

/// IEEE 802.3 CRC-32 (the checksum ZIP uses). Pure, tested.
enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in data {
            c = table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8)
        }
        return c ^ 0xFFFF_FFFF
    }
}

/// Minimal ZIP archive writer using the "stored" method (no compression).
/// Enough for Office Open XML packages such as .docx. Pure, tested.
struct ZipWriter {
    private struct Entry {
        let name: Data
        let crc: UInt32
        let size: UInt32
        let offset: UInt32
    }

    private var entries: [Entry] = []
    private var body = Data()
    let dosTime: UInt16
    let dosDate: UInt16

    init(date: Date = Date()) {
        let stamp = ZipWriter.dosDateTime(date)
        dosTime = stamp.time
        dosDate = stamp.date
    }

    var count: Int { entries.count }

    /// MS-DOS time/date fields (local time is not needed by readers; UTC keeps output deterministic).
    static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year: Int = max(1980, min(2107, c.year ?? 1980))
        let hour: Int = c.hour ?? 0
        let minute: Int = c.minute ?? 0
        let second: Int = c.second ?? 0
        let month: Int = c.month ?? 1
        let dayOfMonth: Int = c.day ?? 1
        let timeBits: Int = (hour << 11) | (minute << 5) | (second / 2)
        let dateBits: Int = ((year - 1980) << 9) | (month << 5) | dayOfMonth
        let time = UInt16(truncatingIfNeeded: timeBits)
        let day = UInt16(truncatingIfNeeded: dateBits)
        return (time, day)
    }

    mutating func add(_ path: String, data: Data) {
        let name = Data(path.utf8)
        let crc = CRC32.checksum(data)
        let offset = UInt32(body.count)

        body.appendLE32(0x0403_4B50)       // local file header signature
        body.appendLE16(20)                // version needed to extract (2.0)
        body.appendLE16(0x0800)            // flags: UTF-8 file names
        body.appendLE16(0)                 // method: stored
        body.appendLE16(dosTime)
        body.appendLE16(dosDate)
        body.appendLE32(crc)
        body.appendLE32(UInt32(data.count)) // compressed size
        body.appendLE32(UInt32(data.count)) // uncompressed size
        body.appendLE16(UInt16(name.count))
        body.appendLE16(0)                 // extra field length
        body.append(name)
        body.append(data)

        entries.append(Entry(name: name, crc: crc, size: UInt32(data.count), offset: offset))
    }

    mutating func add(_ path: String, text: String) {
        add(path, data: Data(text.utf8))
    }

    /// The complete archive: local entries, central directory and end-of-central-directory record.
    func finalize() -> Data {
        var out = body
        let centralStart = UInt32(out.count)
        for e in entries {
            out.appendLE32(0x0201_4B50)    // central directory signature
            out.appendLE16(20)             // version made by
            out.appendLE16(20)             // version needed
            out.appendLE16(0x0800)
            out.appendLE16(0)
            out.appendLE16(dosTime)
            out.appendLE16(dosDate)
            out.appendLE32(e.crc)
            out.appendLE32(e.size)
            out.appendLE32(e.size)
            out.appendLE16(UInt16(e.name.count))
            out.appendLE16(0)              // extra
            out.appendLE16(0)              // comment
            out.appendLE16(0)              // disk number start
            out.appendLE16(0)              // internal attributes
            out.appendLE32(0)              // external attributes
            out.appendLE32(e.offset)
            out.append(e.name)
        }
        let centralSize = UInt32(out.count) - centralStart
        out.appendLE32(0x0605_4B50)        // end of central directory signature
        out.appendLE16(0)                  // this disk
        out.appendLE16(0)                  // disk with central directory
        out.appendLE16(UInt16(entries.count))
        out.appendLE16(UInt16(entries.count))
        out.appendLE32(centralSize)
        out.appendLE32(centralStart)
        out.appendLE16(0)                  // comment length
        return out
    }
}

extension Data {
    mutating func appendLE16(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
    }

    mutating func appendLE32(_ v: UInt32) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 24) & 0xFF))
    }
}
