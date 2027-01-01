import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A converter on the Tools screen.
enum ConvertTool: String, CaseIterable, Identifiable {
    case pdfToWord, wordToPDF, pdfToJPG, picturesToPDF, excelToPDF, powerPointToPDF, pdfToText, scan, merge, compress, backup, restore

    /// The Convert part of the home screen.
    static let home: [ConvertTool] = [.pdfToWord, .wordToPDF, .pdfToJPG, .picturesToPDF, .excelToPDF, .powerPointToPDF, .pdfToText, .scan]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scan: return "Scan to PDF"
        case .backup: return "Back Up PDFs"
        case .restore: return "Restore Backup"
        case .wordToPDF: return "Word to PDF"
        case .pdfToWord: return "PDF to Word"
        case .picturesToPDF: return "JPG to PDF"
        case .excelToPDF: return "Excel to PDF"
        case .powerPointToPDF: return "PPT to PDF"
        case .pdfToJPG: return "PDF to JPG"
        case .pdfToText: return "PDF to Text"
        case .merge: return "Merge PDF"
        case .compress: return "Compress PDF"
        }
    }

    var subtitle: String {
        switch self {
        case .scan: return "Paper with the camera"
        case .backup: return "To iCloud Drive or Files"
        case .restore: return "Bring PDFs back"
        case .wordToPDF: return "Also RTF, text and web pages"
        case .excelToPDF: return "Every sheet of the file"
        case .powerPointToPDF: return "PowerPoint slides"
        case .pdfToWord: return "Words into a .docx file"
        case .picturesToPDF: return "One page per photo"
        case .pdfToJPG: return "Every page as a picture"
        case .pdfToText: return "Words into a .txt file"
        case .merge: return "Join PDFs into one"
        case .compress: return "Make the file smaller"
        }
    }

    /// The drawn icon in the asset catalog.
    var picture: String { "tool-" + rawValue }

    /// Needs a plan (or its free days). Backups never do: the PDFs belong to the user.
    var isPro: Bool { self != .backup && self != .restore }

    /// Works on PDFs that are already in the app.
    var startsFromPDF: Bool {
        switch self {
        case .pdfToWord, .pdfToJPG, .pdfToText, .merge, .compress: return true
        case .scan, .wordToPDF, .excelToPDF, .powerPointToPDF, .picturesToPDF, .backup, .restore: return false
        }
    }

    /// The file you have.
    var from: FileKind {
        switch self {
        case .wordToPDF: return .word
        case .excelToPDF: return .excel
        case .powerPointToPDF: return .powerPoint
        case .picturesToPDF: return .jpg
        case .scan: return .paper
        case .pdfToWord, .pdfToJPG, .pdfToText, .merge, .compress, .backup, .restore: return .pdf
        }
    }

    /// The file you get.
    var to: FileKind {
        switch self {
        case .pdfToWord: return .word
        case .pdfToJPG: return .jpg
        case .pdfToText: return .text
        default: return .pdf
        }
    }

    /// The line on the converter's own screen.
    var ask: String {
        switch self {
        case .pdfToWord: return "Choose the PDF to turn into a Word file."
        case .pdfToJPG: return "Choose the PDF. Every page becomes a picture."
        case .pdfToText: return "Choose the PDF to take the words from."
        case .wordToPDF: return "Choose the Word file to turn into a PDF."
        case .excelToPDF: return "Choose the Excel file. Every sheet goes into the PDF."
        case .powerPointToPDF: return "Choose the PowerPoint file to turn into a PDF."
        case .picturesToPDF: return "Choose your photos. Every photo becomes a page."
        case .scan: return "Take a photo of each page with the camera."
        case .merge, .compress, .backup, .restore: return subtitle
        }
    }

    /// What the file picker lets you choose.
    var fileTypes: [UTType] {
        switch self {
        case .restore: return [.zip]
        case .picturesToPDF: return [.image]
        case .excelToPDF: return Self.types(["xlsx", "xls"]) + [.commaSeparatedText]
        case .powerPointToPDF: return Self.types(["pptx", "ppt"])
        case .pdfToWord, .pdfToJPG, .pdfToText, .merge, .compress: return [.pdf]
        case .wordToPDF, .scan, .backup: return ToolsView.documentTypes
        }
    }

    static func types(_ names: [String]) -> [UTType] { names.compactMap { UTType(filenameExtension: $0) } }
}

/// Tools: converters between PDF and Word, pictures and text, plus merge and compress.
/// With `only` it is the screen of that one converter, opened from the home screen.
struct ToolsView: View {
    var only: ConvertTool? = nil
    /// Opens a PDF the tools made, after this screen has closed.
    let onOpen: (URL) -> Void
    /// Opens a new scan with Edit already on.
    var onEdit: (URL) -> Void = { _ in }
    /// Starts an editing tool, after this screen has closed.
    var onAction: (QuickAction) -> Void = { _ in }

    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false
    @State private var choosing: ConvertTool?
    /// PDFs to join, in the order they were tapped.
    @State private var chosen: [URL] = []
    @State private var showFiles = false
    @State private var filesFor: ConvertTool = .wordToPDF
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
            root
                .background(Kit.page.ignoresSafeArea())
                .navigationTitle(only?.title ?? "Tools")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("toolsClose") } }
                .overlay { if let working { busy(working) } }
                .navigationDestination(item: $choosing) { tool in chooser(tool) }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: filesFor.fileTypes) { picked in
            guard case .success(let url) = picked else { return }
            if filesFor == .restore {
                restore(from: url)
            } else if filesFor == .merge {
                if let added = library.existing(url) ?? library.importFile(url) {
                    if !chosen.contains(added) { chosen.append(added) }
                } else {
                    problem = "That file isn't a readable PDF."
                }
            } else if filesFor.startsFromPDF {
                convertPDF(url, with: filesFor)
            } else {
                convertDocument(url)
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            ScanFlow(onClose: { showScanner = false }, onEdit: { scan in
                showScanner = false
                dismiss()
                onEdit(scan)
            }, onDone: {
                showScanner = false
                dismiss()
                library.notice = "Scan saved in My PDFs"
            })
        }
        .photosPicker(isPresented: $showPhotos, selection: $photos, maxSelectionCount: 40, matching: .images)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            convertPhotos(items)
        }
        .sheet(item: $result) { r in resultSheet(r) }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .alert("That didn't work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    @ViewBuilder private var root: some View {
        if only == .merge { chooser(.merge) } else if let only { converter(only) } else { grid }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Everything is done on your iPhone. Your files are not uploaded.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(ConvertTool.allCases) { tool in
                        Button { start(tool) } label: { ToolTile(picture: tool.picture, title: tool.title, subtitle: tool.subtitle, locked: tool.isPro && !pro.isPro) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("convert-\(tool.rawValue)")
                    }
                    ForEach(QuickAction.more) { action in
                        Button { dismiss(); onAction(action) } label: {
                            ToolTile(picture: action.picture, title: action.fullName, subtitle: action == .protect ? "Add a password" : "Your words on every page", locked: action.isPro && !pro.isPro)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("convert-\(action.rawValue)")
                    }
                }
            }
            .padding(16)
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

    // MARK: One converter

    private func converter(_ tool: ConvertTool) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 16) {
                    HStack(spacing: 20) {
                        Picture(tool.from.picture, width: 72, height: 82).rotationEffect(.degrees(-4))
                        Image(systemName: "arrow.right").font(.title.weight(.semibold)).foregroundStyle(Kit.blue).accessibilityHidden(true)
                        Picture(tool.to.picture, width: 72, height: 82).rotationEffect(.degrees(4))
                    }
                    .padding(.top, 10)
                    Text(tool.ask)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    buttons(for: tool)
                    Label("Done on your iPhone. Nothing is uploaded.", systemImage: "lock")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .kitCard(padding: 16)
                if tool.startsFromPDF && !library.docs.isEmpty {
                    VStack(spacing: 8) {
                        KitSectionTitle("Or from My PDFs")
                        docList { doc in
                            Button { run(tool, on: [doc.url]) } label: { docRow(doc, chosen: nil) }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder private func buttons(for tool: ConvertTool) -> some View {
        switch tool {
        case .scan:
            Button { start(.scan) } label: { Label("Open Camera", systemImage: "camera") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("chooseCamera")
        case .picturesToPDF:
            Button { start(.picturesToPDF) } label: { Label("Choose from Photos", systemImage: "photo.on.rectangle") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("choosePhotos")
            Button { Haptics.tap(); pickFile(for: tool) } label: { Label("Choose from Files", systemImage: "folder") }
                .buttonStyle(KitSecondaryButtonStyle())
                .accessibilityIdentifier("chooseFile")
        default:
            Button { Haptics.tap(); pickFile(for: tool) } label: { Label("Choose from Files", systemImage: "folder") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("chooseFile")
        }
    }

    /// The PDFs of the app in one card, each row a button.
    private func docList<Row: View>(@ViewBuilder row: @escaping (DocItem) -> Row) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(library.docs) { doc in
                row(doc)
                    .buttonStyle(.plain)
                    .disabled(doc.isLocked)
                    .opacity(doc.isLocked ? 0.5 : 1)
                    .accessibilityIdentifier("toolDoc")
                if doc.id != library.docs.last?.id { Rectangle().fill(Kit.line).frame(height: 1) }
            }
        }
        .kitCard(padding: 0)
    }

    /// `chosen` is nil where one tap starts the tool.
    private func docRow(_ doc: DocItem, chosen: Bool?, place: Int? = nil) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Color.white
                if doc.isLocked {
                    Image(systemName: "lock.fill").foregroundStyle(Kit.blue)
                } else {
                    PDFThumbnail(url: doc.url, stamp: doc.modified)
                }
            }
            .frame(width: 44, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Kit.line))
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.name).font(.callout.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
                Text(doc.isLocked ? "Locked with a password" : doc.detail)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let chosen {
                Image(systemName: place.map { "\(min($0 + 1, 50)).circle.fill" } ?? "circle")
                    .font(.title3)
                    .foregroundStyle(chosen ? Kit.blue : Color.secondary)
            } else {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    // MARK: Choosing the PDF

    private func chooser(_ tool: ConvertTool) -> some View {
        let many = tool == .merge
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if library.docs.isEmpty {
                    PictureEmpty(picture: FileKind.pdf.picture, title: "No PDFs yet", message: many ? "Add two or more PDFs to join them." : "Import a PDF on the home screen first.")
                }
                if many {
                    Text("Tap the PDFs in the order you want them.").font(.subheadline).foregroundStyle(.secondary)
                    Button { Haptics.tap(); pickFile(for: .merge) } label: { Label("Add PDF from Files", systemImage: "folder") }
                        .buttonStyle(KitSecondaryButtonStyle())
                        .accessibilityIdentifier("mergeAddFile")
                }
                if !library.docs.isEmpty {
                    docList { doc in
                        Button {
                            if many {
                                if let i = chosen.firstIndex(of: doc.url) { chosen.remove(at: i) } else { chosen.append(doc.url) }
                            } else {
                                run(tool, on: [doc.url])
                            }
                        } label: {
                            docRow(doc, chosen: many ? chosen.contains(doc.url) : nil, place: chosen.firstIndex(of: doc.url))
                        }
                        .accessibilityAddTraits(chosen.contains(doc.url) ? .isSelected : [])
                    }
                }
            }
            .padding(16)
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(many ? "Choose PDFs to join" : "Choose a PDF")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if many {
                Button("Merge \(chosen.count) PDFs") { run(tool, on: chosen) }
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
        guard !tool.isPro || pro.isPro else { Haptics.warning(); showPaywall = true; return }
        Haptics.tap()
        switch tool {
        case .wordToPDF, .excelToPDF, .powerPointToPDF, .restore: pickFile(for: tool)
        case .picturesToPDF: showPhotos = true
        case .scan:
            if ScanCamera.isAvailable { showScanner = true } else { problem = "Scanning needs the camera of an iPhone." }
        case .backup: backUp()
        default:
            chosen = []
            choosing = tool
        }
    }

    private func pickFile(for tool: ConvertTool) {
        filesFor = tool
        #if DEBUG
        // Screen tests hand over a file here: a simulator has no Excel or PowerPoint file to choose.
        if let path = ProcessInfo.processInfo.environment["QA_PICK"] { convertDocument(URL(fileURLWithPath: path)); return }
        #endif
        showFiles = true
    }

    /// A PDF from Files: a copy is converted, the library stays as it is.
    private func convertPDF(_ source: URL, with tool: ConvertTool) {
        let scoped = source.startAccessingSecurityScopedResource()
        let copy = temporary(source.lastPathComponent)
        let copied = (try? FileManager.default.copyItem(at: source, to: copy)) != nil
        if scoped { source.stopAccessingSecurityScopedResource() }
        guard copied else { finish(nil, otherwise: "That PDF could not be opened."); return }
        run(tool, on: [copy])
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
            guard !docs.contains(where: { $0.isLocked }) else {
                finish(nil, otherwise: "That PDF is locked with a password, so it can't be converted.")
                return
            }
            switch tool {
            case .pdfToWord:
                var made: ConvertResult?
                if let data = Converters.wordFile(from: doc) {
                    let file = temporary(name + ".docx")
                    if (try? data.write(to: file)) != nil {
                        made = ConvertResult(title: "Word file ready", detail: "\(name).docx has the words, tables, sizes and bold of the PDF. Pictures and the exact layout are not carried over.", files: [file], kind: .word)
                    }
                }
                finish(made, otherwise: "This PDF has no text to convert. It looks like a scan or a photo.")
            case .pdfToText:
                var made: ConvertResult?
                let text = Converters.text(of: doc)
                if !text.isEmpty {
                    let file = temporary(name + ".txt")
                    if (try? Data(text.utf8).write(to: file)) != nil {
                        made = ConvertResult(title: "Text file ready", detail: "\(name).txt has the words of the PDF.", files: [file], kind: .text)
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
                    : ConvertResult(title: "\(files.count) picture\(files.count == 1 ? "" : "s") ready", detail: "One JPG for every page of \(name).", files: files, kind: .jpg)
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
            case .scan, .wordToPDF, .excelToPDF, .powerPointToPDF, .picturesToPDF, .backup, .restore:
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
        ResultScreen(result: r, screenTitle: only?.title ?? "Tools", onOpen: { saved in
            result = nil
            dismiss()
            onOpen(saved)
        }, onDone: {
            result = nil
            if only != nil { dismiss() }
        }, onAnother: only == nil ? nil : { chosen = []; result = nil },
           anotherTitle: only == .merge ? "Merge other PDFs" : "Convert another file")
    }
}

/// The finished file with a green check and a few dots of colour around it.
struct ReadyPicture: View {
    let kind: FileKind

    private static let dots: [(x: CGFloat, y: CGFloat, color: Color)] = [
        (-112, -30, .orange), (-78, -56, .blue), (-128, 34, .pink), (-46, -72, .red),
        (52, -72, .orange), (84, -50, .green), (118, -22, .purple), (130, 42, .red)
    ]

    var body: some View {
        ZStack {
            ForEach(Self.dots.indices, id: \.self) { i in
                Circle().fill(Self.dots[i].color.opacity(0.75)).frame(width: 8, height: 8).offset(x: Self.dots[i].x, y: Self.dots[i].y)
            }
            Picture(kind.picture, width: 104, height: 120)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 20, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(Color(red: 27 / 255, green: 138 / 255, blue: 69 / 255), in: Circle())
                        .overlay(Circle().stroke(Kit.card, lineWidth: 4))
                        .offset(x: 12, y: 8)
                }
        }
        .frame(height: 164)
        .accessibilityHidden(true)
    }
}

struct ExportFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}
