import SwiftUI

@main
struct FlowAIApp: App {
    @StateObject private var pro = ProStore()
    @StateObject private var history = FlowHistoryStore()
    @StateObject private var dictionary = DictionaryStore()
    @StateObject private var usage = UsageStore()
    @StateObject private var polisher = FlowPolisher()
    @StateObject private var dictation = DictationController()
    @StateObject private var launch = DictationLaunch.shared
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(LaunchSetup.onboardedKey) private var onboarded = false

    init() {
        LaunchSetup.prepare()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if onboarded {
                    HomeView()
                } else {
                    OnboardingView { onboarded = true }
                }
            }
            .environmentObject(pro)
            .environmentObject(history)
            .environmentObject(dictionary)
            .environmentObject(usage)
            .environmentObject(polisher)
            .environmentObject(dictation)
            .environmentObject(launch)
            .task { await pro.load() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    history.reloadIfLocked()
                    dictionary.reloadIfLocked()
                }
            }
        }
    }
}
