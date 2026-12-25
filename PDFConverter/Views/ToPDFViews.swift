import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import VisionKit

// MARK: - Photos / Scan → PDF

@MainActor
struct ImagesToPDFView: View {
    let kind: ConverterKind
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var pro: ProStore
    @State private var images: [UIImage] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var pageSize: PageSize = .a4
    @State private var margin: MarginOption = .small
    @State private var name = ""
    @State private var showScanner = false
    @State private var didAutoScan = false
    @State private var loadingPhotos = false
    @State private var photoProblem: String?
    @State private var showPaywall = false

    private var canScan: Bool { VNDocumentCameraViewController.isSupported }
    static let scannerProblem = "The scanner couldn’t finish. Check that PDF Converter may use the camera in Settings, or choose photos instead."

    var body: some View {
        ConverterScaffold(kind: kind, ready: !images.isEmpty && !loadingPhotos, actionTitle: "Create PDF", run: convert) {
            pagesCard
            optionsCard
            if !pro.isPro { watermarkCard }
        }
        .onChange(of: pickerItems) { _, items in loadPhotos(items) }
        .addProblemAlert($photoProblem)
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScanner(onFail: {
                showScanner = false
                // An alert can’t open while the camera screen is still closing.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { photoProblem = Self.scannerProblem }
            }) { scanned in
                showScanner = false
                images += scanned.map { ConvertEngine.prepared($0) }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .onAppear {
            if kind == .scanToPDF && canScan && images.isEmpty && !didAutoScan {
                didAutoScan = true
                showScanner = true
            }
        }
    }

    private var pagesCard: some View {
        OptionCard("Pages (\(images.count))") {
            if images.isEmpty {
                EmptyInput(text: loadingPhotos ? "Loading photos…" : "No pages yet", systemName: "photo.badge.plus", identifier: "noPages")
            } else {
                pageStrip
            }
            HStack(spacing: 12) {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 50, matching: .images) {
                    ActionTile(systemName: "photo.on.rectangle", title: "Photos")
                }
                .disabled(loadingPhotos) // a second choice would mix with the one still loading
                .opacity(loadingPhotos ? 0.45 : 1)
                .accessibilityLabel("Choose Photos")
                .accessibilityIdentifier("choosePhotosButton")
                if kind == .scanToPDF || canScan {
                    Button { showScanner = true } label: {
                        ActionTile(systemName: "camera.viewfinder", title: "Camera")
                    }
                    .disabled(!canScan)
                    .opacity(canScan ? 1 : 0.45)
                    .accessibilityLabel("Scan with Camera")
                    .accessibilityIdentifier("scanButton")
                }
            }
            .buttonStyle(.plain)
            if kind == .scanToPDF && !canScan {
                Text("Camera scanning isn't available on this device. You can still choose photos.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var pageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(images.enumerated()), id: \.offset) { index, image in pageThumb(index, image) }
            }
            .padding(.vertical, 4)
        }
        .accessibilityIdentifier("pageStrip")
    }

    private func pageThumb(_ index: Int, _ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable().scaledToFill()
            .frame(width: 84, height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) {
                Button { if images.indices.contains(index) { images.remove(at: index) } } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white, Color.black.opacity(0.6))
                        .frame(width: 44, height: 44, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel("Remove page \(index + 1)")
            }
            .overlay(alignment: .bottomLeading) {
                Text("\(index + 1)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Kit.blue, in: Circle())
                    .padding(5)
            }
    }

    private var optionsCard: some View {
        OptionCard("Options") {
            PagePreview(image: images.first, pageSize: pageSize, margin: margin)
            OptionPicker(title: "Page size", options: PageSize.allCases, selection: $pageSize, identifier: "pageSizePicker") { $0.rawValue }
            OptionPicker(title: "Margins", options: MarginOption.allCases, selection: $margin, identifier: "marginPicker") { $0.rawValue }
            TextField("File name (optional)", text: $name)
                .accessibilityIdentifier("fileNameField")
                .fieldBox()
        }
    }

    private var watermarkCard: some View {
        Button { showPaywall = true } label: {
            HStack(spacing: 13) {
                KitIconBox(systemName: "checkmark.seal.fill", solid: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remove the watermark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                    Text("Free PDFs show a small “\(ConvertEngine.watermarkText)” label.")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                ProBadge()
            }
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("removeWatermarkButton")
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        loadingPhotos = true
        Task { @MainActor in
            var failed = 0
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = autoreleasepool(invoking: { UIImage(data: data).map { ConvertEngine.prepared($0) } }) {
                    images.append(image)
                } else {
                    failed += 1
                }
            }
            pickerItems = []
            loadingPhotos = false
            if failed > 0 {
                let text = "\(failed == 1 ? "1 photo" : "\(failed) photos") couldn't be opened. If it is in iCloud, check your connection and try again."
                // The photo picker may still be closing.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { photoProblem = text }
            }
        }
    }

    private func convert(_ progress: JobProgress) async throws -> [Conversion] {
        let data = ConvertEngine.imagesToPDF(images, pageSize: pageSize, margin: margin.points, watermark: !pro.isPro)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? HistoryStore.defaultName(kind == .scanToPDF ? "Scan" : "Photos") : trimmed
        let note = "\(images.count) page\(images.count == 1 ? "" : "s") · \(pageSize.rawValue)" + (pro.isPro ? "" : " · watermark")
        return [try history.add(kind: kind, title: title, outputs: [ConversionOutput(ext: "pdf", data: data)], note: note)]
    }
}

/// The first page as it will come out: same layout maths as the converter, scaled down.
private struct PagePreview: View {
    let image: UIImage?
    let pageSize: PageSize
    let margin: MarginOption

    var body: some View {
        let layout = ConvertEngine.layout(imageSize: image?.size ?? CGSize(width: 900, height: 1200), pageSize: pageSize, margin: margin.points)
        let scale = min(150 / layout.page.width, 150 / layout.page.height)
        ZStack(alignment: .topLeading) {
            Color.white
            picture
                .frame(width: layout.image.width * scale, height: layout.image.height * scale)
                .offset(x: layout.image.minX * scale, y: layout.image.minY * scale)
        }
        .frame(width: layout.page.width * scale, height: layout.page.height * scale)
        .overlay(Rectangle().stroke(Color.black.opacity(0.10)))
        .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.vertical, 12)
        .background(Kit.tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var picture: some View {
        if let image {
            Image(uiImage: image).resizable()
        } else {
            ZStack {
                Kit.sky.opacity(0.35)
                Image(systemName: "photo").font(.title2).foregroundStyle(Color.white)
            }
        }
    }
}

// MARK: - Documents → PDF

@MainActor
struct FileToPDFView: View {
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var pro: ProStore
    @State private var files: [URL]
    @State private var batch = false
    @State private var paper: PageSize = .a4
    @State private var showImporter = false
    @State private var problem: String?

    static let types: [UTType] = {
        let exts = ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "txt", "csv", "md", "html", "htm"]
        var list: [UTType] = [.plainText, .rtf, .html, .commaSeparatedText]
        for ext in exts {
            if let t = UTType(filenameExtension: ext), !list.contains(t) { list.append(t) }
        }
        return list
    }()

    init(initial: URL? = nil) {
        _files = State(initialValue: initial.map { [$0] } ?? [])
    }

    var body: some View {
        ConverterScaffold(kind: .fileToPDF, ready: !files.isEmpty, jobs: files.count, run: convert) {
            documentCard
            OptionCard("Options") {
                OptionPicker(title: "Paper", options: PageSize.paperChoices, selection: $paper, identifier: "paperPicker") { $0.rawValue }
                ProToggle(title: "Batch convert", systemImage: "square.stack.3d.up", isOn: $batch, identifier: "batchToggle")
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.types, allowsMultipleSelection: batch && pro.isPro) { result in
            guard case .success(let urls) = result else { return }
            let added = InputFiles.importCopies(urls)
            if batch && pro.isPro { files += added.copies } else if let first = added.copies.first { files = [first] }
            guard let text = added.problem else { return }
            // Let the file browser close first, or the alert can't be shown.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { problem = text }
        }
        .addProblemAlert($problem)
        .onChange(of: batch) { _, on in if !on && files.count > 1 { files = Array(files.prefix(1)) } }
    }

    private var documentCard: some View {
        OptionCard(batch ? "Documents (\(files.count))" : "Document") {
            if files.isEmpty {
                EmptyInput(text: "No document selected", systemName: "doc.badge.plus", identifier: "noInput")
            }
            ForEach(Array(files.enumerated()), id: \.offset) { index, url in row(index, url) }
            Button { showImporter = true } label: {
                ActionTile(systemName: "folder", title: batch ? "Add Documents" : "Choose Document")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("browseFilesButton")
            Text("Also Numbers, Keynote and CSV.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ index: Int, _ url: URL) -> some View {
        HStack(spacing: 12) {
            FormatSheet(ext: url.pathExtension, width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(Bytes.string(Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { if files.indices.contains(index) { files.remove(at: index) } } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inputRow")
    }

    private func convert(_ progress: JobProgress) async throws -> [Conversion] {
        try await progress.each(files) { url in
            let data = try await ConvertEngine.fileToPDF(url, paper: paper.paper)
            try Task.checkCancellation()
            let pages = ConvertEngine.pageCount(data: data)
            return try history.add(kind: .fileToPDF, title: url.deletingPathExtension().lastPathComponent,
                                   outputs: [ConversionOutput(ext: "pdf", data: data)],
                                   note: "From .\(url.pathExtension.lowercased()) · \(pages) page\(pages == 1 ? "" : "s")")
        }
    }
}

// MARK: - Web page → PDF

@MainActor
struct WebToPDFView: View {
    @EnvironmentObject var history: HistoryStore
    @State private var address = ""
    @State private var paper: PageSize = .a4

    var body: some View {
        ConverterScaffold(kind: .webToPDF, ready: ConvertEngine.normalizedWebURL(address) != nil, run: convert) {
            OptionCard("Web address") {
                HStack(spacing: 10) {
                    Image(systemName: "globe").foregroundStyle(Kit.blue).accessibilityHidden(true)
                    TextField("example.com/article", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .frame(minHeight: 48)
                        .accessibilityIdentifier("urlField")
                }
                .fieldBox()
                if UIPasteboard.general.hasURLs {
                    Button {
                        if let url = UIPasteboard.general.url { address = url.absoluteString }
                    } label: {
                        ActionTile(systemName: "doc.on.clipboard", title: "Paste Link")
                    }
                    .buttonStyle(.plain)
                }
                Text("The page is downloaded straight from the website — this is the only converter that uses the internet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            OptionCard("Options") {
                OptionPicker(title: "Paper", options: PageSize.paperChoices, selection: $paper, identifier: "paperPicker") { $0.rawValue }
            }
        }
    }

    private func convert(_ progress: JobProgress) async throws -> [Conversion] {
        guard let url = ConvertEngine.normalizedWebURL(address) else { throw ConvertError.badURL }
        let size = paper.paper
        let tall = try await WebPDFRenderer().render(.web(url), width: size.width)
        try Task.checkCancellation()
        let data = ConvertEngine.paginate(tall, aspect: size.height / size.width)
        let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host ?? "Web Page"
        let pages = ConvertEngine.pageCount(data: data)
        return [try history.add(kind: .webToPDF, title: host, outputs: [ConversionOutput(ext: "pdf", data: data)],
                                note: "\(pages) page\(pages == 1 ? "" : "s") · \(url.absoluteString)")]
    }
}

// MARK: - Text → PDF

@MainActor
struct TextToPDFView: View {
    @EnvironmentObject var history: HistoryStore
    @State private var title = ""
    @State private var text = ""
    @State private var fontSize: Double = 13
    @State private var paper: PageSize = .a4
    @FocusState private var editing: Bool

    private var wordCount: Int { text.split { $0 == " " || $0 == "\n" }.count }

    var body: some View {
        ConverterScaffold(kind: .textToPDF, ready: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, run: convert) {
            OptionCard("Text") {
                TextField("Optional title", text: $title)
                    .font(.headline)
                    .focused($editing)
                    .frame(minHeight: 48)
                    .accessibilityIdentifier("textTitleField")
                    .fieldBox()
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .frame(height: 220)
                    .focused($editing)
                    .accessibilityIdentifier("textBody")
                    .padding(8)
                    .background(Kit.page, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack {
                    Text("\(wordCount) words").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    if UIPasteboard.general.hasStrings {
                        Button {
                            if let s = UIPasteboard.general.string { text += (text.isEmpty ? "" : "\n") + s }
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Kit.blue)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            OptionCard("Options") {
                OptionPicker(title: "Paper", options: PageSize.paperChoices, selection: $paper, identifier: "paperPicker") { $0.rawValue }
                Stepper("Font size: \(Int(fontSize)) pt", value: $fontSize, in: 9...24, step: 1)
                    .font(.subheadline)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editing = false }
                    .accessibilityIdentifier("keyboardDone")
            }
        }
    }

    private func convert(_ progress: JobProgress) async throws -> [Conversion] {
        let attributed = ConvertEngine.note(title: title, body: text, fontSize: CGFloat(fontSize))
        let data = ConvertEngine.textToPDF(attributed, paper: paper.paper)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let pages = ConvertEngine.pageCount(data: data)
        return [try history.add(kind: .textToPDF, title: trimmed.isEmpty ? HistoryStore.defaultName("Note") : trimmed,
                                outputs: [ConversionOutput(ext: "pdf", data: data)],
                                note: "\(pages) page\(pages == 1 ? "" : "s") · \(paper.rawValue)")]
    }
}

// MARK: - Camera scanner

/// Apple's document camera: auto edge detection, perspective correction, multi-page.
struct DocumentScanner: UIViewControllerRepresentable {
    /// The camera gave up (no access, no room for the pictures). Cancelling is not a failure.
    var onFail: () -> Void = {}
    let onFinish: ([UIImage]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish, onFail: onFail) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([UIImage]) -> Void
        let onFail: () -> Void
        init(onFinish: @escaping ([UIImage]) -> Void, onFail: @escaping () -> Void) {
            self.onFinish = onFinish
            self.onFail = onFail
        }

        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onFinish((0..<scan.pageCount).map(scan.imageOfPage(at:)))
        }

        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { onFinish([]) }

        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { onFail() }
    }
}
