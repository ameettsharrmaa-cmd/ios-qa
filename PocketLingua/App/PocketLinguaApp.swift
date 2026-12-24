import SwiftUI
import Translation

@main
struct PocketLinguaApp: App {
    @StateObject private var pro: ProStore
    @StateObject private var history: HistoryStore
    @StateObject private var model: AppModel
    @StateObject private var learn: LearnModel
    @StateObject private var speech = SpeechOutput()

    init() {
        let pro = ProStore()
        let history = HistoryStore()
        let model = AppModel(history: history, pro: pro)
        let learn = LearnModel(app: model, pro: pro)
        _pro = StateObject(wrappedValue: pro)
        _history = StateObject(wrappedValue: history)
        _model = StateObject(wrappedValue: model)
        _learn = StateObject(wrappedValue: learn)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(pro)
                .environmentObject(history)
                .environmentObject(model)
                .environmentObject(learn)
                .environmentObject(speech)
                .tint(Kit.blue)
                .task { await model.loadLanguages() }
                .task { await pro.load() }
        }
    }
}

/// Gives `AppleEngine` its translation sessions. Attached once, at the root, so iOS can show its
/// download prompt from there; screens that translate are pushed, never presented as sheets.
struct EngineHost: ViewModifier {
    @ObservedObject var engine: AppleEngine

    func body(content: Content) -> some View {
        content.translationTask(engine.configuration) { session in
            await engine.run(session)
        }
    }
}
