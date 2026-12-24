import SwiftUI
import PhotosUI
import PDFKit
import UniformTypeIdentifiers
import VisionKit

/// Home: the scan target in a blue hero, then every scan as a page thumbnail.
struct LibraryView: View {
    enum Route: Hashable { case doc(URL), merge }

    @EnvironmentObject var store: DocumentStore
    @EnvironmentObject var pro: ProStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var path: [Route] = []
    @State private var showScanner = false
    @State private var showImporter = false
    @State private var showPaywall = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var searching = false
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var renaming: DocItem?
    @State private var newName = ""
    @State private var deleting: DocItem?
    @State private var working = false
    /// Pages that couldn't be saved yet. Kept so a scan is never lost to a full iPhone.
    @State private var unsaved: [Data] = []
    @State private var saveFailed = false
    @State private var problem: Problem?

    struct Problem { let title: String; let message: String }

    private var filtered: [DocItem] {
        search.isEmpty ? store.docs : store.docs.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack(path: $path) { homeWithDialogs }
            .disabled(working)
            .overlay { if working { workingCard } }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScanner(onFinish: { pages in
                    showScanner = false
                    guard !pages.isEmpty else { return }
                    saveImages(pages)
                }, onFail: {
                    showScanner = false
                    report("Couldn't scan", "Check in Settings that Scanly may use the camera, then try again.")
                })
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 30, matching: .images)
            .onChange(of: photoItems) { _, items in loadPhotos(items) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
                importPDFs(result)
            }
            .alert("Couldn't save", isPresented: $saveFailed) {
                Button("Try Again") {
                    let pages = unsaved
                    // Let this alert close first, or the next one wouldn't show.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { saveImages(pages) }
                }
                Button("Discard Pages", role: .destructive) { unsaved = [] }
            } message: {
                Text("Your iPhone may be out of space. Free some up, then try again. Your pages are kept until you do.")
            }
    }

    private var homeWithDialogs: some View {
        home
            .navigationTitle("Scanly") // names the back button
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in destination(route) }
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let r = renaming, !store.rename(r, to: newName) { report("Couldn't rename", "Try a different name.") }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .confirmationDialog("Delete this scan?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible,
                                presenting: deleting) { doc in
                Button("Delete Scan", role: .destructive) { store.delete(doc) }
                Button("Cancel", role: .cancel) {}
            } message: { doc in
                Text("“\(doc.name)” will be removed from this iPhone.")
            }
            .alert(problem?.title ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(problem?.message ?? "") }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .doc(let url):
            DocumentView(url: url)
        case .merge:
            MergeView { url in path = [.doc(url)] }
        }
    }

    // MARK: Hero

    private var home: some View {
        ScanHeroPage {
            KitHero(title: "Scanly", subtitle: DocItem.countText(store.docs)) {
                proButton
            } extra: {
                VStack(spacing: 12) {
                    Button { startScan() } label: { ScanTarget() }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Scan")
                        .accessibilityIdentifier("scanButton")
                    sources
                }
            }
        } content: {
            shelf
        } floating: {
            floatingScan
        }
    }

    private var proButton: some View {
        Button { showPaywall = true } label: { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
            .buttonStyle(.plain)
            .accessibilityLabel(pro.isPro ? "Scanly Pro" : "Go Pro")
            .accessibilityIdentifier("goProButton")
    }

    private var sources: some View {
        HStack(spacing: 10) {
            source("Photos", "photo.on.rectangle", id: "photosButton") { showPhotos = true }
            source("Import", "folder", id: "importButton") { showImporter = true }
            source("Merge", "doc.on.doc", id: "mergeButton") {
                if pro.isPro { path.append(.merge) } else { showPaywall = true }
            }
        }
    }

    private func source(_ title: String, _ icon: String, id: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Color.white.opacity(0.18), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    /// Keeps scanning one tap away after the hero has scrolled off.
    private var floatingScan: some View {
        Button { startScan() } label: {
            Label("Scan", systemImage: "camera.fill")
                .font(.headline)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 28)
                .frame(minHeight: 54)
                .background(Kit.gradient, in: Capsule())
                .shadow(color: Kit.blue.opacity(0.35), radius: 10, y: 5)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("floatingScanButton")
    }

    // MARK: Scans

    @ViewBuilder private var shelf: some View {
        if store.docs.isEmpty {
            KitEmpty(systemName: "doc.text.viewfinder", title: "No documents yet",
                     message: "Scan a document or turn photos into a PDF.")
        } else {
            shelfHeader
            if searching { searchField }
            if filtered.isEmpty {
                KitEmpty(systemName: "magnifyingglass", title: "No results", message: "No scan is called “\(search)”.")
            } else {
                LazyVGrid(columns: ScanGrid.columns(large: typeSize.isAccessibilitySize), spacing: 20) {
                    ForEach(filtered) { doc in tile(doc) }
                }
            }
        }
        if !pro.isPro { proBanner }
    }

    private var shelfHeader: some View {
        HStack {
            KitSectionTitle("My Documents")
            Button { toggleSearch() } label: {
                KitCircleIcon(systemName: searching ? "xmark" : "magnifyingglass")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(searching ? "Close search" : "Search")
            .accessibilityIdentifier("searchButton")
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.secondary).accessibilityHidden(true)
            TextField("Search documents", text: $search)
                .focused($searchFocused)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .frame(minHeight: 44)
                .accessibilityIdentifier("searchField")
                .onAppear { searchFocused = true }
        }
        .padding(.horizontal, 14)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Kit.line))
    }

    private func tile(_ doc: DocItem) -> some View {
        Button { path.append(.doc(doc.url)) } label: { ScanTile(doc: doc) }
            .buttonStyle(.plain)
            .accessibilityLabel(doc.spokenSummary)
            .accessibilityIdentifier("docRow")
            .contextMenu { menuItems(doc) }
            .overlay(alignment: .topTrailing) { optionsMenu(doc) }
    }

    private func optionsMenu(_ doc: DocItem) -> some View {
        Menu { menuItems(doc) } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 28, height: 28)
                .background(Color.black.opacity(0.55), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Options")
        .accessibilityValue(doc.name)
        .accessibilityIdentifier("docMenu")
    }

    @ViewBuilder private func menuItems(_ doc: DocItem) -> some View {
        Button("Rename", systemImage: "pencil") { newName = doc.name; renaming = doc }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = doc }
    }

    private var proBanner: some View {
        Button { showPaywall = true } label: {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crown.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Unlock Scanly Pro").font(.subheadline.weight(.semibold))
                    Text("Sign, OCR, compress, merge. No watermark.").font(.caption).foregroundStyle(Color.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("proBanner")
        .padding(.top, 8)
    }

    private var workingCard: some View {
        ProgressView("Creating PDF…")
            .tint(Kit.blue)
            .padding(24)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
    }

    // MARK: Actions

    private func startScan() {
        if VNDocumentCameraViewController.isSupported { showScanner = true } else { showPhotos = true }
    }

    private func toggleSearch() {
        searching.toggle()
        search = ""
        if !searching { searchFocused = false }
    }

    /// `pages` are encoded images (JPEG scans or picked photo files), decoded one at a time while the PDF is drawn.
    private func saveImages(_ pages: [Data]) {
        working = true
        unsaved = pages
        Task { @MainActor in
            let data = await Task.detached(priority: .userInitiated) { PDFTools.pdf(fromImageData: pages) }.value
            working = false
            if let url = store.save(data, name: DocumentStore.defaultScanName()) {
                unsaved = []
                path.append(.doc(url))
            } else {
                // The camera or photo picker may still be closing.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { saveFailed = true }
            }
        }
    }

    private func report(_ title: String, _ message: String) {
        // The picker or alert that led here may still be closing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { problem = Problem(title: title, message: message) }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        working = true
        Task {
            // Keep the picked files' bytes, not decoded UIImages (a 48 MP photo is ~190 MB as a bitmap).
            var images: [Data] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil { images.append(data) }
            }
            photoItems = []
            working = false
            let missing = items.count - images.count
            if missing > 0 {
                report(missing == 1 ? "1 photo couldn't be opened" : "\(missing) photos couldn't be opened",
                       images.isEmpty ? "Check your connection if they are in iCloud, then try again." : "The other photos are in the new scan.")
            }
            if !images.isEmpty { saveImages(images) }
        }
    }

    private func importPDFs(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        var problems: [String] = []
        for url in urls {
            let name = url.deletingPathExtension().lastPathComponent
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try? Data(contentsOf: url)
            if let text = PDFTools.problem(with: data.flatMap { PDFDocument(data: $0) }, name: name) {
                problems.append(text)
            } else if let data, store.save(data, name: name) == nil {
                problems.append("“\(name)” couldn't be saved. Your iPhone may be out of space.")
            }
        }
        if !problems.isEmpty { report("Couldn't import", problems.joined(separator: "\n")) }
    }
}

/// Apple's document camera: auto edge detection, perspective correction, multi-page.
struct DocumentScanner: UIViewControllerRepresentable {
    /// Pages as JPEG bytes (see `PDFTools.jpegPages`).
    let onFinish: ([Data]) -> Void
    let onFail: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish, onFail: onFail) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([Data]) -> Void
        let onFail: () -> Void
        init(onFinish: @escaping ([Data]) -> Void, onFail: @escaping () -> Void) {
            self.onFinish = onFinish
            self.onFail = onFail
        }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            // Memory: every page used to be kept as a full-size decoded UIImage (~48 MB at 12 MP); now each page is
            // JPEG-encoded and released before the next one is fetched.
            onFinish(PDFTools.jpegPages(count: scan.pageCount, page: { scan.imageOfPage(at: $0) }))
        }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { onFinish([]) }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { onFail() }
    }
}
