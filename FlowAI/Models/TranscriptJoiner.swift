import Foundation

/// Speech recognition can restart its text after a pause. This keeps the earlier sentences.
struct TranscriptJoiner {
    private var committed = ""
    private var live = ""

    var text: String {
        if committed.isEmpty { return live }
        return live.isEmpty ? committed : committed + " " + live
    }

    mutating func update(_ newText: String, endsUtterance: Bool) {
        let clean = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        // Some versions send the whole text again instead of only the new part.
        if !committed.isEmpty && clean.hasPrefix(committed) { committed = "" }
        live = clean
        if endsUtterance {
            committed = text
            live = ""
        }
    }
}
