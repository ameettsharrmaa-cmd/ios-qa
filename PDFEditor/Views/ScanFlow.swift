import SwiftUI

/// Scanning from the first photo to the finished PDF: after every photo the page is shown with Edit, Save and Share.
struct ScanFlow: View {
    let onClose: () -> Void
    /// Opens the scan in the editor.
    let onEdit: (URL) -> Void
    /// The scan is in My PDFs and the user is finished.
    let onDone: () -> Void

    @EnvironmentObject var library: LibraryStore
    @State private var pages: [ScanPage] = []
    @State private var shown: UUID?
    @State private var camera = true
    /// The page a new photo takes the place of.
    @State private var replacing: UUID?
    @State private var busy = false
    @State private var cropping: ScanPage?
    @State private var saved: URL?
    @State private var changed = true
    @State private var saving: ExportFile?
    @State private var sharing: ExportFile?
    @State private var askDiscard = false
    @State private var problem = false
    @State private var toast: String?

    private var index: Int { pages.firstIndex { $0.id == shown } ?? 0 }

    var body: some View {
        ZStack {
            review
            if camera {
                ScanCameraView(onPhoto: take, onClose: closeCamera)
            }
            if busy {
                Color.black.opacity(0.3).ignoresSafeArea()
                ProgressView("Making the page clear\u{2026}")
                    .padding(22)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .alert("The scan could not be saved", isPresented: $problem) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check the free space on your iPhone.")
        }
    }

    // MARK: The page with everything you can do

    private var review: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $shown) {
                    ForEach(pages) { page in
                        Image(uiImage: page.picture)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .tag(Optional(page.id))
                            .accessibilityLabel("Scanned page")
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .accessibilityIdentifier("scanPages")
                Text("Page \(min(index + 1, max(pages.count, 1))) of \(max(pages.count, 1))")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Kit.blue)
                    .padding(.horizontal, 11).padding(.vertical, 5)
                    .background(Kit.tint, in: Capsule())
                    .padding(.bottom, 10)
                    .accessibilityIdentifier("scanCount")
                tray
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if saved != nil && !changed { onClose() } else { askDiscard = true } }
                        .accessibilityIdentifier("scanCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { if keep() != nil { Haptics.success(); onDone() } }
                        .accessibilityIdentifier("scanDone")
                }
            }
            .confirmationDialog("Close without saving?", isPresented: $askDiscard, titleVisibility: .visible) {
                Button("Delete Scan", role: .destructive, action: onClose)
                Button("Keep Scan", role: .cancel) {}
            }
        }
        .toast($toast)
        .sheet(item: $cropping) { page in
            ScanCropView(photo: page.photo, corners: page.corners) { corners in change(page.id) { $0.corners = corners } }
        }
        .sheet(item: $saving) { file in
            SaveToPicker(files: [file.url]) { _ in
                saving = nil
                Haptics.success()
                toast = "Saved"
            }
            .ignoresSafeArea()
        }
        .sheet(item: $sharing) { file in ShareSheet(items: [file.url]) }
    }

    private var tray: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                tool("Add Page", "plus", id: "scanAdd") { replacing = nil; camera = true }
                tool("Crop", "crop", id: "scanCrop") { if pages.indices.contains(index) { cropping = pages[index] } }
                tool("Rotate", "rotate.right", id: "scanRotate") { change(shown) { $0.quarterTurns += 1 } }
                Menu {
                    Picker("Look", selection: Binding(get: { pages.indices.contains(index) ? pages[index].look : .clean },
                                                      set: { look in change(shown) { $0.look = look } })) {
                        ForEach(ScanLook.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: { toolLabel("Filter", "camera.filters") }
                    .accessibilityIdentifier("scanFilter")
                tool("Retake", "camera", id: "scanRetake") { replacing = shown; camera = true }
                tool("Delete", "trash", id: "scanDelete", run: deletePage)
            }
            HStack(spacing: 10) {
                Button { if let url = keep() { onEdit(url) } } label: { Label("Edit", systemImage: "pencil") }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("scanEdit")
                Button { if let url = keep() { saving = ExportFile(url: url) } } label: { Label("Save", systemImage: "folder") }
                    .buttonStyle(KitSecondaryButtonStyle())
                    .accessibilityLabel("Save to Files")
                    .accessibilityIdentifier("scanSave")
                Button { if let url = keep() { sharing = ExportFile(url: url) } } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(KitSecondaryButtonStyle())
                    .accessibilityIdentifier("scanShare")
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 16)
        }
        .padding(.top, 14)
        .padding(.bottom, 8)
        .disabled(pages.isEmpty || busy)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .fill(Kit.card)
                .shadow(color: .black.opacity(0.08), radius: 10, y: -3)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func tool(_ title: String, _ icon: String, id: String, run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: { toolLabel(title, icon) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityIdentifier(id)
    }

    private func toolLabel(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 4) {
            KitIconBox(systemName: icon, solid: false, size: 42)
            Text(title).font(.caption2).foregroundStyle(Color.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    // MARK: Work

    private func closeCamera() {
        if pages.isEmpty { onClose() } else { replacing = nil; camera = false }
    }

    private func take(_ photo: UIImage) {
        camera = false
        busy = true
        Task { @MainActor in
            let page = await ScanWork.page(from: photo)
            if let old = replacing, let i = pages.firstIndex(where: { $0.id == old }) { pages[i] = page } else { pages.append(page) }
            replacing = nil
            shown = page.id
            changed = true
            busy = false
            Haptics.success()
        }
    }

    private func change(_ id: UUID?, _ edit: (inout ScanPage) -> Void) {
        guard !busy, let i = pages.firstIndex(where: { $0.id == id }) else { return }
        var page = pages[i]
        edit(&page)
        busy = true
        let work = page
        Task { @MainActor in
            page.picture = await Task.detached(priority: .userInitiated) {
                ScanWork.render(work.photo, corners: work.corners, quarterTurns: work.quarterTurns, look: work.look)
            }.value
            if let now = pages.firstIndex(where: { $0.id == id }) { pages[now] = page }
            changed = true
            busy = false
        }
    }

    private func deletePage() {
        guard pages.indices.contains(index) else { return }
        let gone = index
        pages.remove(at: gone)
        changed = true
        if pages.isEmpty {
            shown = nil
            camera = true
        } else {
            shown = pages[min(gone, pages.count - 1)].id
        }
    }

    /// Writes the PDF into My PDFs. Done again only when something changed, and then into the same file.
    private func keep() -> URL? {
        if let saved, !changed { return saved }
        guard let data = Converters.pdf(fromPictures: pages.map(\.picture)) else { problem = true; return nil }
        if let saved {
            guard library.overwrite(saved, with: data) else { problem = true; return nil }
        } else {
            let stamp = Date().formatted(.dateTime.day().month(.abbreviated).hour().minute()).replacingOccurrences(of: ":", with: ".")
            guard let url = library.save(data, name: "Scan \(stamp)") else { problem = true; return nil }
            saved = url
        }
        changed = false
        return saved
    }
}

/// The photo with four corners to drag onto the corners of the paper.
struct ScanCropView: View {
    let photo: UIImage
    let onDone: (ScanCorners) -> Void
    @State private var corners: ScanCorners
    @State private var start: CGPoint?
    @Environment(\.dismiss) private var dismiss

    init(photo: UIImage, corners: ScanCorners, onDone: @escaping (ScanCorners) -> Void) {
        self.photo = photo
        self.onDone = onDone
        _corners = State(initialValue: corners)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                GeometryReader { geo in
                    let box = PDFOps.fitRect(for: photo.size, in: CGRect(origin: .zero, size: geo.size).insetBy(dx: 24, dy: 24))
                    ZStack {
                        Image(uiImage: photo).resizable().frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY)
                        Path { p in
                            p.addLines(corners.points.map { spot($0, in: box) })
                            p.closeSubpath()
                        }
                        .stroke(corners.isUsable ? Kit.blue : Color.gray, lineWidth: 3)
                        ForEach(0..<4, id: \.self) { i in
                            Circle()
                                .fill(Kit.blue)
                                .overlay(Circle().stroke(.white, lineWidth: 3))
                                .frame(width: 28, height: 28)
                                .frame(width: 60, height: 60)
                                .contentShape(Circle())
                                .position(spot(corners.points[i], in: box))
                                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                    .onChanged { g in
                                        let from = start ?? corners.points[i]
                                        if start == nil { start = from }
                                        corners.points[i] = CGPoint(x: min(max(from.x + g.translation.width / max(box.width, 1), 0), 1),
                                                                    y: min(max(from.y + g.translation.height / max(box.height, 1), 0), 1))
                                    }
                                    .onEnded { _ in start = nil })
                                .accessibilityLabel(["Top left corner", "Top right corner", "Bottom right corner", "Bottom left corner"][i])
                                .accessibilityIdentifier("cropCorner-\(i)")
                        }
                    }
                }
                Button("Whole Photo") { corners = .whole }
                    .font(.callout.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("cropWhole")
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Crop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDone(corners); dismiss() }.disabled(!corners.isUsable).accessibilityIdentifier("cropDone")
                }
            }
        }
        .interactiveDismissDisabled() // a drag on a corner must not pull the sheet down
    }

    private func spot(_ p: CGPoint, in box: CGRect) -> CGPoint { CGPoint(x: box.minX + p.x * box.width, y: box.minY + p.y * box.height) }
}
