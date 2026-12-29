import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A converter on the Tools screen.
enum ConvertTool: String, CaseIterable, Identifiable {
    case scan, wordToPDF, pdfToWord, picturesToPDF, pdfToJPG, pdfToText, merge, compress, backup, restore

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scan: return "Scan to PDF"
        case .backup: return "Back Up PDFs"
        case .restore: return "Restore Backup"
        case .wordToPDF: return "Word to PDF"
        case .pdfToWord: return "PDF to Word"
        case .picturesToPDF: return "Photos to PDF"
        case .pdfToJPG: return "PDF to JPG"
        case .pdfToText: return "PDF to Text"
        case .merge: return "Merge PDFs"
        case .compress: return "Compress PDF"
        }
    }

    var subtitle: String {
        switch self {
        case .scan: return "Paper with the camera"
        case .backup: return "To iCloud Drive or Files"
        case .restore: return "Bring PDFs back"
        case .wordToPDF: return "Also Excel, PowerPoint, JPG"
        case .pdfToWord: return "Words into a .docx file"
        case .picturesToPDF: return "One page per photo"
        case .pdfToJPG: return "Every page as a picture"
        case .pdfToText: return "Words into a .txt file"
        case .merge: return "Join PDFs into one"
        case .compress: return "Make the file smaller"
        }
    }

    var icon: String {
        switch self {
        case .scan: return "doc.viewfinder"
        case .backup: return "icloud.and.arrow.up"
        case .restore: return "icloud.and.arrow.down"
        case .wordToPDF: return "doc.richtext"
        case .pdfToWord: return "doc.text"
        case .picturesToPDF: return "photo.on.rectangle"
        case .pdfToJPG: return "photo"
        case .pdfToText: return "text.alignleft"
        case .merge: return "square.on.square"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        }
    }

    /// Works on PDFs that are already in the app.
    var startsFromPDF: Bool {
        switch self {
        case .pdfToWord, .pdfToJPG, .pdfToText, .merge, .compress: return true
        case .scan, .wordToPDF, .picturesToPDF, .backup, .restore: return false
        }
    }
}

/// What a converter made.
struct ConvertResult: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    /// A new PDF in the app, which can be opened.
    var saved: URL?
    /// Files to save or share (Word, text, pictures).
    var files: [URL] = []
}

/// Tools: converters between PDF and Word, pictures and text, plus merge and compress.
struct ToolsView: View {
    /// Opens a PDF the tools made, after this screen has closed.
    let onOpen: (URL) -> Void

    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var choosing: ConvertTool?
    @State private var chosen: Set<URL> = []
    @State private var showFiles = false
    @State private var restoring = false
    @State private var showScanner = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var working: String?
    @State private var result: ConvertResult?
    @State private var problem: String?
    @State private var savingFiles: ExportFiles?
    @State private var sharingFiles: ExportFiles?

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Everything is done on your iPhone. Your files are not uploaded.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(ConvertTool.allCases) { tool in
                            Button { start(tool) } label: { KitTile(systemName: tool.icon, title: tool.title, subtitle: tool.subtitle) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("convert-\(tool.rawValue)")
                        }
                    }
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("toolsClose") } }
            .overlay { if let working { busy(working) } }
            .navigationDestination(item: $choosing) { tool in chooser(tool) }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: restoring ? [.zip] : Self.documentTypes) { picked in
            guard case .success(let url) = picked else { return }
            if restoring { restore(from: url) } else { convertDocument(url) }
        }
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScanner { pages in
                showScanner = false
                if !pages.isEmpty { makePDF(from: pages, name: "Scan", noun: "page") }
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotos, selection: $photos, maxSelectionCount: 40, matching: .images)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            convertPhotos(items)
        }
        .sheet(item: $result) { r in resultSheet(r) }
        .alert("That didn't work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    static var documentTypes: [UTType] {
        var types: [UTType] = [.rtf, .plainText, .html, .commaSeparatedText, .image]
        for name in ["docx", "doc", "xlsx", "xls", "pptx", "ppt"] {
            if let type = UTType(filenameExtension: name) { types.append(type) }
        }
        return types
    }

    private func busy(_ message: String) -> some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text(message).font(.subheadline.weight(.medium))
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .accessibilityIdentifier("toolsBusy")
    }

    // MARK: Choosing the PDF

    private func chooser(_ tool: ConvertTool) -> some View {
        let many = tool == .merge
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if library.docs.isEmpty {
                    KitEmpty(systemName: "doc", title: "No PDFs yet", message: "Import a PDF on the home screen first.")
                }
                ForEach(library.docs) { doc in
                    Button {
                        if many {
                            if chosen.contains(doc.url) { chosen.remove(doc.url) } else { chosen.insert(doc.url) }
                        } else {
                            run(tool, on: [doc.url])
                        }
                    } label: {
                        HStack(spacing: 12) {
                            KitIconBox(systemName: doc.isLocked ? "lock" : "doc.text", size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
                                Text(doc.isLocked ? "Locked with a password" : "\(doc.pageCount) page\(doc.pageCount == 1 ? "" : "s")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if many {
                                Image(systemName: chosen.contains(doc.url) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(chosen.contains(doc.url) ? Kit.blue : Color.secondary)
                            } else {
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .kitCard()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(doc.isLocked)
                    .opacity(doc.isLocked ? 0.5 : 1)
                    .accessibilityIdentifier("toolDoc")
                    .accessibilityAddTraits(chosen.contains(doc.url) ? .isSelected : [])
                }
            }
            .padding(16)
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(many ? "Choose PDFs to join" : "Choose a PDF")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if many {
                Button("Merge \(chosen.count) PDFs") { run(tool, on: library.docs.map(\.url).filter { chosen.contains($0) }) }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .disabled(chosen.count < 2)
                    .opacity(chosen.count < 2 ? 0.5 : 1)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("mergeChosen")
            }
        }
        .overlay { if let working { busy(working) } }
    }

    // MARK: Running a tool

    private func start(_ tool: ConvertTool) {
        Haptics.tap()
        switch tool {
        case .wordToPDF:
            restoring = false
            showFiles = true
        case .restore:
            restoring = true
            showFiles = true
        case .picturesToPDF: showPhotos = true
        case .scan:
            if DocumentScanner.isAvailable { showScanner = true } else { problem = "Scanning needs the camera of an iPhone." }
        case .backup: backUp()
        default:
            chosen = []
            choosing = tool
        }
    }

    private func temporary(_ name: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tools-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name)
    }

    private func finish(_ made: ConvertResult?, otherwise message: String) {
        working = nil
        if let made {
            Haptics.success()
            choosing = nil
            result = made
        } else {
            Haptics.warning()
            problem = message
        }
    }

    private func keep(_ data: Data?, name: String, title: String, detail: String) -> ConvertResult? {
        guard let data, let url = library.save(data, name: name) else { return nil }
        return ConvertResult(title: title, detail: detail, saved: url)
    }

    private func run(_ tool: ConvertTool, on urls: [URL]) {
        guard working == nil, let first = urls.first else { return }
        let name = first.deletingPathExtension().lastPathComponent
        working = tool == .merge ? "Joining\u{2026}" : "Converting\u{2026}"
        Task { @MainActor in
            await Task.yield()
            let docs = urls.compactMap { PDFDocument(url: $0) }
            guard docs.count == urls.count, let doc = docs.first else {
                finish(nil, otherwise: "That PDF could not be opened.")
                return
            }
            switch tool {
            case .pdfToWord:
                var made: ConvertResult?
                if let data = Converters.wordFile(from: doc) {
                    let file = temporary(name + ".docx")
                    if (try? data.write(to: file)) != nil {
                        made = ConvertResult(title: "Word file ready", detail: "\(name).docx has the words, sizes and bold of the PDF. Pictures and the exact layout are not carried over.", files: [file])
                    }
                }
                finish(made, otherwise: "This PDF has no text to convert. It looks like a scan or a photo.")
            case .pdfToText:
                var made: ConvertResult?
                let text = Converters.text(of: doc)
                if !text.isEmpty {
                    let file = temporary(name + ".txt")
                    if (try? Data(text.utf8).write(to: file)) != nil {
                        made = ConvertResult(title: "Text file ready", detail: "\(name).txt has the words of the PDF.", files: [file])
                    }
                }
                finish(made, otherwise: "This PDF has no text to convert. It looks like a scan or a photo.")
            case .pdfToJPG:
                var files: [URL] = []
                let folder = temporary("x").deletingLastPathComponent()
                for (index, jpeg) in Converters.pictures(of: doc).enumerated() {
                    let file = folder.appendingPathComponent("\(name) page \(index + 1).jpg")
                    if (try? jpeg.write(to: file)) != nil { files.append(file) }
                }
                let made: ConvertResult? = files.isEmpty ? nil
                    : ConvertResult(title: "\(files.count) picture\(files.count == 1 ? "" : "s") ready", detail: "One JPG for every page of \(name).", files: files)
                finish(made, otherwise: "The pages could not be turned into pictures.")
            case .merge:
                let joined = PDFOps.merge(docs)
                let made = keep(joined.dataRepresentation(), name: name + " merged", title: "PDFs joined",
                                detail: "\(docs.count) PDFs are now one PDF with \(joined.pageCount) pages. It is saved in LucyPDF.")
                finish(made, otherwise: "The PDFs could not be joined. Check the free space on your iPhone.")
            case .compress:
                let before = (try? first.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let data = Converters.smaller(doc, than: before)
                let made = data.flatMap {
                    keep($0, name: name + " small", title: "PDF made smaller",
                         detail: "\(Bytes.text(Int64(before))) is now \(Bytes.text(Int64($0.count))). The pages are pictures now, so their text can no longer be selected. The copy is saved in LucyPDF.")
                }
                finish(made, otherwise: "This PDF is already as small as it gets.")
            case .scan, .wordToPDF, .picturesToPDF, .backup, .restore:
                finish(nil, otherwise: "Choose a file first.")
            }
        }
    }

    private func convertDocument(_ source: URL) {
        guard working == nil else { return }
        working = "Converting\u{2026}"
        Task { @MainActor in
            let scoped = source.startAccessingSecurityScopedResource()
            let copy = temporary(source.lastPathComponent)
            let copied = (try? FileManager.default.copyItem(at: source, to: copy)) != nil
            if scoped { source.stopAccessingSecurityScopedResource() }
            var made: ConvertResult?
            if copied, UTType(filenameExtension: copy.pathExtension)?.conforms(to: .image) == true {
                // A picture file: one page with the picture.
                let picture = (try? Data(contentsOf: copy)).flatMap { UIImage(data: $0) }
                made = keep(Converters.pdf(fromPictures: picture.map { [$0] } ?? []), name: source.deletingPathExtension().lastPathComponent,
                            title: "PDF ready", detail: "\(source.lastPathComponent) is now a PDF. It is saved in LucyPDF.")
            } else if copied, let data = await Converters.pdf(fromDocument: copy), let doc = PDFDocument(data: data), doc.pageCount > 0 {
                let name = source.deletingPathExtension().lastPathComponent
                made = keep(data, name: name, title: "PDF ready",
                            detail: "\(source.lastPathComponent) is now a PDF with \(doc.pageCount) page\(doc.pageCount == 1 ? "" : "s"). It is saved in LucyPDF.")
            }
            try? FileManager.default.removeItem(at: copy)
            finish(made, otherwise: "That file could not be turned into a PDF.")
        }
    }

    private func convertPhotos(_ items: [PhotosPickerItem]) {
        guard working == nil else { return }
        working = "Making the PDF\u{2026}"
        Task { @MainActor in
            var pictures: [UIImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { pictures.append(image) }
            }
            working = nil
            if pictures.isEmpty { finish(nil, otherwise: "Those photos could not be read.") } else { makePDF(from: pictures, name: "Photos", noun: "photo") }
        }
    }

    private var stamp: String {
        Date().formatted(.dateTime.day().month(.abbreviated).hour().minute()).replacingOccurrences(of: ":", with: ".")
    }

    private func makePDF(from pictures: [UIImage], name: String, noun: String) {
        working = "Making the PDF\u{2026}"
        Task { @MainActor in
            // The camera or the photo picker is still closing; a sheet can only open after it.
            try? await Task.sleep(nanoseconds: 700_000_000)
            let made = keep(Converters.pdf(fromPictures: pictures), name: "\(name) \(stamp)", title: "PDF ready",
                            detail: "\(pictures.count) \(noun)\(pictures.count == 1 ? "" : "s") in one PDF. It is saved in LucyPDF.")
            finish(made, otherwise: "The PDF could not be made. Check the free space on your iPhone.")
        }
    }

    // MARK: Backup

    /// Every PDF of the app in one file, for the user to keep in iCloud Drive or anywhere in Files.
    private func backUp() {
        guard working == nil else { return }
        guard !library.docs.isEmpty else { problem = "There are no PDFs to back up yet."; return }
        working = "Packing your PDFs\u{2026}"
        Task { @MainActor in
            await Task.yield()
            var files: [(name: String, data: Data)] = []
            for doc in library.docs {
                if let data = try? Data(contentsOf: doc.url) { files.append((name: doc.url.lastPathComponent, data: data)) }
            }
            let file = temporary("LucyPDF backup \(stamp).zip")
            var made: ConvertResult?
            if !files.isEmpty, (try? Converters.zip(files).write(to: file)) != nil {
                made = ConvertResult(title: "Backup ready", detail: "\(files.count) PDF\(files.count == 1 ? "" : "s") in one file. Save it to iCloud Drive to keep it off this iPhone. Make a new backup after you change your PDFs.", files: [file])
            }
            finish(made, otherwise: "The backup could not be made. Check the free space on your iPhone.")
        }
    }

    private func restore(from source: URL) {
        guard working == nil else { return }
        working = "Restoring\u{2026}"
        Task { @MainActor in
            await Task.yield()
            let scoped = source.startAccessingSecurityScopedResource()
            let data = try? Data(contentsOf: source)
            if scoped { source.stopAccessingSecurityScopedResource() }
            guard let data, let files = Converters.unzipStored(data) else {
                finish(nil, otherwise: "That file is not a LucyPDF backup.")
                return
            }
            var added = 0, skipped = 0
            for file in files where file.name.lowercased().hasSuffix(".pdf") {
                let name = (file.name as NSString).lastPathComponent
                let plain = (name as NSString).deletingPathExtension
                let here = library.docs.first { $0.name == plain }
                if let here, here.bytes == Int64(file.data.count) {
                    skipped += 1
                } else if PDFDocument(data: file.data) != nil, library.save(file.data, name: plain) != nil {
                    added += 1
                }
            }
            let made: ConvertResult? = added + skipped == 0 ? nil
                : ConvertResult(title: "Backup restored", detail: "\(added) PDF\(added == 1 ? "" : "s") brought back." + (skipped > 0 ? " \(skipped) already here." : ""), files: [])
            finish(made, otherwise: "That backup has no PDFs in it.")
        }
    }

    // MARK: Result

    private func resultSheet(_ r: ConvertResult) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 46)).foregroundStyle(.green)
            Text(r.title).font(.title3.weight(.bold)).accessibilityIdentifier("toolResultTitle")
            Text(r.detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let saved = r.saved {
                Button("Open the PDF") {
                    result = nil
                    dismiss()
                    onOpen(saved)
                }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("toolOpen")
            } else if !r.files.isEmpty {
                Button("Save to Files\u{2026}") { savingFiles = ExportFiles(urls: r.files) }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("toolSave")
                Button("Share\u{2026}") { sharingFiles = ExportFiles(urls: r.files) }
                    .buttonStyle(KitSecondaryButtonStyle())
                    .accessibilityIdentifier("toolShare")
            }
            Button("Done") { result = nil }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("toolDone")
        }
        .padding(22)
        .presentationDetents([.medium])
        .sheet(item: $savingFiles) { f in
            SaveToPicker(files: f.urls) { _ in
                savingFiles = nil
                Haptics.success()
            }
            .ignoresSafeArea()
        }
        .sheet(item: $sharingFiles) { f in ShareSheet(items: f.urls) }
    }
}

struct ExportFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}
