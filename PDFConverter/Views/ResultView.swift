import SwiftUI
import PDFKit
import QuickLook

/// Shown after a conversion and when opening an item from Recent conversions.
@MainActor
struct ResultView: View {
    let id: UUID
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var router: Router
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var showPreview = false
    @State private var choosingPlace = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var showPaywall = false

    var body: some View {
        Group {
            if let c = history.item(id) {
                content(c)
            } else {
                KitEmpty(systemName: "questionmark.folder", title: "Conversion not found", message: "It may have been deleted.")
                    .frame(maxHeight: .infinity)
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Result")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(_ c: Conversion) -> some View {
        let urls = history.urls(for: c)
        ScrollView {
            VStack(spacing: 14) {
                summary(c, first: urls.first)
                ShareLink(items: urls) {
                    Label(urls.count > 1 ? "Share All (\(urls.count))" : "Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("shareButton")
                Button { choosingPlace = true } label: { Label("Save to\u{2026}", systemImage: "folder") }
                    .buttonStyle(KitSecondaryButtonStyle())
                    .accessibilityIdentifier("saveToButton")
                actions(c)
                fileList(urls)
                if !pro.isPro && !c.kind.countsTowardLimit { watermarkCard }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { router.path.removeAll() }
                    .accessibilityIdentifier("doneButton")
            }
        }
        .sheet(isPresented: $showPreview) {
            QuickLookPreview(urls: urls) { showPreview = false }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(isPresented: $choosingPlace) {
            SaveToPicker(files: urls) { _ in
                choosingPlace = false
                Haptics.success()
                router.flash("Saved")
            }
            .ignoresSafeArea()
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName)
                .accessibilityIdentifier("renameField")
            Button("Save") {
                history.rename(c, to: newName)
                router.flash("Renamed")
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(c.title)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                history.delete(c)
                Haptics.success()
                router.flash("Deleted")
                dismiss()
            }
            .accessibilityIdentifier("confirmDeleteButton")
        } message: {
            Text("The converted files will be removed from this iPhone. This can't be undone.")
        }
    }

    private func summary(_ c: Conversion, first: URL?) -> some View {
        VStack(spacing: 10) {
            FilePreviewThumb(url: first)
                .frame(height: 190)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 34))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Kit.blue, Color.white)
                        .padding(10)
                        .accessibilityLabel("Converted")
                }
                .onTapGesture { showPreview = true }
            Text(c.title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("resultTitle")
            Text([c.kind.title, c.note].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote)
                .multilineTextAlignment(.center)
                .opacity(0.94)
                .accessibilityIdentifier("resultNote")
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func actions(_ c: Conversion) -> some View {
        HStack(spacing: 10) {
            Button { showPreview = true } label: { ActionTile(systemName: "eye", title: "Preview") }
                .accessibilityIdentifier("previewButton")
            Button { newName = c.title; renaming = true } label: { ActionTile(systemName: "pencil", title: "Rename") }
                .accessibilityIdentifier("renameButton")
            Button { confirmDelete = true } label: { ActionTile(systemName: "trash", title: "Delete", tint: .red) }
                .accessibilityIdentifier("deleteButton")
        }
        .buttonStyle(.plain)
    }

    /// Lazy: a long PDF can give hundreds of page images.
    private func fileList(_ urls: [URL]) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            Text("Files (\(urls.count))").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(urls, id: \.self) { url in
                HStack(spacing: 12) {
                    FormatSheet(ext: url.pathExtension, width: 32)
                    Text(url.lastPathComponent).font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(Bytes.string(Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("resultFile")
            }
        }
        .kitCard(padding: 16)
    }

    private var watermarkCard: some View {
        Button { showPaywall = true } label: {
            HStack(spacing: 13) {
                KitIconBox(systemName: "crown.fill", solid: false)
                Text("Remove the watermark with Pro").font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Spacer(minLength: 0)
            }
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Large thumbnail of a result file: PDF first page, image, text snippet or a document icon.
@MainActor
struct FilePreviewThumb: View {
    let url: URL?
    @State private var image: UIImage?
    @State private var snippet: String?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.18))
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .padding(12)
            } else if let snippet {
                Text(snippet)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Color.black)
                    .frame(width: 126, height: 150, alignment: .topLeading)
                    .padding(8)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
            } else {
                FormatSheet(ext: url?.pathExtension ?? "", width: 112)
            }
        }
        .accessibilityIdentifier("resultPreview")
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { return }
        switch url.pathExtension.lowercased() {
        case "pdf":
            image = PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 360, height: 480), for: .mediaBox)
        case "jpg", "jpeg", "png":
            if let full = UIImage(contentsOfFile: url.path) {
                image = ConvertEngine.downscaled(full, maxSide: 900)
            }
        case "txt":
            if let s = try? String(contentsOf: url, encoding: .utf8) { snippet = String(s.prefix(700)) }
        default:
            break
        }
    }
}

/// System Quick Look for any result (PDF, images, text, Word).
struct QuickLookPreview: UIViewControllerRepresentable {
    let urls: [URL]
    let onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(urls: urls) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        let done = onDone
        controller.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in done() })
        return UINavigationController(rootViewController: controller)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let urls: [URL]
        init(urls: [URL]) { self.urls = urls }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { urls.count }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            urls[index] as NSURL
        }
    }
}
