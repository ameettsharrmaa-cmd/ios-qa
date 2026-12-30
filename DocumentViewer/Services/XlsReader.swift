import Foundation

/// Reads the cells of an old Excel file (.xls, Excel 97 to 2003) for the grid on screen.
/// A file with a password, or older than Excel 97, gives no sheets.
enum XlsReader {
    static func isOldOffice(_ data: Data) -> Bool {
        data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
    }

    static func read(_ data: Data) -> [SheetGrid] {
        guard isOldOffice(data), let file = OldOfficeFile(data), let book = file.stream("Workbook") else { return [] }
        return Workbook(Bytes(book)).sheets()
    }
}

/// Little-endian numbers from a list of bytes; what lies outside is 0.
private struct Bytes {
    let all: [UInt8]
    init(_ all: [UInt8]) { self.all = all }
    var count: Int { all.count }

    func u8(_ at: Int) -> Int { at >= 0 && at < all.count ? Int(all[at]) : 0 }
    func u16(_ at: Int) -> Int { u8(at) | u8(at + 1) << 8 }
    func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }

    func double(_ at: Int) -> Double {
        let low = UInt64(u32(at))
        let high = UInt64(u32(at + 4))
        return Double(bitPattern: high << 32 | low)
    }

    func slice(_ from: Int, _ length: Int) -> [UInt8] {
        let start: Int = min(max(from, 0), all.count)
        let end: Int = min(start + max(length, 0), all.count)
        return Array(all[start..<end])
    }

    /// Text of Excel: one byte for a letter, or two when `wide`.
    static func text(_ bytes: [UInt8], wide: Bool) -> String {
        var units: [UInt16] = []
        if wide {
            var at = 0
            while at + 1 < bytes.count {
                units.append(UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8)
                at += 2
            }
        } else {
            units = bytes.map { UInt16($0) }
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// A text with its length in one or two bytes before it.
    func text(_ at: Int, lengthBytes: Int) -> String {
        let length: Int = lengthBytes == 1 ? u8(at) : u16(at)
        let wide: Bool = u8(at + lengthBytes) & 1 == 1
        return Bytes.text(slice(at + lengthBytes + 1, wide ? length * 2 : length), wide: wide)
    }
}

/// The small file system inside every old Office file.
private struct OldOfficeFile {
    private struct Entry {
        let name: String
        let isStream: Bool
        let start: Int
        let size: Int
    }

    private static let last = 0xFFFF_FFFA
    private let file: Bytes
    private let sector: Int
    private let smallSector: Int
    private let smallLimit: Int
    private var next: [Int] = []
    private var smallNext: [Int] = []
    private var small: [UInt8] = []
    private var entries: [Entry] = []

    init?(_ data: Data) {
        file = Bytes([UInt8](data))
        let shift: Int = file.u16(30)
        let smallShift: Int = file.u16(32)
        guard shift == 9 || shift == 12, smallShift == 6 else { return nil }
        sector = 1 << shift
        smallSector = 1 << smallShift
        smallLimit = file.u32(56)

        let most: Int = file.count / sector + 1
        var tables: [Int] = (0..<109).map { file.u32(76 + $0 * 4) }
        var more: Int = file.u32(68)
        var seen = 0
        while more < OldOfficeFile.last && seen < most {
            let at: Int = (more + 1) * sector
            for index in 0..<(sector / 4 - 1) { tables.append(file.u32(at + index * 4)) }
            more = file.u32(at + sector - 4)
            seen += 1
        }
        for table in tables where table < most {
            let at: Int = (table + 1) * sector
            for index in 0..<(sector / 4) { next.append(file.u32(at + index * 4)) }
        }
        let folder = Bytes(chain(file.u32(48)))
        for at in stride(from: 0, to: folder.count, by: 128) {
            let kind: Int = folder.u8(at + 66)
            let nameLength: Int = min(max(folder.u16(at + 64) - 2, 0), 62)
            let entry = Entry(name: Bytes.text(folder.slice(at, nameLength), wide: true), isStream: kind == 2,
                              start: folder.u32(at + 116), size: folder.u32(at + 120))
            if kind == 5 { small = chain(entry.start) }
            entries.append(entry)
        }
        let table = Bytes(chain(file.u32(60)))
        smallNext = (0..<(table.count / 4)).map { table.u32($0 * 4) }
    }

    func stream(_ name: String) -> [UInt8]? {
        guard let entry = entries.first(where: { $0.isStream && $0.name.lowercased() == name.lowercased() }) else { return nil }
        if entry.size >= smallLimit { return Array(chain(entry.start).prefix(entry.size)) }
        var out: [UInt8] = []
        var at: Int = entry.start
        let source = Bytes(small)
        var steps = 0
        while at < smallNext.count && out.count < entry.size && steps < smallNext.count {
            steps += 1
            out += source.slice(at * smallSector, smallSector)
            at = smallNext[at]
        }
        return Array(out.prefix(entry.size))
    }

    /// All bytes of a chain of sectors. In a damaged file a chain can run in a circle: it ends after as many steps as there are sectors.
    private func chain(_ start: Int) -> [UInt8] {
        var out: [UInt8] = []
        var at: Int = start
        var steps = 0
        while at < next.count && steps < next.count {
            steps += 1
            out += file.slice((at + 1) * sector, sector)
            at = next[at]
        }
        return out
    }
}

private struct Workbook {
    private let book: Bytes
    private var shared: [String] = []
    private var formats: [Int: String] = [:]
    private var styles: [Int] = []
    private var date1904 = false
    private var places: [(name: String, start: Int)] = []
    private var isReadable = true

    init(_ book: Bytes) {
        self.book = book
        readHead()
    }

    func sheets() -> [SheetGrid] {
        isReadable ? places.map { sheet(name: $0.name, start: $0.start) } : []
    }

    private mutating func readHead() {
        guard book.u16(0) == 0x809, book.u16(4) == 0x600 else { isReadable = false; return }
        var at = 0
        while at + 4 <= book.count {
            let kind: Int = book.u16(at)
            let length: Int = book.u16(at + 2)
            let body: Int = at + 4
            at = body + length
            switch kind {
            case 0x0A: return
            case 0x2F: isReadable = false; return
            case 0x22: date1904 = book.u16(body) == 1
            case 0x41E: formats[book.u16(body)] = book.text(body + 2, lengthBytes: 2)
            case 0xE0: styles.append(book.u16(body + 2))
            case 0x85:
                // Hidden sheets stay hidden; charts and macros have no cells.
                if book.u8(body + 4) & 3 == 0 && book.u8(body + 5) == 0 {
                    places.append((name: book.text(body + 6, lengthBytes: 1), start: book.u32(body)))
                }
            case 0xFC:
                var parts: [[UInt8]] = [book.slice(body, length)]
                while book.u16(at) == 0x3C {
                    let size: Int = book.u16(at + 2)
                    parts.append(book.slice(at + 4, size))
                    at += 4 + size
                }
                var texts = SharedTexts(parts)
                shared = texts.read()
            default: break
            }
        }
    }

    private func sheet(name: String, start: Int) -> SheetGrid {
        var cells: [Int: [Int: GridCell]] = [:]
        var isCut = false
        func put(_ row: Int, _ column: Int, _ cell: GridCell) {
            if cell.text.isEmpty { return }
            if column >= SheetGridReader.maxColumns { isCut = true; return }
            cells[row, default: [:]][column] = cell
        }
        var at: Int = start
        var depth = 0
        var waiting: (row: Int, column: Int)?
        while at + 4 <= book.count {
            let kind: Int = book.u16(at)
            let length: Int = book.u16(at + 2)
            let body: Int = at + 4
            at = body + length
            // A chart in the sheet is a part with its own start and end.
            if kind == 0x809 { depth += 1; continue }
            if kind == 0x0A { depth -= 1; if depth <= 0 { break }; continue }
            if depth != 1 { continue }
            let row: Int = book.u16(body)
            let column: Int = book.u16(body + 2)
            let style: Int = book.u16(body + 4)
            switch kind {
            case 0xFD:
                let index: Int = book.u32(body + 6)
                if index < shared.count { put(row, column, GridCell(text: shared[index])) }
            case 0x204: put(row, column, GridCell(text: book.text(body + 6, lengthBytes: 2)))
            case 0x203: put(row, column, number(book.double(body + 6), style: style))
            case 0x27E: put(row, column, number(short(book.u32(body + 6)), style: style))
            case 0xBD:
                for index in 0..<max((length - 6) / 6, 0) {
                    let place: Int = body + 4 + index * 6
                    put(row, column + index, number(short(book.u32(place + 2)), style: book.u16(place)))
                }
            case 0x205: put(row, column, logic(book.u8(body + 6), isError: book.u8(body + 7) == 1))
            case 0x06:
                waiting = nil
                if book.u16(body + 12) != 0xFFFF { put(row, column, number(book.double(body + 6), style: style)); break }
                switch book.u8(body + 6) {
                case 0: waiting = (row: row, column: column)
                case 1: put(row, column, logic(book.u8(body + 8), isError: false))
                case 2: put(row, column, logic(book.u8(body + 8), isError: true))
                default: break
                }
            case 0x207:
                if let place = waiting { put(place.row, place.column, GridCell(text: book.text(body, lengthBytes: 2))) }
                waiting = nil
            default: break
            }
        }
        let rows = cells.keys.sorted().map { SheetGrid.Row(number: $0 + 1, cells: cells[$0] ?? [:]) }
        return SheetGridReader.grid(name: name, filled: rows, isCut: isCut)
    }

    private func number(_ value: Double, style: Int) -> GridCell {
        let id: Int = style < styles.count ? styles[style] : 0
        let code: String? = formats[id]
        var shown: Double = value
        if date1904, CellNumberFormat.isDate(code ?? CellNumberFormat.builtIn[id] ?? "General") { shown += 1462 }
        return GridCell(text: CellNumberFormat.format(shown, formatID: id, code: code), isNumber: true)
    }

    /// A number packed in four bytes: a whole number or the upper half of a double, perhaps in hundredths.
    private func short(_ raw: Int) -> Double {
        let value: Double
        if raw & 2 == 2 {
            value = Double(Int32(truncatingIfNeeded: raw) >> 2)
        } else {
            value = Double(bitPattern: UInt64(raw & 0xFFFF_FFFC) << 32)
        }
        return raw & 1 == 1 ? value / 100 : value
    }

    private func logic(_ value: Int, isError: Bool) -> GridCell {
        if !isError { return GridCell(text: value == 0 ? "FALSE" : "TRUE") }
        let names: [Int: String] = [0x00: "#NULL!", 0x07: "#DIV/0!", 0x0F: "#VALUE!", 0x17: "#REF!", 0x1D: "#NAME?", 0x24: "#NUM!", 0x2A: "#N/A"]
        return GridCell(text: names[value] ?? "#ERROR")
    }
}

/// The list of all texts of the file. It is cut into parts of 8 KB, also in the middle of a text.
private struct SharedTexts {
    private let parts: [Bytes]
    private var part = 0
    private var at = 0

    init(_ parts: [[UInt8]]) { self.parts = parts.map { Bytes($0) } }

    private var isAtEnd: Bool { part >= parts.count }

    mutating func read() -> [String] {
        guard let first = parts.first else { return [] }
        let count: Int = first.u32(4)
        at = 8
        var out: [String] = []
        while out.count < count {
            settle()
            if isAtEnd { break }
            out.append(text())
        }
        return out
    }

    private mutating func settle() {
        while part < parts.count && at >= parts[part].count { part += 1; at = 0 }
    }

    private mutating func byte() -> Int {
        settle()
        if isAtEnd { return 0 }
        at += 1
        return parts[part].u8(at - 1)
    }

    private mutating func skip(_ length: Int) {
        var left: Int = length
        while left > 0 {
            settle()
            if isAtEnd { return }
            let step: Int = min(left, parts[part].count - at)
            at += step
            left -= step
        }
    }

    private mutating func text() -> String {
        var left: Int = byte() | byte() << 8
        let flags: Int = byte()
        var wide: Bool = flags & 1 == 1
        let runs: Int = flags & 8 == 8 ? byte() | byte() << 8 : 0
        let extra: Int = flags & 4 == 4 ? byte() | byte() << 8 | byte() << 16 | byte() << 24 : 0
        var out = ""
        while left > 0 && !isAtEnd {
            if at >= parts[part].count {
                part += 1
                at = 0
                if isAtEnd { break }
                // The rest of a text starts with a byte that says how wide its letters are.
                wide = parts[part].u8(0) & 1 == 1
                at = 1
            }
            let size: Int = wide ? 2 : 1
            let fits: Int = min(left, (parts[part].count - at) / size)
            if fits == 0 { at = parts[part].count; continue }
            out += Bytes.text(parts[part].slice(at, fits * size), wide: wide)
            at += fits * size
            left -= fits
        }
        skip(runs * 4 + extra)
        return out
    }
}
