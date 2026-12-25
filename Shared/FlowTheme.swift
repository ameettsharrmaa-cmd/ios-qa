import SwiftUI

/// SayNeat colours: blue (#2563EB) to sky (#38A3F8), the same values as the app's design kit.
/// Kept tiny on purpose: this is all the keyboard extension needs.
enum FlowTheme {
    static let blue = Color(red: 37 / 255, green: 99 / 255, blue: 235 / 255)
    static let sky = Color(red: 56 / 255, green: 163 / 255, blue: 248 / 255)

    static var gradient: LinearGradient {
        LinearGradient(colors: [blue, sky], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
