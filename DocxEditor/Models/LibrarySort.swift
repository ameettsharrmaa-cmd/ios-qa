import Foundation

enum LibrarySort: String, CaseIterable, Identifiable {
    case modified, name, size
    var id: String { rawValue }
    var title: String {
        switch self {
        case .modified: return "Last Edited"
        case .name: return "Name"
        case .size: return "Size"
        }
    }

    /// Documents whose name contains `search` (all when empty), in this order.
    func apply(to docs: [DocItem], search: String = "") -> [DocItem] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let base = query.isEmpty ? docs : docs.filter { $0.name.localizedCaseInsensitiveContains(query) }
        switch self {
        case .modified: return base.sorted { $0.modified > $1.modified }
        case .name: return base.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return base.sorted { $0.bytes > $1.bytes }
        }
    }
}
