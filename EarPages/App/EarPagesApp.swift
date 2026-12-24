import SwiftUI

@main
struct EarPagesApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var pro = ProStore()
    @StateObject private var meter = SpeedMeter()
    @StateObject private var player = ListenPlayer()
    @StateObject private var imports = ImportCenter()
    @StateObject private var router = AppRouter()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(pro)
                .environmentObject(meter)
                .environmentObject(player)
                .environmentObject(imports)
                .environmentObject(router)
                .task { await pro.load() }
        }
    }
}
