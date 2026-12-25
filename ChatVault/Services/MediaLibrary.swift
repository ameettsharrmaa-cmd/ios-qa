import Foundation

/// One file from an export. `messageID` and `date` are known when the list was built from the chat's messages.
struct CVMediaFile: Identifiable, Hashable {
    let url: URL
    let kind: CVMediaKind
    var messageID: Int? = nil
    var date: Date? = nil

    var id: String { "\(messageID ?? -1)-\(url.path)" }
}

struct CVMediaMonth: Identifiable, Hashable {
    let start: Date
    var files: [CVMediaFile]
    var id: Date { start }
}

enum CVMediaFilter: String, CaseIterable, Identifiable {
    case photos = "Photos"
    case videos = "Videos"
    case voice = "Voice"
    case files = "Files"
    var id: String { rawValue }

    init(kind: CVMediaKind) {
        switch kind {
        case .photo, .sticker: self = .photos
        case .video: self = .videos
        case .audio: self = .voice
        case .document, .contact, .other: self = .files
        }
    }

    var symbol: String {
        switch self {
        case .photos: return "photo"
        case .videos: return "video"
        case .voice: return "waveform"
        case .files: return "doc"
        }
    }

    /// Photos and videos are shown as a grid, the rest as rows.
    var isGrid: Bool { self == .photos || self == .videos }
}

/// Lists the media kept with a chat. Only file names are read here, never the files themselves.
enum CVMediaLibrary {

    private static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }
    }

    /// Every file in a media folder, by name (exports number their files in chat order).
    static func files(in folder: URL) -> [CVMediaFile] {
        names(in: folder).sorted().map { name in
            CVMediaFile(url: folder.appendingPathComponent(name), kind: CVMediaKind.from(fileName: name))
        }
    }

    static func photoCount(in folder: URL) -> Int {
        names(in: folder).filter { CVMediaKind.from(fileName: $0) == .photo }.count
    }

    /// The chat's attachments whose file came with the export, newest first.
    static func files(from messages: [CVMessage], in folder: URL) -> [CVMediaFile] {
        let existing = Set(names(in: folder))
        guard !existing.isEmpty else { return [] }
        var out: [CVMediaFile] = []
        for m in messages.reversed() {
            guard let attachment = m.attachment, let name = attachment.fileName, existing.contains(name) else { continue }
            out.append(CVMediaFile(url: folder.appendingPathComponent(name), kind: attachment.kind,
                                   messageID: m.id, date: m.date))
        }
        return out
    }

    static func counts(_ files: [CVMediaFile]) -> [CVMediaFilter: Int] {
        var out: [CVMediaFilter: Int] = [:]
        for f in files { out[CVMediaFilter(kind: f.kind), default: 0] += 1 }
        return out
    }

    /// Groups files by month, keeping their order.
    static func months(_ files: [CVMediaFile], calendar: Calendar = .current) -> [CVMediaMonth] {
        var out: [CVMediaMonth] = []
        var position: [Date: Int] = [:]
        for f in files {
            let date = f.date ?? .distantPast
            let start = calendar.dateInterval(of: .month, for: date)?.start ?? date
            if let i = position[start] {
                out[i].files.append(f)
            } else {
                position[start] = out.count
                out.append(CVMediaMonth(start: start, files: [f]))
            }
        }
        return out
    }
}

/// Short date texts for cards and headers.
enum CVFormat {
    /// "Mar 2 – 12, 2024", or "Mar 2016 – Dec 2024" when the chat spans several years.
    static func range(_ first: Date?, _ last: Date?, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let first, let last else { return "No dates" }
        let from = min(first, last)
        let to = max(first, last)
        let sameYear = calendar.component(.year, from: from) == calendar.component(.year, from: to)
        let f = DateIntervalFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        f.dateTemplate = sameYear ? "MMMdyyyy" : "MMMyyyy"
        return f.string(from: from, to: to)
    }

    /// How long the chat ran: "11 days", "8 months", "10 years".
    static func span(_ first: Date?, _ last: Date?, calendar: Calendar = .current) -> String {
        guard let first, let last else { return "" }
        let from = calendar.startOfDay(for: min(first, last))
        let to = calendar.startOfDay(for: max(first, last))
        let days = (calendar.dateComponents([.day], from: from, to: to).day ?? 0) + 1
        if days < 60 { return counted(days, "day") }
        let months = calendar.dateComponents([.month], from: from, to: to).month ?? 0
        if months < 24 { return counted(max(months, 2), "month") }
        return counted(months / 12, "year")
    }

    static func counted(_ n: Int, _ noun: String) -> String {
        "\(n.formatted()) \(noun)\(n == 1 ? "" : "s")"
    }
}
