import SwiftUI

@main
struct VoxNoteApp: App {
    @StateObject private var store = RecordingStore()
    @StateObject private var pro = ProStore()
    @StateObject private var audio = AudioEngine()
    @StateObject private var recorder = VoiceRecorder(mock: VoiceRecorder.launchMock)
    @StateObject private var work = WorkCenter()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(pro)
                .environmentObject(audio)
                .environmentObject(recorder)
                .environmentObject(work)
                .tint(Kit.blue)
                .task { await pro.load() }
                .onChange(of: scenePhase) { _, phase in if phase == .active { store.openIfBlocked() } }
                .task {
                    await store.recoverUnfinished()
                    await store.measureLevels()
                }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ShareItems: Identifiable {
    let id = UUID()
    let items: [Any]
}
