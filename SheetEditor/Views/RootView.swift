import SwiftUI

enum HomeTab: Hashable {
    case sheets, charts, templates, settings
}

/// What a spreadsheet card can do. The dialogs and the free limit live in `RootView`.
@MainActor
struct SheetActions {
    let open: (WorkbookSummary) -> Void
    let rename: (WorkbookSummary) -> Void
    let duplicate: (WorkbookSummary) -> Void
    let delete: (WorkbookSummary) -> Void
}

/// The four tabs, the bottom bar, and what they share: creating, importing, renaming, deleting.
@MainActor
struct RootView: View {
    @EnvironmentObject var store: WorkbookStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var router: Router
    @StateObject private var toast = ToastCenter()

    @State private var tab: HomeTab = .sheets
    @State private var showImporter = false
    @State private var renaming: WorkbookSummary?
    @State private var newName = ""
    @State private var deleting: WorkbookSummary?
    @State private var deletingLegacy: LegacyFile?

    private static let tabs: [KitTab<HomeTab>] = [
        KitTab(.sheets, "Sheets", "tablecells"),
        KitTab(.charts, "Charts", "chart.bar.fill"),
        KitTab(.templates, "Templates", "square.grid.2x2"),
        KitTab(.settings, "Settings", "gearshape"),
    ]

    private var actions: SheetActions {
        SheetActions(open: { wb in router.path.append(.workbook(wb.id)) },
                     rename: { wb in newName = wb.name; renaming = wb },
                     duplicate: { wb in duplicate(wb) },
                     delete: { wb in deleting = wb })
    }

    var body: some View {
        dialogs
            .fileImporter(isPresented: $showImporter, allowedContentTypes: SpreadsheetFile.importTypes,
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    router.open(url, store: store, isPro: pro.isPro)
                }
            }
            .sheet(isPresented: $router.showPaywall) { PaywallView() }
            .alert("Your changes aren't saved", isPresented: $store.showSaveError) {
                Button("Try Again") {
                    // After this alert has closed, so it can come back if saving fails again.
                    Task {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        store.retrySave()
                    }
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Your iPhone may be out of storage. Free up some space, then tap Try Again. Keep the app open until then, or the changes are lost.")
            }
            .alert("Some things were left out", isPresented: Binding(get: { store.importNote != nil },
                                                                     set: { if !$0 { store.importNote = nil } })) {
                Button("OK", role: .cancel) { store.importNote = nil }
            } message: {
                Text(store.importNote ?? "")
            }
            .alert("Couldn't open the file", isPresented: Binding(get: { router.errorMessage != nil },
                                                                   set: { if !$0 { router.errorMessage = nil } })) {
                Button("OK", role: .cancel) { router.errorMessage = nil }
            } message: {
                Text(router.errorMessage ?? "")
            }
    }

    private var stack: some View {
        NavigationStack(path: $router.path) {
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Kit.page.ignoresSafeArea())
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
                .overlay(alignment: .top) {
                    if let message = toast.message { ToastView(text: message) }
                }
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { route in destination(route) }
                .tint(Kit.blue)
        }
        // The back button of pushed screens sits on a blue bar and takes its colour from the stack.
        .tint(.white)
    }

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .sheets:
            HomeView(actions: actions,
                     onImport: { showImporter = true },
                     onTemplates: { tab = .templates },
                     onTemplate: { template in use(template) },
                     onCrown: { router.showPaywall = true },
                     onOpenLegacy: { file in router.path.append(.legacy(file.url)) },
                     onDeleteLegacy: { file in deletingLegacy = file })
        case .charts:
            ChartsTab { summary in openChart(summary) }
        case .templates:
            TemplatesTab { template in use(template) }
        case .settings:
            SettingsView(onUpgrade: { router.showPaywall = true }, onMessage: { toast.show($0) })
        }
    }

    private var bottomBar: some View {
        KitTabBar(tabs: Self.tabs, selection: $tab, actionIcon: "plus", actionLabel: "New Sheet",
                  actionID: "newBlankButton", action: { createBlank() })
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .workbook(let id):
            EditorView(id: id, store: store)
        case .chart(let id, let range):
            EditorView(id: id, store: store, chartRange: range)
        case .legacy(let url):
            LegacyPreviewView(url: url) { convert(url) }
        }
    }

    // MARK: Dialogs

    private var dialogs: some View {
        stack
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let r = renaming { store.rename(r.id, to: newName) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .confirmationDialog("Delete \"\(deleting?.name ?? "")\"?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button("Delete Spreadsheet", role: .destructive) {
                    if let d = deleting { store.delete(d.id); toast.show("Spreadsheet deleted") }
                    deleting = nil
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text("This can't be undone.")
            }
            .confirmationDialog("Delete \"\(deletingLegacy?.name ?? "")\"?",
                                isPresented: Binding(get: { deletingLegacy != nil }, set: { if !$0 { deletingLegacy = nil } }),
                                titleVisibility: .visible) {
                Button("Delete File", role: .destructive) {
                    if let d = deletingLegacy { store.deleteLegacy(d); toast.show("File deleted") }
                    deletingLegacy = nil
                }
                Button("Cancel", role: .cancel) { deletingLegacy = nil }
            } message: {
                Text("This can't be undone.")
            }
    }

    // MARK: Actions

    /// True when another spreadsheet fits in the free plan; otherwise shows the paywall.
    private func hasRoom() -> Bool {
        guard store.canAddWorkbook(isPro: pro.isPro) else {
            Haptics.warning()
            router.showPaywall = true
            return false
        }
        return true
    }

    private func createBlank() {
        guard hasRoom() else { return }
        let id = store.add(.blank(name: store.nextUntitledName()))
        Haptics.tap()
        router.path.append(.workbook(id))
    }

    /// Templates are a Pro feature.
    private func use(_ template: SheetTemplate) {
        guard pro.isPro else {
            router.showPaywall = true
            return
        }
        let id = store.add(template.make())
        Haptics.success()
        router.path.append(.workbook(id))
    }

    /// Charts are a Pro feature.
    private func openChart(_ summary: WorkbookSummary) {
        guard pro.isPro else {
            router.showPaywall = true
            return
        }
        guard let chart = summary.chart else { return }
        router.path.append(.chart(summary.id, chart.range))
    }

    private func duplicate(_ wb: WorkbookSummary) {
        guard hasRoom() else { return }
        if store.duplicate(wb.id) != nil { toast.show("Duplicated") }
    }

    /// Legacy .xls can't be parsed, so "Convert" starts an editable .xlsx workbook with the same name.
    private func convert(_ url: URL) {
        guard hasRoom() else { return }
        let name = url.deletingPathExtension().lastPathComponent
        let id = store.add(.blank(name: name))
        router.path = [.workbook(id)]
    }
}
