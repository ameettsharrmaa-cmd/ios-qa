import SwiftUI

/// Lets the user choose the language that is spoken in the recordings. `label` gets the name of the chosen one.
struct LanguageMenu<Content: View>: View {
    private let label: (String) -> Content
    @AppStorage(SpeechLanguage.key) private var saved = ""
    @State private var options: [String] = []

    init(@ViewBuilder label: @escaping (String) -> Content) { self.label = label }

    private var current: String { saved.isEmpty ? SpeechLanguage.current : saved }
    private var shown: [String] { options.contains(current) ? options : [current] + options }

    var body: some View {
        Menu {
            Picker("Spoken language", selection: Binding(get: { current }, set: { saved = $0 })) {
                ForEach(shown, id: \.self) { Text(SpeechLanguage.name($0)).tag($0) }
            }
        } label: { label(SpeechLanguage.name(current)) }
            .accessibilityIdentifier("languageMenu")
            .task { options = await SpeechLanguage.available() }
    }
}
