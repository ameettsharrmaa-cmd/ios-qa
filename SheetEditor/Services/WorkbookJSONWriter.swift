import Foundation

/// Writes a workbook as the same JSON that `JSONEncoder` makes of it (so `JSONDecoder` reads it back
/// unchanged), but streamed to the file in 1 MB chunks. Encoding a 1M-cell workbook in one go built the
/// encoder's whole value tree and then one big `Data` of it: over 1 GB at peak, enough to get the app killed.
///
/// Only the cells are written by hand. Everything else (ids, names, dates, widths) still comes from
/// `JSONEncoder`, encoded for each sheet with its cells left out and spliced around them.
enum WorkbookJSONWriter {
    enum WriteError: Error { case unexpectedLayout }

    private static let chunkSize = 1 << 20

    static func write(_ workbook: Workbook, encoder: JSONEncoder, to url: URL) throws {
        var skeleton = workbook
        skeleton.sheets = []
        let (bookHead, bookTail) = try split(try encoder.encode(skeleton), at: "\"sheets\":[]")

        let fm = FileManager.default
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path, contents: nil,
                            attributes: [.protectionKey: FileProtectionType.complete]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var moved = false
        defer { if !moved { try? fm.removeItem(at: temp) } }

        let handle = try FileHandle(forWritingTo: temp)
        do {
            var out = Output(handle: handle)
            var styles: [CellStyle: [UInt8]] = [:]
            out.append(bookHead)
            out.append("\"sheets\":[")
            for (i, sheet) in workbook.sheets.enumerated() {
                if i > 0 { out.append(",") }
                var bare = sheet
                bare.cells = [:]
                let (head, tail) = try split(try encoder.encode(bare), at: "\"cells\":[]")
                out.append(head)
                out.append("\"cells\":[")
                // Same layout JSONEncoder uses for a dictionary whose keys aren't strings:
                // [key, value, key, value, ...].
                var first = true
                for (ref, cell) in sheet.cells {
                    if !first { out.append(",") }
                    first = false
                    out.append("{\"row\":")
                    out.append(String(ref.row))
                    out.append(",\"col\":")
                    out.append(String(ref.col))
                    out.append("},{\"input\":")
                    out.appendJSONString(cell.input)
                    // Cell.encode(to:) leaves the default style out.
                    if !cell.style.isPlain {
                        out.append(",\"style\":")
                        if let json = styles[cell.style] {
                            out.append(json)
                        } else {
                            let json = [UInt8](try encoder.encode(cell.style))
                            styles[cell.style] = json
                            out.append(json)
                        }
                    }
                    if let cached = cell.cached {
                        out.append(",\"cached\":")
                        out.appendJSONString(cached)
                    }
                    if cell.stale { out.append(",\"stale\":true") }
                    out.append("}")
                    if out.buffer.count >= chunkSize { try out.flush() }
                }
                out.append("]")
                out.append(tail)
            }
            out.append("]")
            out.append(bookTail)
            try out.flush()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        // rename(2) replaces the old file atomically, like Data.write(options: .atomic).
        guard rename(temp.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        moved = true
    }

    /// Splits encoded JSON around `marker`, which must occur exactly once. It can't occur inside a JSON
    /// string, where every quote is escaped.
    private static func split(_ data: Data, at marker: String) throws -> ([UInt8], [UInt8]) {
        let bytes = [UInt8](data)
        let m = [UInt8](marker.utf8)
        var found: Int?
        var i = 0
        while i + m.count <= bytes.count {
            if bytes[i] == m[0], Array(bytes[i..<(i + m.count)]) == m {
                guard found == nil else { throw WriteError.unexpectedLayout }
                found = i
                i += m.count
            } else {
                i += 1
            }
        }
        guard let at = found else { throw WriteError.unexpectedLayout }
        return (Array(bytes[..<at]), Array(bytes[(at + m.count)...]))
    }

    private struct Output {
        let handle: FileHandle
        var buffer: [UInt8] = []

        init(handle: FileHandle) {
            self.handle = handle
            buffer.reserveCapacity(WorkbookJSONWriter.chunkSize + 64 * 1024)
        }

        mutating func append(_ s: String) { buffer.append(contentsOf: s.utf8) }
        mutating func append(_ bytes: [UInt8]) { buffer.append(contentsOf: bytes) }

        mutating func appendJSONString(_ s: String) {
            buffer.append(0x22)
            for b in s.utf8 {
                switch b {
                case 0x22: buffer.append(0x5C); buffer.append(0x22)
                case 0x5C: buffer.append(0x5C); buffer.append(0x5C)
                case 0x0A: buffer.append(0x5C); buffer.append(0x6E)
                case 0x0D: buffer.append(0x5C); buffer.append(0x72)
                case 0x09: buffer.append(0x5C); buffer.append(0x74)
                case 0..<0x20:
                    let hex = Array("0123456789abcdef".utf8)
                    buffer.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, hex[Int(b >> 4)], hex[Int(b & 0xF)]])
                default:
                    buffer.append(b)
                }
            }
            buffer.append(0x22)
        }

        mutating func flush() throws {
            guard !buffer.isEmpty else { return }
            try autoreleasepool { try handle.write(contentsOf: buffer) }
            buffer.removeAll(keepingCapacity: true)
        }
    }
}
