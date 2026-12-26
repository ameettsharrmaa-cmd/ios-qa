import Foundation

/// Java's `String.hashCode()`: the Android app builds document ids from it.
enum JavaHash {
    static func hashCode(_ text: String) -> Int32 {
        var hash: Int32 = 0
        for unit in text.utf16 {
            let value = Int32(truncatingIfNeeded: Int(unit))
            hash = (31 &* hash) &+ value
        }
        return hash
    }

    static func id(forPath path: String) -> String {
        String(hashCode(path))
    }
}

/// Java's `Double.toString()`, which the Android spreadsheet reader uses for numbers.
enum JavaNumber {
    static func doubleString(_ value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
        if value == 0 { return value.sign == .minus ? "-0.0" : "0.0" }
        let magnitude: Double = abs(value)
        let parts = decimalDigits(magnitude)
        let digits: [Character] = parts.digits
        let point: Int = parts.point
        var out = value < 0 ? "-" : ""
        if magnitude >= 0.001 && magnitude < 10_000_000 {
            if point <= 0 {
                out += "0." + String(repeating: "0", count: -point) + String(digits)
            } else if point >= digits.count {
                out += String(digits) + String(repeating: "0", count: point - digits.count) + ".0"
            } else {
                out += String(digits[0..<point]) + "." + String(digits[point...])
            }
        } else {
            let rest: String = digits.count > 1 ? String(digits[1...]) : "0"
            out += String(digits[0]) + "." + rest + "E" + String(point - 1)
        }
        return out
    }

    /// The shortest digits of a positive number, and where the decimal point sits: value = 0.DIGITS x 10^point.
    static func decimalDigits(_ magnitude: Double) -> (digits: [Character], point: Int) {
        let text = "\(magnitude)".lowercased()
        var mantissa = text
        var exponent = 0
        if let e = text.firstIndex(of: "e") {
            mantissa = String(text[..<e])
            exponent = Int(text[text.index(after: e)...].replacingOccurrences(of: "+", with: "")) ?? 0
        }
        var wholeLength = mantissa.count
        if let dot = mantissa.firstIndex(of: ".") {
            wholeLength = mantissa.distance(from: mantissa.startIndex, to: dot)
        }
        var digits: [Character] = Array(mantissa.replacingOccurrences(of: ".", with: ""))
        var point = wholeLength + exponent
        while digits.count > 1, digits.first == "0" {
            digits.removeFirst()
            point -= 1
        }
        while digits.count > 1, digits.last == "0" {
            digits.removeLast()
        }
        return (digits, point)
    }

    /// A spreadsheet number as the Android reader prints it: whole numbers without ".0", the rest like Java.
    static func cellString(_ value: Double) -> String {
        if value.isFinite, abs(value) < 9.0e18, value == value.rounded(.towardZero) {
            return String(Int64(value))
        }
        return doubleString(value)
    }
}

/// `core/util/FileUtils.kt`
enum FileUtils {
    /// "1.5 KB", "12 MB" ... (the Android name is kept).
    static func getFileSizeInMB(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let units = ["B", "KB", "MB", "GB"]
        let group: Int = min(Int(log10(Double(bytes)) / log10(1024.0)), units.count - 1)
        let scaled: Double = Double(bytes) / pow(1024.0, Double(group))
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSize = 3
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        formatter.roundingMode = .halfEven
        let number = formatter.string(from: NSNumber(value: scaled)) ?? String(scaled)
        return number + " " + units[group]
    }

    static func getFileNameWithoutExtension(_ fileName: String) -> String {
        guard let dot = fileName.lastIndex(of: "."), dot > fileName.startIndex else { return fileName }
        return String(fileName[..<dot])
    }

    static func getFileExtension(_ fileName: String) -> String {
        guard let dot = fileName.lastIndex(of: "."), dot > fileName.startIndex else { return "" }
        return String(fileName[fileName.index(after: dot)...])
    }

    static func deleteFile(_ url: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }
}

/// The texts built from numbers and dates on the screens.
enum DocFormat {
    /// File list row: "12 KB • Dec 26, 2026".
    static func listDate(_ millis: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    static func listSubtitle(_ item: DocItem) -> String {
        "\(item.size / 1024) KB • \(listDate(item.lastModified))"
    }

    /// File details: "2026-12-26 14:05".
    static func detailsDate(_ millis: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    /// File details: "0 B", "1.5 KB", "2.00 MB", "1.00 GB".
    static func detailsSize(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let kb: Double = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb: Double = kb / 1024.0
        if mb < 1024 { return String(format: "%.2f MB", mb) }
        return String(format: "%.2f GB", mb / 1024.0)
    }

    static func nowMillis() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    /// Words as the editor counts them: pieces between white space.
    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }
}
