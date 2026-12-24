import SwiftUI

@main
struct ClearSpaceApp: App {
    @StateObject private var store = ProStore()

    init() { VaultService.clearWorkFiles() }

    var body: some Scene {
        WindowGroup {
            DashboardView()
                .environmentObject(store)
                .task { await store.load() }
        }
    }
}
