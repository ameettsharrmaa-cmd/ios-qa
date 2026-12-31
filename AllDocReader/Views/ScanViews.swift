import PhotosUI
import SwiftUI
import UIKit

/// Pick from the photo library and / or take photos, then combine them into a single PDF.
@MainActor
struct ImageToPdfView: View {
    @EnvironmentObject private var app: AppModel

    /// The chosen pictures, as files in the scratch folder.
    @State private var images: [URL] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var creating = false
    @State private var result: URL?
    @State private var resultCount = 0
    @State private var error: String?
    @State private var showCamera = false

    private let columns: [GridItem] = [
        GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Image → PDF", color: Pal.xlsxGreen, titleSize: 16, onBack: { app.imageToPdfBack() })
            content
                .screenBackground()
                .overlay(alignment: .bottom) { errorText }
            bottomBar
        }
        .background(Pal.surfaceWhite)
        .onAppear { takeGalleryPictures() }
        .onChange(of: pickerItems) { _, items in loadPhotos(items) }
        .fullScreenCover(isPresented: $showCamera) {
            SystemCameraPicker { image in
                showCamera = false
                if let image { add(image) }
            }
            .ignoresSafeArea()
        }
        .alert("PDF created", isPresented: resultShown) {
            Button("Open") {
                if let file = result { app.openDocument(file) }
                result = nil
            }
            Button("Share") {
                if let file = result { app.share(file) }
                result = nil
            }
        } message: {
            Text("Your \(resultCount)-image PDF is ready.")
        }
    }

    private var resultShown: Binding<Bool> {
        Binding(get: { result != nil }, set: { if !$0 { result = nil } })
    }

    @ViewBuilder private var content: some View {
        if images.isEmpty {
            VStack(spacing: 0) {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 44)).foregroundStyle(Pal.textHint)
                Text("Add photos from your gallery or camera")
                    .font(.system(size: 13))
                    .foregroundStyle(Pal.textSecondary)
                    .padding(.top, 10)
                    .accessibilityIdentifier("imagesEmpty")
                Text("They'll be combined into one PDF, in order.").font(.system(size: 11)).foregroundStyle(Pal.textHint)
            }
            .padding(24)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(images, id: \.self) { url in
                        thumbnail(url)
                    }
                }
                .padding(10)
            }
        }
    }

    private func thumbnail(_ url: URL) -> some View {
        ScanThumbnail(url: url)
            .frame(height: 120)
            .frame(maxWidth: .infinity)
            .background(Pal.surfaceGray)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                Button { images.removeAll { $0 == url } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.black.opacity(0.67)))
                        .padding(4)
                        .frame(width: 44, height: 44, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove")
                .accessibilityIdentifier("imageRemove")
            }
    }

    @ViewBuilder private var errorText: some View {
        if let error {
            Text("Error: \(error)").font(.system(size: 12)).foregroundStyle(Pal.pdfRed).padding(8).accessibilityIdentifier("imagesError")
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            gallery
            OutlineButton(title: "Camera", symbol: "camera.fill", id: "imagesCamera") { camera() }
            Spacer(minLength: 0)
            Button { create() } label: {
                Group {
                    if creating {
                        ProgressView().tint(Color.white)
                    } else {
                        Text("Create PDF (\(images.count))").font(.system(size: 14, weight: .medium)).lineLimit(1)
                    }
                }
                .foregroundStyle(images.isEmpty ? Pal.textHint : Color.white)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .background(Capsule().fill(images.isEmpty || creating ? Pal.borderGray : Pal.xlsxGreen))
            }
            .buttonStyle(.plain)
            .disabled(images.isEmpty || creating)
            .accessibilityIdentifier("imagesCreate")
        }
        .padding(12)
        .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
    }

    /// The photo library. With `-mockPicker` (tests) the picture files of the app's folder stand in for it.
    @ViewBuilder private var gallery: some View {
        if LaunchSetup.mockPicker {
            OutlineButton(title: "Gallery", symbol: "photo.on.rectangle", id: "imagesGallery") {
                app.pick(title: "Gallery", extensions: LaunchSetup.pictureExtensions, multiple: true) { urls in
                    for url in urls where !images.contains(url) { images.append(url) }
                }
            }
        } else {
            PhotosPicker(selection: $pickerItems, maxSelectionCount: 20, matching: .images) {
                HStack(spacing: 6) {
                    Image(systemName: "photo.on.rectangle").font(.system(size: 15))
                    Text("Gallery").font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(Pal.docxBlue)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(Capsule().stroke(Pal.textHint, lineWidth: 1))
            }
            .accessibilityIdentifier("imagesGallery")
        }
    }

    /// The pictures chosen with "From Gallery" on Home.
    private func takeGalleryPictures() {
        if app.galleryPictures.isEmpty { return }
        images.append(contentsOf: app.galleryPictures)
        app.galleryPictures = []
    }

    private func add(_ image: UIImage) {
        if let url = ScanEngine.saveJPEG(image, prefix: "capture_\(images.count + 1)") { images.append(url) }
    }

    private func camera() {
        if LaunchSetup.sampleScan {
            add(ScanEngine.samplePage(images.count + 1))
        } else if UIImagePickerController.isSourceTypeAvailable(.camera) {
            showCamera = true
        } else {
            app.showToast("Camera is not available on this device.")
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        pickerItems = []
        Task {
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    add(image)
                }
            }
        }
    }

    private func create() {
        error = nil
        creating = true
        let list = images
        Task {
            do {
                let file = try await Background.run { try ImageToPDF.create(imageURLs: list, outName: "images_\(AppPaths.now()).pdf") }
                resultCount = list.count
                result = file
            } catch {
                self.error = error.localizedDescription
            }
            creating = false
        }
    }
}

/// A small picture of an image file.
@MainActor
struct ScanThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.white
            }
        }
        .task(id: url) {
            if let full = UIImage(contentsOfFile: url.path) {
                image = ScanEngine.normalized(full, maxDimension: 360)
            }
        }
    }
}

/// Crop and enhance one captured page: four corner handles mark the document, a filter row cleans it up.
@MainActor
struct CropScanView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: ScannerViewModel

    @State private var source: UIImage?
    @State private var preview: UIImage?
    @State private var failed = false
    @State private var filter: ScanEngine.Filter = .auto
    // Corner handles, in pixels of the source picture.
    @State private var tl: CGPoint = .zero
    @State private var tr: CGPoint = .zero
    @State private var br: CGPoint = .zero
    @State private var bl: CGPoint = .zero
    @State private var dragStart: CGPoint?

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Crop & enhance", titleSize: 16, onBack: { back() }, actions: {
                BarTextButton(title: "Apply", id: "cropApply") { apply() }
            })
            GeometryReader { proxy in
                canvas(in: proxy.size)
            }
            .background(Color(hex: 0x222222))
            filterRow
        }
        .background(Color(hex: 0x222222))
        .task { load() }
    }

    private func back() {
        vm.cancelCapture()
        app.screen = .cameraScan
    }

    private func load() {
        guard let url = vm.pendingCapture, let image = UIImage(contentsOfFile: url.path) else {
            failed = true
            return
        }
        let upright = ScanEngine.normalized(image, maxDimension: 2000)
        let w = upright.size.width
        let h = upright.size.height
        tl = CGPoint(x: w * 0.08, y: h * 0.08)
        tr = CGPoint(x: w * 0.92, y: h * 0.08)
        br = CGPoint(x: w * 0.92, y: h * 0.92)
        bl = CGPoint(x: w * 0.08, y: h * 0.92)
        source = upright
        preview = ScanEngine.applyFilter(upright, filter)
    }

    private func setFilter(_ value: ScanEngine.Filter) {
        filter = value
        if let source { preview = ScanEngine.applyFilter(source, value) }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    private func apply() {
        guard let source else { return }
        let outW: Int = max(Int(((CropScanView.distance(tl, tr) + CropScanView.distance(bl, br)) / 2).rounded()), 1)
        let outH: Int = max(Int(((CropScanView.distance(tl, bl) + CropScanView.distance(tr, br)) / 2).rounded()), 1)
        let cropped = ScanEngine.cropQuad(source, tl: tl, tr: tr, br: br, bl: bl, outW: outW, outH: outH)
        let enhanced = ScanEngine.applyFilter(cropped, filter)
        guard let url = ScanEngine.saveJPEG(enhanced) else { return }
        vm.addCroppedPage(url)
        app.screen = .scanResult
    }

    @ViewBuilder private func canvas(in box: CGSize) -> some View {
        if let source, let preview {
            let iw: CGFloat = max(source.size.width, 1)
            let ih: CGFloat = max(source.size.height, 1)
            let scale: CGFloat = min(box.width / iw, box.height / ih)
            let offX: CGFloat = (box.width - iw * scale) / 2
            let offY: CGFloat = (box.height - ih * scale) / 2
            ZStack(alignment: .topLeading) {
                Image(uiImage: preview)
                    .resizable()
                    .frame(width: iw * scale, height: ih * scale)
                    .offset(x: offX, y: offY)
                    .accessibilityLabel("Page")
                    .accessibilityIdentifier("cropPage")
                Path { path in
                    let points = [tl, tr, br, bl].map { CGPoint(x: offX + $0.x * scale, y: offY + $0.y * scale) }
                    path.addLines(points)
                    path.closeSubpath()
                }
                .stroke(Pal.docxBlue, lineWidth: 2)
                handle($tl, name: "tl", scale: scale, offX: offX, offY: offY, iw: iw, ih: ih)
                handle($tr, name: "tr", scale: scale, offX: offX, offY: offY, iw: iw, ih: ih)
                handle($br, name: "br", scale: scale, offX: offX, offY: offY, iw: iw, ih: ih)
                handle($bl, name: "bl", scale: scale, offX: offX, offY: offY, iw: iw, ih: ih)
            }
            .frame(width: box.width, height: box.height, alignment: .topLeading)
        } else if failed {
            Text("Could not load image")
                .foregroundStyle(Color.white)
                .frame(width: box.width, height: box.height)
                .accessibilityIdentifier("cropFailed")
        } else {
            ProgressView().tint(Color.white).frame(width: box.width, height: box.height)
        }
    }

    /// A draggable corner handle.
    private func handle(_ point: Binding<CGPoint>, name: String, scale: CGFloat, offX: CGFloat, offY: CGFloat,
                        iw: CGFloat, ih: CGFloat) -> some View {
        let size: CGFloat = 44
        return Circle()
            .fill(Color.white.opacity(0.4))
            .frame(width: size, height: size)
            .overlay(Circle().fill(Color.white).frame(width: 12, height: 12))
            .contentShape(Circle())
            .offset(x: offX + point.wrappedValue.x * scale - size / 2, y: offY + point.wrappedValue.y * scale - size / 2)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        let start = dragStart ?? point.wrappedValue
                        if dragStart == nil { dragStart = start }
                        let x: CGFloat = min(max(start.x + value.translation.width / max(scale, 0.0001), 0), iw)
                        let y: CGFloat = min(max(start.y + value.translation.height / max(scale, 0.0001), 0), ih)
                        point.wrappedValue = CGPoint(x: x, y: y)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityLabel("Corner \(name)")
            .accessibilityIdentifier("cropHandle-\(name)")
    }

    private var filterRow: some View {
        HStack(spacing: 8) {
            ForEach([ScanEngine.Filter.auto, .grayscale, .bw, .original], id: \.self) { value in
                Button { setFilter(value) } label: {
                    Text(value.label)
                        .font(.system(size: 13))
                        .foregroundStyle(filter == value ? Pal.docxBlue : Pal.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(filter == value ? Pal.fillBlue : Pal.surfaceGray))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("filter-\(value.rawValue)")
                .accessibilityAddTraits(filter == value ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
    }
}

/// Review the scanned pages and export them. "Save Word" reads the text of the pages (approximate) and puts
/// the page picture in when no text is found.
@MainActor
struct ScanResultView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: ScannerViewModel

    @State private var name = "Scan \((Clock.nowMs() / 1000) % 100000)"

    private var canExport: Bool { !vm.busy && !vm.pages.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Review scan", titleSize: 16, onBack: { app.screen = .tools }, actions: {
                BarIcon(symbol: "camera.fill", label: "Add page", id: "scanAddPage") { app.screen = .cameraScan }
            })
            OutlinedField(placeholder: "File name", text: $name, symbol: "doc.text.fill", id: "scanName")
                .padding(12)
            pages
            exportPanel
        }
        .background(Pal.surfaceWhite)
        .overlay { if vm.busy { busyOverlay } }
    }

    private var pages: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(Array(vm.pages.enumerated()), id: \.element) { index, url in
                    pageRow(index, url)
                }
                if vm.pages.isEmpty { empty }
            }
            .padding(.horizontal, 12)
        }
        .frame(maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.viewfinder").font(.system(size: 50)).foregroundStyle(Pal.docxBlue.opacity(0.5))
            Text("No pages yet — tap the camera icon to scan.").foregroundStyle(Pal.textHint).accessibilityIdentifier("scanEmpty")
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }

    private func pageRow(_ index: Int, _ url: URL) -> some View {
        HStack(spacing: 0) {
            ScanThumbnail(url: url)
                .frame(width: 64, height: 84)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Text("Page \(index + 1)")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Pal.textPrimary)
                .padding(.leading, 12)
                .accessibilityIdentifier("scanPage-\(index + 1)")
            Spacer(minLength: 0)
            BarIcon(symbol: "chevron.up", label: "Up", id: "scanUp-\(index + 1)", tint: Pal.textPrimary, enabled: index > 0) { vm.moveUp(index) }
            BarIcon(symbol: "chevron.down", label: "Down", id: "scanDown-\(index + 1)", tint: Pal.textPrimary,
                    enabled: index < vm.pages.count - 1) { vm.moveDown(index) }
            BarIcon(symbol: "trash", label: "Remove", id: "scanRemove-\(index + 1)", tint: Pal.pdfRed) { vm.removePage(url) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Pal.surfaceGray))
    }

    private var exportPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                FilledButton(title: "Save PDF", symbol: "doc.richtext.fill", enabled: canExport, fullWidth: true, id: "scanSavePdf") {
                    vm.saveAsPdf(name)
                }
                FilledButton(title: "Save Word", symbol: "doc.text.fill", enabled: canExport, fullWidth: true, id: "scanSaveWord") {
                    Task { await vm.saveAsWord(name) }
                }
            }
            HStack(spacing: 8) {
                OutlineButton(title: "Edit text", symbol: "pencil", enabled: canExport, fullWidth: true, id: "scanEditText") {
                    Task {
                        if let url = await vm.saveAsWord(name) { app.editDocx(url) }
                    }
                }
                OutlineButton(title: "Share", symbol: "square.and.arrow.up", enabled: canExport, fullWidth: true, id: "scanShare") {
                    if let file = vm.pdfForShare(name) { app.share(file) }
                }
            }
            Text("OCR text is approximate — please proofread.").font(.system(size: 11)).foregroundStyle(Pal.textHint)
        }
        .padding(12)
        .background(Pal.surfaceWhite.shadow(color: Color.black.opacity(0.15), radius: 5, x: 0, y: -2).ignoresSafeArea(edges: .bottom))
    }

    private var busyOverlay: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            ProgressView().tint(Color.white).scaleEffect(1.4)
        }
        .accessibilityIdentifier("scanBusy")
    }
}
