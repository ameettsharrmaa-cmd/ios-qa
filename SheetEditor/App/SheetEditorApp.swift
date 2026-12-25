import SwiftUI

@main
struct SheetEditorApp: App {
    @StateObject private var store = WorkbookStore()
    @StateObject private var pro = ProStore()
    @StateObject private var router = Router()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(pro)
                .environmentObject(router)
                .task { await pro.load() }
                .onOpenURL { url in Task { await pro.settle(); router.open(url, store: store, isPro: pro.isPro) } }
        }
    }
}

enum Route: Hashable {
    case workbook(UUID)
    /// Opens the spreadsheet with a chart of this range of its first sheet.
    case chart(UUID, CellRange)
    case legacy(URL)
}

/// Navigation shared by the library and "Open in" from other apps.
@MainActor
final class Router: ObservableObject {
    @Published var path: [Route] = []
    @Published var showPaywall = false
    @Published var errorMessage: String?

    func open(_ url: URL, store: WorkbookStore, isPro: Bool) {
        do {
            let result = try store.importFile(at: url, isPro: isPro)
            show(result)
        } catch StoreError.limitReached {
            // The file stays where it is, so it can be opened again after upgrading.
            showPaywall = true
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        // Files handed over by other apps arrive in Documents/Inbox; we keep our own copy.
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
    }

    func show(_ result: ImportResult) {
        switch result {
        case .workbook(let id): path = [.workbook(id)]
        case .legacy(let url): path = [.legacy(url)]
        }
    }
}
