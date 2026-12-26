import Foundation

/// What is typed into "Type Key", and whether the Add screens were open. The app removes its screens
/// while it is locked, so without this a half-filled form was gone after Face ID. Kept in memory only:
/// never written to disk, and emptied when the Add screen is closed.
@MainActor
final class AddDraft: ObservableObject {
    var addOpen = false
    var manualOpen = false
    var issuer = ""
    var label = ""
    var secret = ""
    var digits = 6
    var period = 30
    var algorithm: OTPAlgorithm = .sha1

    var isEmpty: Bool { issuer.isEmpty && label.isEmpty && secret.isEmpty }

    func clear() {
        addOpen = false
        manualOpen = false
        issuer = ""
        label = ""
        secret = ""
        digits = 6
        period = 30
        algorithm = .sha1
    }
}
