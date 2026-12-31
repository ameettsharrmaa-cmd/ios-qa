import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Compress: pick one of the app's documents or a PDF from Files, choose how small, see the size before and
/// after, then save or share the smaller PDF. The original is left as it is.
@MainActor
struct CompressView: View {
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    @State private var chosenDoc: Int64?
    /// Started from a document: only that one is listed until another file is asked for.
    @State private var onlyDoc: Int64?
    /// A PDF picked from Files, copied into the app's export folder.
    @State private var pickedPdf: URL?
    @State private var pickedName = ""
    @State private var level = CompressLevel.balanced
    @State private var showFiles = false
    @State private var working = false
    @State private var result: CompressResult?

    init(startDoc: Int64? = nil) {
        _chosenDoc = State(initialValue: startDoc)
        _onlyDoc = State(initialValue: startDoc)
    }

    private var hasSource: Bool { chosenDoc != nil || pickedPdf != nil }

    var body: some View {
        let docs: [DocWithMeta] = repo.observeDocs(query: "").filter { onlyDoc == nil || $0.doc.id == onlyDoc }
        VStack(spacing: 0) {
            TopBar(title: "Compress PDF", onBack: { router.pop() })
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        StepTitle(number: "1", title: onlyDoc == nil ? "Choose a file" : "Your document")
                        if onlyDoc == nil { pickButton }
                        if let pickedPdf {
                            SourceRow(icon: "doc.richtext", name: pickedName,
                                      detail: "PDF from Files, \(PdfCompressor.sizeText(PdfCompressor.size(of: pickedPdf)))",
                                      selected: true, id: "compressPicked") {}
                        }
                        ForEach(docs) { item in
                            SourceRow(icon: "doc.text", name: item.doc.name, detail: ScanFormat.pagesText(item.pageCount),
                                      selected: chosenDoc == item.doc.id && pickedPdf == nil, id: "compressDoc") {
                                chosenDoc = item.doc.id
                                pickedPdf = nil
                                result = nil
                            }
                        }
                        if onlyDoc != nil { OtherFileButton(id: "compressOther") { onlyDoc = nil } }
                        if docs.isEmpty && pickedPdf == nil {
                            Text("No scans yet. Pick a PDF from Files, or scan a document first.")
                                .font(Typo.meta)
                                .foregroundStyle(Palette.ink2)
                        }
                        StepTitle(number: "2", title: "Choose the size")
                            .padding(.top, 6)
                        ForEach(CompressLevel.allCases) { choice in
                            SourceRow(icon: CompressView.icon(choice), name: choice.title, detail: choice.detail,
                                      selected: level == choice, id: "compress-\(choice.rawValue)") {
                                level = choice
                                result = nil
                            }
                        }
                        if let result {
                            resultCard(result)
                                .id("result")
                        } else {
                            compressButton
                        }
                    }
                    .disabled(working)
                    .padding(.horizontal, Metrics.side)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
                .onChange(of: result?.after) { _, after in
                    if after != nil { withAnimation { scroller.scrollTo("result", anchor: .bottom) } }
                }
            }
        }
        .screenFrame()
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [UTType.pdf]) { picked in
            if case .success(let url) = picked { takePdf(url) }
        }
    }

    private static func icon(_ level: CompressLevel) -> String {
        switch level {
        case .smallest: return "envelope"
        case .balanced: return "scalemass"
        case .best: return "sparkles"
        }
    }

    private var pickButton: some View {
        Button {
            if !LaunchSetup.sampleScan {
                showFiles = true
            } else if let sample = SampleContent.pdfFile() {
                takePdf(sample)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 16, weight: .semibold))
                Text(pickedPdf == nil ? "Pick a PDF from Files" : "Pick another PDF")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(SecondaryButtonStyle())
        .accessibilityIdentifier("compressPick")
    }

    private var compressButton: some View {
        Button(action: compress) {
            HStack(spacing: 8) {
                if working {
                    ProgressView()
                        .tint(Color.white)
                } else {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                }
                Text(working ? "Compressing…" : "Compress PDF")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PrimaryButtonStyle(height: 54, font: Typo.font(16, .bold)))
        .disabled(working || !hasSource)
        .padding(.top, 6)
        .accessibilityLabel("Compress PDF")
        .accessibilityIdentifier("compressStart")
    }

    /// The size before and after, and what to do with the new file.
    private func resultCard(_ done: CompressResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.square.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Palette.blue)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(done.percentSmaller)% smaller")
                        .font(Typo.heading)
                        .foregroundStyle(Palette.ink)
                    Text("\(PdfCompressor.sizeText(done.before)) to \(PdfCompressor.sizeText(done.after))")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("compressResult")
            Button {
                overlays.saveToFiles(done.url)
            } label: {
                Text("Save to iPhone")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(height: 50, font: Typo.font(16, .bold)))
            .accessibilityIdentifier("compressSave")
            Button {
                overlays.share = ShareUtils.pdfRequest(done.url)
            } label: {
                Text("Share")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("compressShare")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(fill: Palette.blueTint, border: Palette.blueMist)
        .padding(.top, 6)
    }

    /// Copies the picked PDF into the app while the system still allows reading it.
    private func takePdf(_ url: URL) {
        let scoped: Bool = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let document = PDFDocument(data: data) else {
            overlays.showToast("This PDF could not be opened")
            return
        }
        if document.isLocked {
            overlays.showToast("This PDF is locked with a password")
            return
        }
        let copy = repo.store.exportDir().appendingPathComponent("compress-source.pdf")
        try? FileManager.default.removeItem(at: copy)
        guard (try? data.write(to: copy, options: [.atomic])) != nil else {
            overlays.showToast("This PDF could not be opened")
            return
        }
        pickedPdf = copy
        pickedName = url.deletingPathExtension().lastPathComponent
        chosenDoc = nil
        result = nil
    }

    private func compress() {
        let compressor = PdfCompressor(store: repo.store)
        let wanted: CompressLevel = level
        let external: URL? = pickedPdf
        var files: [URL] = []
        var baseName: String = pickedName
        if external == nil, let docId = chosenDoc {
            files = repo.pagesFor(docId).map { repo.fileURL($0) }
            baseName = repo.doc(docId)?.name ?? "document"
            if files.isEmpty {
                overlays.showToast("This document has no pages yet")
                return
            }
        }
        let outName: String = "\(baseName) small"
        working = true
        Task { @MainActor in
            let made: Result<CompressResult, Error> = await Task.detached(priority: .userInitiated) { () -> Result<CompressResult, Error> in
                do {
                    if let external {
                        return .success(try compressor.compress(pdf: external, baseName: outName, level: wanted))
                    }
                    return .success(try compressor.compress(imageFiles: files, baseName: outName, level: wanted))
                } catch {
                    return .failure(error)
                }
            }.value
            working = false
            switch made {
            case .success(let done):
                Analytics.log("pdf_compressed", ["level": wanted.rawValue, "percent": "\(done.percentSmaller)"])
                result = done
            case .failure(let error):
                overlays.showToast(error.localizedDescription, long: true)
            }
        }
    }
}
