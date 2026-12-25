import SwiftUI

@main
struct ResumeAceApp: App {
    @StateObject private var store = ResumeStore()
    @StateObject private var pro = ProStore()
    @StateObject private var writer = AIWriter()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // UI tests start from a clean slate.
        if ProcessInfo.processInfo.arguments.contains("-resetData") { AIUsage().reset() }
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .environmentObject(pro)
                .environmentObject(writer)
                .task { await pro.load() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { store.catchUp() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                    store.catchUp()
                }
                .alert("Your changes couldn't be saved", isPresented: $store.saveFailed) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Your iPhone may be full. Free up some space, then come back here without closing ResumeAce.")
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

/// A file ready to share; drives `.sheet(item:)`.
struct ExportFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
