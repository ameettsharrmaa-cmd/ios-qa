import SwiftUI

@main
struct DocumentViewerApp: App {
    @StateObject private var env = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(env)
                .environmentObject(env.store)
                .environmentObject(env.session)
                .environmentObject(env.files)
                .environmentObject(env.router)
                // The Android app always uses its light colour scheme.
                .preferredColorScheme(.light)
        }
    }
}

/// Everything the screens share. Made once, at launch.
@MainActor
final class AppEnvironment: ObservableObject {
    let store: DocumentStore
    let session: SessionStore
    let api: BackendAPI
    let files: FileListModel
    let router = AppRouter()

    init() {
        store = DocumentStore.live()
        session = SessionStore.live()
        api = BackendAPI.live()
        files = FileListModel(store: store, session: session, api: api)
        if LaunchSetup.realDocs { files.importBundled(RealDocsFolder.files()) }
    }
}

/// The routes of `AppNavigation.kt` that are pushed over the start screen.
enum Route: Hashable {
    case login
    case createDocument
    case viewer(String)
    case pdfViewer(String)
    case editor(String)
    case conversion(String)
    case settings
    case notepad
}

@MainActor
final class AppRouter: ObservableObject {
    enum Root {
        case loading
        case login
        case fileList
    }

    @Published var root: Root = .loading
    @Published var path: [Route] = []

    /// Start destination: the list when a login or the guest choice is saved, else the login screen.
    func start(loggedIn: Bool) {
        guard root == .loading else { return }
        root = loggedIn ? .fileList : .login
    }

    func push(_ route: Route) {
        path.append(route)
    }

    func pop() {
        if !path.isEmpty { path.removeLast() }
    }

    /// A PDF goes straight to the PDF viewer, everything else to the document viewer.
    func open(_ item: DocItem) {
        push(item.fileType == .pdf ? .pdfViewer(item.id) : .viewer(item.id))
    }

    /// After a login or "Skip": the list is the only screen.
    func showFileList() {
        path.removeAll()
        root = .fileList
    }

    /// After a logout: the login screen is the only screen.
    func showLogin() {
        path.removeAll()
        root = .login
    }

    /// From "New document": the editor takes the place of the create screen.
    func replaceTop(with route: Route) {
        if !path.isEmpty { path.removeLast() }
        path.append(route)
    }
}

struct RootView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var files: FileListModel

    var body: some View {
        NavigationStack(path: $router.path) {
            rootScreen
                .navigationDestination(for: Route.self) { route in
                    destination(route)
                }
        }
        .tint(Palette.primary)
        .onAppear { router.start(loggedIn: session.isLoggedIn()) }
        .onOpenURL { url in
            Task { await files.importFile(url) }
        }
    }

    @ViewBuilder
    private var rootScreen: some View {
        switch router.root {
        case .loading:
            Spinner().screenFrame()
        case .login:
            LoginView(api: env.api, session: env.session)
        case .fileList:
            FileListView()
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .login:
            LoginView(api: env.api, session: env.session)
        case .createDocument:
            CreateDocumentView()
        case .viewer(let id):
            DocumentViewerView(documentId: id)
        case .pdfViewer(let id):
            PDFViewerView(documentId: id)
        case .editor(let id):
            EditorView(documentId: id)
        case .conversion(let id):
            ConversionView(documentId: id)
        case .settings:
            SettingsView()
        case .notepad:
            NotepadView()
        }
    }
}
