import Foundation

/// Gives a file that goes to the save screen of iOS a name that is still free. Answering "Replace" there leaves the
/// old file to iOS; when that goes wrong the old file is gone and the new one is missing. With a new name
/// ("Invoice 2") the question does not come up for files this app saved before.
enum SaveNames {
    static let key = "savedNames"

    /// "Invoice.pdf" → "Invoice 2.pdf", "Invoice 3.pdf"… until nobody has it. Pure, tested.
    static func free(_ name: String, taken: (String) -> Bool) -> String {
        guard taken(name) else { return name }
        let whole = name as NSString
        let ending = whole.pathExtension
        let base = whole.deletingPathExtension
        var number = 2
        while true {
            let next = ending.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ending)"
            if !taken(next) { return next }
            number += 1
        }
    }

    /// The same files, each under a free name. A file whose name is free is returned as it is.
    static func prepared(_ files: [URL], defaults: UserDefaults = .standard, folder: URL = documents) -> [URL] {
        var used = Set((defaults.stringArray(forKey: key) ?? []).map { $0.lowercased() })
        return files.map { file in
            let name = free(file.lastPathComponent) { candidate in
                used.contains(candidate.lowercased())
                    || FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path)
            }
            used.insert(name.lowercased())
            guard name != file.lastPathComponent else { return file }
            let place = FileManager.default.temporaryDirectory.appendingPathComponent("export-" + UUID().uuidString, isDirectory: true)
            let copy = place.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: file, to: copy)
                return copy
            } catch {
                return file // better the old name than nothing to save
            }
        }
    }

    /// Call with the places the user saved to.
    static func remember(_ places: [URL], defaults: UserDefaults = .standard) {
        var names = defaults.stringArray(forKey: key) ?? []
        for name in places.map(\.lastPathComponent) where !names.contains(name) { names.append(name) }
        defaults.set(Array(names.suffix(1000)), forKey: key)
    }

    /// The folder the save screen shows first: "LucyPDF" on the iPhone.
    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
}
