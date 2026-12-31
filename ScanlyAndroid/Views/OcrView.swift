import SwiftUI
import PDFKit
import PhotosUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct OcrView: View {
    /// Started from a document of the app: its pages are read at once.
    var startDoc: Int64?
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var picture: UIImage?
    @State private var text: String?
    @State private var working = false
    @State private var error: String?
    /// The pages that were read: one for a picture, every page for a PDF.
    @State private var pages: [UIImage] = []
    @State private var sourceName = "Scan"
    @State private var fromPdf = false
    /// The pages came from a document of the app, not from a PDF in Files.
    @State private var fromDoc = false
    @State private var started = false
    @State private var showFiles = false
    @State private var progressText = "Recognizing text…"
    @State private var editing = false
    @State private var edited = ""
    @State private var saving = false

    /// At most this many pages of a PDF are read.
    static let maxPdfPages = 40

    private var pickTitle: String { picture == nil || fromPdf ? "Pick an image" : "Pick another image" }
    private var pdfTitle: String { fromPdf && !fromDoc ? "Pick another PDF" : "Pick a PDF" }
    /// The text as it stands: the edited one while editing.
    private var currentText: String { editing ? edited : (text ?? "") }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Extract text", onBack: { router.pop() })
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    pickCard
                    progress
                    errorText
                    result
                    Text("Tip: good light gives cleaner text.")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, Metrics.side)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
        }
        .screenFrame()
        .task { await readDocument() }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            load(item)
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [UTType.pdf]) { result in
            if case .success(let url) = result { loadPdf(url) }
        }
    }

    /// The picked picture (or an empty frame) beside the button that picks one.
    private var pickCard: some View {
        HStack(spacing: 16) {
            preview
            VStack(alignment: .leading, spacing: 2) {
                Text(picture == nil ? "Image or PDF" : (fromDoc ? "Your document" : (fromPdf ? "Picked PDF" : "Picked image")))
                    .font(Typo.meta)
                    .foregroundStyle(Palette.ink2)
                Text(sizeText)
                    .font(Typo.heading)
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
                Button {
                    pick()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "photo")
                            .font(.system(size: 15, weight: .semibold))
                        Text(pickTitle)
                            .font(Typo.font(14, .bold))
                    }
                }
                .buttonStyle(SoftButtonStyle(height: 44, wide: false))
                .padding(.top, 10)
                .accessibilityLabel(pickTitle)
                .accessibilityIdentifier("ocrPick")
                Button {
                    pickPdf()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.richtext")
                            .font(.system(size: 15, weight: .semibold))
                        Text(pdfTitle)
                            .font(Typo.font(14, .bold))
                    }
                }
                .buttonStyle(SoftButtonStyle(height: 44, wide: false))
                .padding(.top, 6)
                .accessibilityLabel(pdfTitle)
                .accessibilityIdentifier("ocrPickPdf")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 144)
        .cardSurface()
    }

    /// "800 × 1100 px" for the picked picture.
    private var sizeText: String {
        guard let picture else { return "Choose a file" }
        if fromPdf { return pages.count == 1 ? "1 page" : "\(pages.count) pages" }
        let size = ImageFilters.pixelSize(of: picture)
        return "\(Int(size.width)) × \(Int(size.height)) px"
    }

    @ViewBuilder
    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.corner)
        if let picture {
            Image(uiImage: picture)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 86, height: 114)
                .clipShape(shape)
                .overlay(shape.stroke(Palette.line, lineWidth: 1))
                .accessibilityLabel("Selected image")
                .accessibilityIdentifier("ocrImage")
        } else {
            Image(systemName: "photo")
                .font(.system(size: 26))
                .foregroundStyle(Palette.faint)
                .frame(width: 86, height: 114)
                .background(Palette.line, in: shape)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var progress: some View {
        if working {
            HStack(spacing: 12) {
                ProgressView()
                    .tint(Palette.blue)
                Text(progressText)
                    .font(Typo.rowLabel)
                    .foregroundStyle(Palette.ink)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    @ViewBuilder
    private var errorText: some View {
        if let error {
            Text(error)
                .font(Typo.rowLabel)
                .foregroundStyle(Palette.danger)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
                .accessibilityIdentifier("ocrError")
        }
    }

    /// "4 lines": how many lines of text were found.
    private func linesText(_ text: String) -> String {
        let count: Int = text.split(whereSeparator: { $0.isNewline }).count
        return count == 1 ? "1 line" : "\(count) lines"
    }

    @ViewBuilder
    private var result: some View {
        if let text {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Recognised text")
                        .font(Typo.heading)
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    TagChip(text: linesText(text))
                        .accessibilityIdentifier("ocrLines")
                }
                if editing {
                    TextEditor(text: $edited)
                        .font(Typo.rowLabel)
                        .foregroundStyle(Palette.ink)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 220)
                        .background(Palette.blueTint, in: RoundedRectangle(cornerRadius: Metrics.corner))
                        .overlay(RoundedRectangle(cornerRadius: Metrics.corner).stroke(Palette.blue, lineWidth: 1.5))
                        .padding(.top, 10)
                        .accessibilityLabel("Edit the recognised text")
                        .accessibilityIdentifier("ocrEditor")
                } else {
                    Text(text)
                        .font(Typo.rowLabel)
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardSurface()
                        .padding(.top, 10)
                        .accessibilityIdentifier("ocrText")
                }
                Button {
                    savePdf()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.doc.fill")
                        Text(saving ? "Making PDF…" : "Save searchable PDF")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(height: 52, font: Typo.buttonSmall))
                .disabled(saving || pages.isEmpty)
                .padding(.top, 14)
                .accessibilityLabel("Save searchable PDF")
                .accessibilityIdentifier("ocrSavePdf")
                Text("The PDF looks the same, and its words can be searched, selected and copied.")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.leading)
                    .padding(.top, 6)
                HStack(spacing: 10) {
                    Button {
                        if editing {
                            self.text = edited
                            editing = false
                        } else {
                            edited = text
                            editing = true
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: editing ? "checkmark" : "pencil")
                            Text(editing ? "Done" : "Edit")
                        }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityLabel(editing ? "Done editing" : "Edit text")
                    .accessibilityIdentifier("ocrEdit")
                    Button {
                        overlays.copyToClipboard(currentText)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.on.doc")
                            Text("Copy")
                        }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityLabel("Copy")
                    .accessibilityIdentifier("ocrCopy")
                    Button {
                        overlays.share = ShareUtils.textRequest(currentText)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.up")
                            Text("Share")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 50, font: Typo.buttonSmall))
                    .accessibilityLabel("Share")
                    .accessibilityIdentifier("ocrShare")
                }
                .padding(.top, 14)
            }
            .padding(16)
            .cardSurface()
        }
    }

    private func pick() {
        if LaunchSetup.sampleScan {
            recognize(SampleContent.invoicePage())
        } else {
            showPhotos = true
        }
    }

    private func load(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task { @MainActor in
            let data = try? await item.loadTransferable(type: Data.self)
            photoItem = nil
            if let data { recognize(data) }
        }
    }

    private func readDocument() async {
        guard let startDoc, !started else { return }
        started = true
        let files: [URL] = repo.pagesFor(startDoc).prefix(OcrView.maxPdfPages).map { repo.fileURL($0) }
        let name: String = repo.doc(startDoc)?.name ?? "Scan"
        let images: [UIImage] = await Task.detached(priority: .userInitiated) { () -> [UIImage] in
            files.compactMap { UIImage(contentsOfFile: $0.path) }
        }.value
        // Another file was picked meanwhile.
        guard picture == nil, !working else { return }
        if images.isEmpty {
            fail("This document has no pages yet")
        } else {
            readPages(images, name: name, document: true)
        }
    }

    private func pickPdf() {
        if LaunchSetup.sampleScan {
            // An invented three-page scan stands in for the Files picker.
            let sample: [UIImage] = SampleContent.scanPages().compactMap { UIImage(data: $0) }
            readPages(sample, name: "Sample scan")
        } else {
            showFiles = true
        }
    }

    /// Opens the picked PDF, turns its pages into pictures and reads them.
    private func loadPdf(_ url: URL) {
        let scoped: Bool = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let doc = PDFDocument(data: data) else {
            fail("This PDF could not be opened")
            return
        }
        if doc.isLocked {
            fail("This PDF is locked with a password")
            return
        }
        let count: Int = min(doc.pageCount, OcrView.maxPdfPages)
        if count == 0 {
            fail("This PDF has no pages")
            return
        }
        let name: String = url.deletingPathExtension().lastPathComponent
        working = true
        progressText = "Opening PDF…"
        error = nil
        text = nil
        editing = false
        Task { @MainActor in
            let rendered: [UIImage] = await Task.detached(priority: .userInitiated) { () -> [UIImage] in
                var out: [UIImage] = []
                for index in 0..<count {
                    guard let page = doc.page(at: index) else { continue }
                    let box = page.bounds(for: .mediaBox)
                    let longest: CGFloat = max(box.width, box.height, 1)
                    let scale: CGFloat = 1800 / longest
                    let size = CGSize(width: max(1, box.width * scale), height: max(1, box.height * scale))
                    out.append(page.thumbnail(of: size, for: .mediaBox))
                }
                return out
            }.value
            if rendered.isEmpty {
                working = false
                fail("This PDF could not be opened")
            } else {
                readPages(rendered, name: name)
            }
        }
    }

    private func fail(_ message: String) {
        picture = nil
        pages = []
        text = nil
        editing = false
        error = message
    }

    /// Reads every page of a PDF, one after the other, and joins the text.
    private func readPages(_ images: [UIImage], name: String, document: Bool = false) {
        fromDoc = document
        pages = images
        picture = images.first
        fromPdf = true
        sourceName = name
        text = nil
        editing = false
        error = nil
        working = true
        Task { @MainActor in
            var parts: [String] = []
            for (index, image) in images.enumerated() {
                progressText = "Reading page \(index + 1) of \(images.count)…"
                let found: String = (try? await OcrService.recognize(image)) ?? ""
                if !found.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(found) }
            }
            let joined: String = parts.joined(separator: "\n\n")
            Analytics.log("ocr_used", ["chars": "\(joined.count)", "pages": "\(images.count)"])
            text = joined.isEmpty ? nil : joined
            error = joined.isEmpty ? (document ? "No text found in this document" : "No text found in this PDF") : nil
            progressText = "Recognizing text…"
            working = false
        }
    }

    /// Writes the pages as a PDF with the invisible text layer and opens "choose where to save".
    private func savePdf() {
        let images: [UIImage] = pages
        if images.isEmpty { return }
        let baseName: String = "\(sourceName) searchable"
        let place = router.path
        saving = true
        Task { @MainActor in
            let result: URL? = await Task.detached(priority: .userInitiated) { () -> URL? in
                let store = ImageStore()
                let dir = store.exportDir().appendingPathComponent("ocr-\(UUID().uuidString)", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: dir) }
                var files: [URL] = []
                for (index, image) in images.enumerated() {
                    guard let data = image.jpegData(compressionQuality: 0.9) else { continue }
                    let file = dir.appendingPathComponent("page-\(index).jpg")
                    if (try? data.write(to: file, options: [.atomic])) != nil { files.append(file) }
                }
                return try? PdfService(store: store).exportDoc(imageFiles: files, baseName: baseName)
            }.value
            saving = false
            // Left this screen meanwhile: nothing may open over the next one.
            guard router.path == place else { return }
            if let result {
                overlays.saveToFiles(result)
            } else {
                overlays.showToast("The PDF could not be made", long: true)
            }
        }
    }

    private func recognize(_ data: Data) {
        guard let image = UIImage(data: data) else {
            picture = nil
            pages = []
            text = nil
            error = "Text recognition failed"
            return
        }
        picture = image
        pages = [image]
        fromPdf = false
        fromDoc = false
        sourceName = "Scan"
        editing = false
        text = nil
        error = nil
        working = true
        Task { @MainActor in
            do {
                let found = try await OcrService.recognize(image)
                Analytics.log("ocr_used", ["chars": "\(found.count)"])
                let blank: Bool = found.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                text = blank ? nil : found
                error = blank ? "No text found in this image" : nil
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
