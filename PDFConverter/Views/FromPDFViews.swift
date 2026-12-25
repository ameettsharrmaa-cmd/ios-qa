import SwiftUI

// MARK: - PDF → Images / Text / Word / Long image

@MainActor
struct FromPDFView: View {
    let kind: ConverterKind
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var pro: ProStore
    @State private var files: [URL]
    @State private var batch = false
    @State private var format: ImageFormat = .jpg
    @State private var dpi: DPIOption = .standard
    @State private var ocr = true
    @State private var wide = false
    @State private var showImporter = false
    @State private var showRecent = false

    init(kind: ConverterKind, initial: URL? = nil) {
        self.kind = kind
        _files = State(initialValue: initial.map { [$0] } ?? [])
    }

    private var multiple: Bool { batch && pro.isPro }

    var body: some View {
        ConverterScaffold(kind: kind, ready: !files.isEmpty, jobs: files.count, run: convert) {
            PDFInputSection(files: $files, multiple: multiple, showImporter: $showImporter, showRecent: $showRecent)

            OptionCard("Options") {
                kindOptions
                ProToggle(title: "Batch convert", systemImage: "square.stack.3d.up", isOn: $batch, identifier: "batchToggle")
            }
        }
        .pdfInputPickers(files: $files, multiple: multiple, showImporter: $showImporter, showRecent: $showRecent)
        .onChange(of: batch) { _, on in if !on && files.count > 1 { files = Array(files.prefix(1)) } }
    }

    @ViewBuilder private var kindOptions: some View {
        switch kind {
        case .pdfToImages:
            OptionPicker(title: "Format", options: ImageFormat.allCases, selection: $format, identifier: "formatPicker") { $0.rawValue }
            OptionPicker(title: "Resolution", options: DPIOption.allCases, selection: $dpi, identifier: "dpiPicker") { $0.label }
        case .pdfToText, .pdfToWord:
            ProToggle(title: "OCR for scanned pages", systemImage: "text.viewfinder", isOn: $ocr, identifier: "ocrToggle")
        case .pdfToLongImage:
            Toggle(isOn: $wide) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .foregroundStyle(Kit.blue)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    Text("High resolution (1600 px wide)").font(.subheadline.weight(.medium))
                }
            }
            .tint(Kit.blue)
            .frame(minHeight: 44)
            .accessibilityIdentifier("wideToggle")
        default:
            EmptyView()
        }
    }

    private func convert(_ progress: JobProgress) async throws -> [Conversion] {
        try await progress.each(files) { url in try await convertOne(url) }
    }

    /// Saved to the history only when the conversion wasn't cancelled meanwhile.
    private func convertOne(_ url: URL) async throws -> Conversion {
        let base = url.deletingPathExtension().lastPathComponent
        switch kind {
        case .pdfToImages:
            let fmt = format, res = dpi.rawValue
            let images = try await ConvertEngine.background { try ConvertEngine.pdfToImageFiles(url: url, dpi: res, format: fmt) }
            defer { removeFolder(of: images) }
            try Task.checkCancellation()
            return try history.add(kind: kind, title: base,
                                   outputs: images.map { ConversionOutput(ext: fmt.ext, file: $0) },
                                   note: "\(images.count) \(fmt.rawValue) · \(res) DPI")
        case .pdfToLongImage:
            let width: CGFloat = wide ? 1600 : 1080
            let images = try await ConvertEngine.background { try ConvertEngine.longImageFiles(url: url, width: width) }
            defer { removeFolder(of: images) }
            try Task.checkCancellation()
            let pages = ConvertEngine.pageCount(url)
            return try history.add(kind: kind, title: base,
                                   outputs: images.map { ConversionOutput(ext: "jpg", file: $0) },
                                   note: "\(pages) page\(pages == 1 ? "" : "s") in \(images.count == 1 ? "one JPG" : "\(images.count) JPGs")")
        default: // text and Word
            let result = try await ConvertEngine.extractText(url: url, ocr: ocr && pro.isPro)
            try Task.checkCancellation()
            guard result.hasText else { throw ConvertError.noText(scannedPages: result.scannedSkipped) }
            let output = kind == .pdfToWord
                ? ConversionOutput(ext: "docx", data: DocxWriter.document(pages: result.pages.map(DocxWriter.paragraphs(from:))))
                : ConversionOutput(ext: "txt", data: Data(result.joined.utf8))
            return try history.add(kind: kind, title: base, outputs: [output], note: result.note)
        }
    }

    private func removeFolder(of images: [URL]) {
        if let dir = images.first?.deletingLastPathComponent() { try? FileManager.default.removeItem(at: dir) }
    }
}

// MARK: - Merge

@MainActor
struct MergeView: View {
    @EnvironmentObject var history: HistoryStore
    @State private var files: [URL]
    @State private var name = ""
    @State private var showImporter = false
    @State private var showRecent = false

    init(initial: URL? = nil) {
        _files = State(initialValue: initial.map { [$0] } ?? [])
    }

    var body: some View {
        ConverterScaffold(kind: .mergePDF, ready: files.count >= 2, actionTitle: "Merge", run: convert) {
            PDFInputSection(files: $files, multiple: true, reorderable: true, showImporter: $showImporter, showRecent: $showRecent)
            OptionCard("Options") {
                TextField("File name (optional)", text: $name)
                    .accessibilityIdentifier("fileNameField")
                    .fieldBox()
                Text(files.count < 2 ? "Add at least two PDFs. Use the arrows to set the order." : "Pages are combined in the order shown.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .pdfInputPickers(files: $files, multiple: true, showImporter: $showImporter, showRecent: $showRecent)
    }

    private func convert(_ progress: JobProgress) async throws -> [Conversion] {
        let urls = files
        let data = try await ConvertEngine.background { try ConvertEngine.merge(urls: urls) }
        try Task.checkCancellation()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pages = ConvertEngine.pageCount(data: data)
        return [try history.add(kind: .mergePDF, title: trimmed.isEmpty ? HistoryStore.defaultName("Merged") : trimmed,
                                outputs: [ConversionOutput(ext: "pdf", data: data)],
                                note: "\(urls.count) files · \(pages) pages")]
    }
}

// MARK: - Compress

@MainActor
struct CompressView: View {
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var pro: ProStore
    @State private var files: [URL]
    @State private var batch = false
    @State private var quality: CompressQuality = .medium
    @State private var showImporter = false
    @State private var showRecent = false

    init(initial: URL? = nil) {
        _files = State(initialValue: initial.map { [$0] } ?? [])
    }

    private var multiple: Bool { batch && pro.isPro }

    var body: some View {
        ConverterScaffold(kind: .compressPDF, ready: !files.isEmpty, actionTitle: "Compress", jobs: files.count, run: convert) {
            PDFInputSection(files: $files, multiple: multiple, showImporter: $showImporter, showRecent: $showRecent)
            OptionCard("Options") {
                OptionPicker(title: "Quality", options: CompressQuality.allCases, selection: $quality, identifier: "qualityPicker") { $0.rawValue }
                ProToggle(title: "Batch convert", systemImage: "square.stack.3d.up", isOn: $batch, identifier: "batchToggle")
                Text("Pages are re-saved as images. Best for scans and photos; text in the copy can't be selected.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .pdfInputPickers(files: $files, multiple: multiple, showImporter: $showImporter, showRecent: $showRecent)
        .onChange(of: batch) { _, on in if !on && files.count > 1 { files = Array(files.prefix(1)) } }
    }

    private func convert(_ progress: JobProgress) async throws -> [Conversion] {
        let q = quality
        return try await progress.each(files) { url in
            let before = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let data = try await ConvertEngine.background { try ConvertEngine.compress(url: url, quality: q) }
            try Task.checkCancellation()
            let after = Int64(data.count)
            // A copy that isn't smaller is of no use, and must not take one of the day's free conversions.
            if before > 0 && after >= before { throw ConvertError.alreadyCompact(url.lastPathComponent) }
            var note = "\(Bytes.string(before)) → \(Bytes.string(after))"
            if before > 0 { note += " (−\(Int((Double(before - after) / Double(before) * 100).rounded()))%)" }
            return try history.add(kind: .compressPDF, title: url.deletingPathExtension().lastPathComponent + " (compressed)",
                                   outputs: [ConversionOutput(ext: "pdf", data: data)], note: note)
        }
    }
}
