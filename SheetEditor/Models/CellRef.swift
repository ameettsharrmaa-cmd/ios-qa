import Foundation

/// Zero-based cell address. A1 is (row 0, col 0).
struct CellRef: Hashable, Codable, Comparable {
    var row: Int
    var col: Int

    init(row: Int, col: Int) {
        self.row = row
        self.col = col
    }

    static let maxRows = 1_048_576
    static let maxCols = 16_384

    static func < (a: CellRef, b: CellRef) -> Bool {
        a.row != b.row ? a.row < b.row : a.col < b.col
    }

    /// "A1"-style name.
    var name: String { CellRef.columnName(col) + String(row + 1) }

    /// 0 -> "A", 25 -> "Z", 26 -> "AA".
    static func columnName(_ index: Int) -> String {
        var n = max(index, 0) + 1
        var scalars: [Character] = []
        while n > 0 {
            let r = (n - 1) % 26
            scalars.insert(Character(UnicodeScalar(UInt8(65 + r))), at: 0)
            n = (n - 1) / 26
        }
        return String(scalars)
    }

    /// "A" -> 0, "AA" -> 26. Nil for anything that isn't 1-3 ASCII letters.
    static func columnIndex(_ letters: String) -> Int? {
        guard !letters.isEmpty, letters.count <= 3 else { return nil }
        var n = 0
        for ch in letters.uppercased() {
            guard let a = ch.asciiValue, a >= 65, a <= 90 else { return nil }
            n = n * 26 + Int(a - 64)
        }
        return n - 1
    }

    /// Parses "B7", "b7" or "$B$7".
    init?(_ text: String) {
        guard let part = RefPart(text) else { return nil }
        self = part.ref
    }
}

/// A cell reference as written in a formula, with its `$` (absolute) markers.
struct RefPart: Equatable {
    var ref: CellRef
    var absCol: Bool
    var absRow: Bool

    init(ref: CellRef, absCol: Bool = false, absRow: Bool = false) {
        self.ref = ref
        self.absCol = absCol
        self.absRow = absRow
    }

    init?(_ text: String) {
        var chars = Array(text)
        guard !chars.isEmpty else { return nil }
        var absCol = false, absRow = false
        if chars.first == "$" { absCol = true; chars.removeFirst() }
        var letters = ""
        var i = 0
        while i < chars.count, let a = chars[i].asciiValue, (a >= 65 && a <= 90) || (a >= 97 && a <= 122) {
            letters.append(chars[i]); i += 1
        }
        if i < chars.count, chars[i] == "$" { absRow = true; i += 1 }
        var digits = ""
        while i < chars.count, let a = chars[i].asciiValue, a >= 48, a <= 57 {
            digits.append(chars[i]); i += 1
        }
        guard i == chars.count, !digits.isEmpty, digits.count <= 7,
              let col = CellRef.columnIndex(letters), col < CellRef.maxCols,
              let rowNumber = Int(digits), rowNumber >= 1, rowNumber <= CellRef.maxRows else { return nil }
        self.ref = CellRef(row: rowNumber - 1, col: col)
        self.absCol = absCol
        self.absRow = absRow
    }

    var text: String {
        (absCol ? "$" : "") + CellRef.columnName(ref.col) + (absRow ? "$" : "") + String(ref.row + 1)
    }
}

/// One side of a whole-column ("$A:C") or whole-row ("1:$3") reference.
struct WholePart: Equatable {
    var index: Int
    var isColumn: Bool
    var isAbsolute: Bool

    init?(_ text: String) {
        isAbsolute = text.hasPrefix("$")
        let name = isAbsolute ? String(text.dropFirst()) : text
        if let col = CellRef.columnIndex(name), col < CellRef.maxCols {
            index = col
            isColumn = true
        } else if name.count <= 7, name.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let row = Int(name),
                  row >= 1, row <= CellRef.maxRows {
            index = row - 1
            isColumn = false
        } else {
            return nil
        }
    }
}

/// Inclusive rectangular range, always normalized so `start` is top-left.
struct CellRange: Hashable, Codable {
    private(set) var start: CellRef
    private(set) var end: CellRef

    init(_ a: CellRef, _ b: CellRef) {
        start = CellRef(row: min(a.row, b.row), col: min(a.col, b.col))
        end = CellRef(row: max(a.row, b.row), col: max(a.col, b.col))
    }

    init(_ single: CellRef) { self.init(single, single) }

    init(top: Int, left: Int, bottom: Int, right: Int) {
        self.init(CellRef(row: top, col: left), CellRef(row: bottom, col: right))
    }

    /// Whole columns ("A", "$C") or whole rows ("1", "$3") as written in a formula.
    init?(wholeFrom a: String, to b: String) {
        guard let x = WholePart(a), let y = WholePart(b), x.isColumn == y.isColumn else { return nil }
        if x.isColumn {
            self.init(top: 0, left: x.index, bottom: CellRef.maxRows - 1, right: y.index)
        } else {
            self.init(top: x.index, left: 0, bottom: y.index, right: CellRef.maxCols - 1)
        }
    }

    /// Parses "A1" or "A1:C9" (also "$A$1:$C$9").
    init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 1, let a = CellRef(String(parts[0])) {
            self.init(a)
        } else if parts.count == 2, let a = CellRef(String(parts[0])), let b = CellRef(String(parts[1])) {
            self.init(a, b)
        } else {
            return nil
        }
    }

    var top: Int { start.row }
    var bottom: Int { end.row }
    var left: Int { start.col }
    var right: Int { end.col }
    var rowCount: Int { end.row - start.row + 1 }
    var colCount: Int { end.col - start.col + 1 }
    var cellCount: Int { rowCount * colCount }
    var isSingleCell: Bool { start == end }

    var name: String { isSingleCell ? start.name : start.name + ":" + end.name }

    func contains(_ r: CellRef) -> Bool {
        r.row >= top && r.row <= bottom && r.col >= left && r.col <= right
    }

    func intersection(_ other: CellRange) -> CellRange? {
        let t = max(top, other.top), b = min(bottom, other.bottom)
        let l = max(left, other.left), r = min(right, other.right)
        guard t <= b, l <= r else { return nil }
        return CellRange(top: t, left: l, bottom: b, right: r)
    }

    func union(_ other: CellRange) -> CellRange {
        CellRange(top: min(top, other.top), left: min(left, other.left),
                  bottom: max(bottom, other.bottom), right: max(right, other.right))
    }

    /// Row-major list of every cell in the range.
    var cells: [CellRef] {
        var out: [CellRef] = []
        out.reserveCapacity(cellCount)
        for r in top...bottom {
            for c in left...right { out.append(CellRef(row: r, col: c)) }
        }
        return out
    }
}
