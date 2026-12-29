import SwiftUI
import PDFKit

/// Runs an edit through the editor so it's saved and can be undone: (toast message, change).
typealias DocEdit = (String, (PDFDocument) -> Void) -> Void

// MARK: - Page grid

struct PageGridView: View {
    let doc: PDFDocument
    var password: String?
    let onEdit: DocEdit
    @Environment(\.dismiss) private var dismiss
    @State private var tick = 0
    @State private var confirmDelete: Int?
    /// The pictures are made from a copy: the editor behind this sheet draws the document itself at the same time,
    /// and on a PDF with form fields the two could wait for each other for ever.
    @State private var pictures: PDFDocument?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 14)], spacing: 18) {
                    ForEach(0..<doc.pageCount, id: \.self) { i in
                        cell(i)
                    }
                }
                .id(tick)
                .padding()
                Label("Drag a page onto another to move it there.", systemImage: "hand.draw")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .padding(.bottom, 24)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Pages (\(doc.pageCount))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Add Blank Page", systemImage: "plus") {
                        edit("Blank page added") { PDFOps.insertBlank($0, after: $0.pageCount - 1) }
                    }
                    .accessibilityIdentifier("addBlankPageButton")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Delete this page?",
                                isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                                titleVisibility: .visible, presenting: confirmDelete) { i in
                Button("Delete Page \(i + 1)", role: .destructive) {
                    edit("Page deleted") { PDFOps.delete($0, page: i) }
                }
            } message: { _ in
                Text("You can bring it back with Undo.")
            }
        }
        .accessibilityIdentifier("pageGrid")
        .onAppear { if pictures == nil { pictures = PDFOps.detached(doc, password: password) } }
    }

    private func cell(_ i: Int) -> some View {
        VStack(spacing: 8) {
            PageThumb(page: pictures?.pageIfPresent(i))
                .overlay(alignment: .topTrailing) {
                    Menu {
                        Button("Rotate", systemImage: "rotate.right") { edit("Page rotated") { PDFOps.rotate($0, page: i) } }
                        Button("Duplicate", systemImage: "plus.square.on.square") {
                            edit("Page duplicated") { PDFOps.duplicate($0, page: i) }
                        }
                        Button("Insert Blank After", systemImage: "doc.badge.plus") {
                            edit("Blank page added") { PDFOps.insertBlank($0, after: i) }
                        }
                        if i > 0 {
                            Button("Move Earlier", systemImage: "arrow.left") { edit("Page moved") { PDFOps.move($0, from: i, to: i - 1) } }
                        }
                        if i < doc.pageCount - 1 {
                            Button("Move Later", systemImage: "arrow.right") { edit("Page moved") { PDFOps.move($0, from: i, to: i + 1) } }
                        }
                        if doc.pageCount > 1 {
                            Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = i }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.white, Kit.blue)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Page \(i + 1) options")
                    .accessibilityIdentifier("pageMenu-\(i)")
                }
            PageNumber(number: i + 1)
        }
        .draggable(String(i)) {
            PageThumb(page: pictures?.pageIfPresent(i)).frame(width: 80)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let first = items.first, let from = Int(first), from != i, from < doc.pageCount else { return false }
            edit("Page moved") { PDFOps.move($0, from: from, to: i) }
            return true
        }
    }

    private func edit(_ message: String, _ change: (PDFDocument) -> Void) {
        onEdit(message, change)
        pictures = PDFOps.detached(doc, password: password)
        tick += 1
        Haptics.tap()
    }
}

// MARK: - Forms

/// The form fields of one page.
struct FieldPage: Identifiable {
    let id: Int
    let fields: [FormField]
}

struct FormsView: View {
    let doc: PDFDocument
    let onEdit: DocEdit
    @Environment(\.dismiss) private var dismiss
    @State private var fields: [FormField] = []
    @State private var pages: [FieldPage] = []
    @State private var texts: [Int: String] = [:]
    @State private var checks: [Int: Bool] = [:]
    /// The contents when the sheet opened.
    @State private var savedTexts: [Int: String] = [:]
    @State private var savedChecks: [Int: Bool] = [:]
    @State private var loaded = false
    @State private var showDetails = false
    @State private var autoFillNote: String?

    private var filledCount: Int {
        fields.filter { f in f.isCheckbox ? checks[f.id] == true : !(texts[f.id] ?? "").isEmpty }.count
    }

    var body: some View {
        NavigationStack {
            Group {
                if loaded && fields.isEmpty {
                    // No fillable fields: look for printed blanks such as "Name: ____" instead.
                    SmartFillView(doc: doc, onEdit: onEdit)
                } else {
                    form
                }
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Fill Form")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(fields.isEmpty)
                        .accessibilityIdentifier("saveFormButton")
                }
            }
            .onAppear(perform: load)
        }
        // Swiping down must not lose what was typed; Cancel and Save still close the sheet.
        .interactiveDismissDisabled(texts != savedTexts || checks != savedChecks)
        .sheet(isPresented: $showDetails) {
            MyDetailsView { saved in if !saved.isEmpty { autoFill(with: saved) } }
        }
    }

    private var form: some View {
        Form {
            Section {
                progress.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            Section {
                Button {
                    let details = AutoFill.load()
                    if details.isEmpty { showDetails = true } else { autoFill(with: details) }
                } label: {
                    Label("Auto Fill with My Details", systemImage: "wand.and.stars").fontWeight(.semibold)
                }
                .accessibilityIdentifier("autoFillButton")
                Button { showDetails = true } label: { Label("Edit My Details", systemImage: "person.text.rectangle") }
                    .accessibilityIdentifier("myDetailsButton")
            } footer: {
                Text(autoFillNote ?? "Save your name, address and contact details once. They stay on this iPhone and fill the empty fields that ask for them.")
                    .accessibilityIdentifier("autoFillNote")
            }
            .listRowBackground(Kit.card)
            ForEach(pages) { page in
                Section("Page \(page.id + 1)") {
                    ForEach(page.fields) { field in
                        row(field).listRowBackground(Kit.card)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var progress: some View {
        HStack(spacing: 12) {
            ProgressView(value: Double(filledCount), total: Double(max(fields.count, 1)))
                .tint(Kit.blue)
                .accessibilityHidden(true)
            Text("\(filledCount) of \(fields.count) filled")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityIdentifier("formProgress")
        }
    }

    @ViewBuilder private func row(_ field: FormField) -> some View {
        if field.isCheckbox {
            Toggle(field.displayName, isOn: Binding(get: { checks[field.id] ?? false },
                                                    set: { checks[field.id] = $0 }))
                .tint(Kit.blue)
                .accessibilityIdentifier("field-\(field.name)")
        } else {
            TextField(field.displayName, text: Binding(get: { texts[field.id] ?? "" },
                                                       set: { texts[field.id] = $0 }))
                .frame(minHeight: 30)
                .accessibilityIdentifier("field-\(field.name)")
        }
    }

    /// Writes the saved details into the empty fields that ask for them. Filled fields are left alone.
    private func autoFill(with details: MyDetails) {
        var count = 0
        for field in fields where !field.isCheckbox && (texts[field.id] ?? "").isEmpty {
            if let value = AutoFill.value(forField: field.name, details: details) {
                texts[field.id] = value
                count += 1
            }
        }
        Haptics.success()
        autoFillNote = count == 0 ? "No empty field here asks for your saved details."
            : "\(count) field\(count == 1 ? "" : "s") filled. Check them, then tap Save."
    }

    private func load() {
        guard !loaded else { return }
        fields = FormFields.all(in: doc)
        for f in fields {
            if f.isCheckbox { checks[f.id] = f.annotation.buttonWidgetState == .onState }
            else { texts[f.id] = f.annotation.widgetStringValue ?? "" }
        }
        savedTexts = texts
        savedChecks = checks
        let byPage = Dictionary(grouping: fields) { $0.pageIndex }
        pages = byPage.keys.sorted().map { FieldPage(id: $0, fields: byPage[$0] ?? []) }
        loaded = true
    }

    private func save() {
        let fields = self.fields, texts = self.texts, checks = self.checks
        onEdit("Form saved") { _ in
            for f in fields {
                if f.isCheckbox {
                    f.annotation.buttonWidgetState = (checks[f.id] ?? false) ? .onState : .offState
                } else {
                    f.annotation.widgetStringValue = texts[f.id] ?? ""
                }
            }
        }
        dismiss()
    }
}

// MARK: - Merge

struct MergeView: View {
    let currentURL: URL
    let onEdit: DocEdit
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: [URL] = []

    private var others: [DocItem] { library.docs.filter { $0.url != currentURL && !$0.isLocked } }

    private var buttonTitle: String {
        switch selection.count {
        case 0: return "Add PDFs"
        case 1: return "Add 1 PDF"
        default: return "Add \(selection.count) PDFs"
        }
    }

    var body: some View {
        NavigationStack {
            ToolPage {
                if others.isEmpty {
                    KitEmpty(systemName: "doc.on.doc", title: "Nothing to merge",
                             message: "Import another PDF to add its pages here.")
                } else {
                    ToolNote("Pages are added to the end of this PDF in the order you tap them.")
                    LazyVStack(spacing: 12) {
                        ForEach(others) { doc in
                            Button { toggle(doc.url) } label: { row(doc) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("mergeRow")
                        }
                    }
                }
            } bar: {
                if !others.isEmpty {
                    Button(buttonTitle) { merge() }
                        .buttonStyle(KitPrimaryButtonStyle())
                        .disabled(selection.isEmpty)
                        .accessibilityIdentifier("confirmMergeButton")
                }
            }
            .navigationTitle("Merge PDFs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func row(_ doc: DocItem) -> some View {
        let order = selection.firstIndex(of: doc.url)
        return HStack(spacing: 14) {
            PDFThumbnail(url: doc.url, stamp: doc.modified)
                .frame(width: 54, height: 70)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Kit.line))
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("\(doc.pageCount) page\(doc.pageCount == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let order {
                PageNumber(number: order + 1, on: true)
            } else {
                Image(systemName: "circle").font(.title3).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
        .foregroundStyle(Color.primary)
        .kitCard()
        .overlay(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous)
            .stroke(order != nil ? Kit.blue : Color.clear, lineWidth: 2))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(order != nil ? .isSelected : [])
    }

    private func toggle(_ url: URL) {
        if let i = selection.firstIndex(of: url) { selection.remove(at: i) } else { selection.append(url) }
    }

    private func merge() {
        let sources = selection.compactMap { PDFDocument(url: $0) }.filter { !$0.isLocked }
        onEdit("Pages added") { doc in
            for source in sources { PDFOps.append(source, to: doc) }
        }
        dismiss()
    }
}

// MARK: - Extract / split

struct ExtractSplitView: View {
    let doc: PDFDocument
    var password: String?
    let baseName: String
    let onCreate: ([(Data, String)]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var range = ""
    @State private var splitAfter = 1

    private var parsed: [Int]? { PDFOps.parsePageRange(range, pageCount: doc.pageCount) }

    private var splitSummary: String {
        if doc.pageCount < 2 { return "A PDF needs at least 2 pages to split." }
        return "Part 1: pages 1\u{2013}\(splitAfter). Part 2: pages \(splitAfter + 1)\u{2013}\(doc.pageCount)."
    }

    /// Pages framed in the strip: the ones to extract, or part 1 of the split.
    private var framed: Set<Int> {
        if mode == 0 { return Set(parsed ?? []) }
        return doc.pageCount < 2 ? [] : Set(0..<min(splitAfter, doc.pageCount))
    }

    var body: some View {
        NavigationStack {
            ToolPage {
                Picker("Mode", selection: $mode) {
                    Text("Extract").tag(0)
                    Text("Split").tag(1)
                }
                .pickerStyle(.segmented)
                PageStrip(doc: doc, password: password, chosen: framed, tap: tapPage)
                if mode == 0 { extractControls } else { splitControls }
            } bar: {
                actionButton
            }
            .navigationTitle("Extract or Split")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .accessibilityIdentifier("extractSplitView")
    }

    @ViewBuilder private var extractControls: some View {
        TextField("Pages, e.g. 1-2, 4", text: $range)
            .keyboardType(.numbersAndPunctuation)
            .accessibilityIdentifier("rangeField")
            .fieldBox()
        if !range.isEmpty && parsed == nil {
            Text("Use page numbers from 1 to \(doc.pageCount).")
                .font(.footnote).foregroundStyle(.red)
                .padding(.horizontal, 4)
        }
        ToolNote("This PDF has \(doc.pageCount) page\(doc.pageCount == 1 ? "" : "s"). The original isn't changed.")
    }

    @ViewBuilder private var splitControls: some View {
        Stepper("Split after page \(splitAfter)", value: $splitAfter, in: 1...max(1, doc.pageCount - 1))
            .accessibilityIdentifier("splitStepper")
            .fieldBox()
        ToolNote(splitSummary)
    }

    @ViewBuilder private var actionButton: some View {
        if mode == 0 {
            Button("Save as New PDF") { extract() }
                .buttonStyle(KitPrimaryButtonStyle())
                .disabled(parsed == nil)
                .accessibilityIdentifier("extractButton")
        } else {
            Button("Split into 2 PDFs") { split() }
                .buttonStyle(KitPrimaryButtonStyle())
                .disabled(doc.pageCount < 2)
                .accessibilityIdentifier("splitButton")
        }
    }

    private func tapPage(_ i: Int) {
        Haptics.tap()
        if mode == 0 {
            range = PageRangeText.toggling(i, in: parsed ?? [])
        } else {
            splitAfter = min(max(i + 1, 1), max(1, doc.pageCount - 1))
        }
    }

    private func extract() {
        guard let pages = parsed, let data = PDFOps.extract(doc, pages: pages, password: password).dataRepresentation() else { return }
        onCreate([(data, "\(baseName) (pages \(range.trimmingCharacters(in: .whitespaces)))")])
        dismiss()
    }

    private func split() {
        let parts = PDFOps.split(doc, after: splitAfter, password: password)
        guard let a = parts.0.dataRepresentation(), let b = parts.1.dataRepresentation() else { return }
        onCreate([(a, "\(baseName) (part 1)"), (b, "\(baseName) (part 2)")])
        dismiss()
    }
}

// MARK: - Compress

struct CompressView: View {
    let doc: PDFDocument
    let originalBytes: Int64
    let onSave: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var quality: PDFOps.Quality = .medium
    @State private var result: Data?
    @State private var working = false

    private var isSmaller: Bool { result.map { Double($0.count) <= Double(originalBytes) * 0.99 } ?? true }

    /// "43% smaller", or an honest note when re-saving as images doesn't help.
    private var outcome: String? {
        guard let result, originalBytes > 0 else { return nil }
        let saved = 1 - Double(result.count) / Double(originalBytes)
        return saved >= 0.01 ? "\(Int((saved * 100).rounded()))% smaller" : "No smaller than the original"
    }

    var body: some View {
        NavigationStack {
            ToolPage {
                Picker("Quality", selection: $quality) {
                    ForEach(PDFOps.Quality.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(working)
                .onChange(of: quality) { _, _ in result = nil }
                sizes
                ToolNote("Pages are re-saved as JPEG images at the chosen quality. Best for scans and photos; text in the copy can't be selected.")
            } bar: {
                Button {
                    if let result { onSave(result); dismiss() } else { run() }
                } label: {
                    if working { ProgressView().tint(.white) } else { Text(result == nil ? "Compress" : isSmaller ? "Save Compressed Copy" : "Save Anyway") }
                }
                .buttonStyle(KitPrimaryButtonStyle())
                .disabled(working)
                .accessibilityIdentifier("compressAction")
            }
            .navigationTitle("Compress PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    private var sizes: some View {
        VStack(alignment: .leading, spacing: 18) {
            SizeBar(title: "Original", bytes: originalBytes, original: originalBytes)
            if let result {
                SizeBar(title: "Compressed", bytes: Int64(result.count), original: originalBytes, strong: true)
                    .accessibilityIdentifier("compressedSize")
            }
            if let outcome {
                Text(outcome).font(.title3.bold()).foregroundStyle(Kit.blue)
            }
        }
        .kitCard(padding: 18)
    }

    private func run() {
        working = true
        let q = quality
        Task {
            // Let the spinner draw before the (synchronous) render starts.
            try? await Task.sleep(nanoseconds: 50_000_000)
            result = PDFOps.compressed(doc, quality: q)
            working = false
        }
    }
}

// MARK: - Password

struct ProtectView: View {
    let isProtected: Bool
    let onProtect: (String) -> Void
    let onRemove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirm = ""

    private var valid: Bool { password.count >= 4 && password == confirm }

    var body: some View {
        NavigationStack {
            ToolPage {
                if isProtected { protectedInfo } else { passwordFields }
            } bar: {
                if isProtected {
                    Button("Remove Password", role: .destructive) { onRemove(); dismiss() }
                        .font(.headline)
                        .tint(.red)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .accessibilityIdentifier("removePasswordButton")
                } else {
                    Button("Protect PDF") { onProtect(password); dismiss() }
                        .buttonStyle(KitPrimaryButtonStyle())
                        .disabled(!valid)
                        .accessibilityIdentifier("protectButton")
                }
            }
            .navigationTitle("Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .accessibilityIdentifier("protectView")
    }

    private var protectedInfo: some View {
        KitEmpty(systemName: "lock.fill", title: "This PDF is password protected",
                 message: "If you remove it, anyone will be able to open the PDF without a password.")
    }

    @ViewBuilder private var passwordFields: some View {
        KitSectionTitle("Protect with a password")
        Text("Password").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4).accessibilityHidden(true)
        SecureField("At least 4 characters", text: $password)
            .accessibilityLabel("Password")
            .textContentType(.newPassword)
            .accessibilityIdentifier("passwordField")
            .fieldBox()
        Text("Confirm password").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4).accessibilityHidden(true)
        SecureField("Type it again", text: $confirm)
            .accessibilityLabel("Confirm password")
            .textContentType(.newPassword)
            .accessibilityIdentifier("confirmPasswordField")
            .fieldBox()
        if !confirm.isEmpty && password != confirm {
            Text("Passwords don't match.").font(.footnote).foregroundStyle(.red).padding(.horizontal, 4)
        }
        ToolNote("At least 4 characters. You'll need it to open the PDF in any app. It can't be recovered if you forget it.")
    }
}

// MARK: - Watermark

struct WatermarkView: View {
    let doc: PDFDocument
    var password: String?
    /// The page on screen in the editor, used for the preview.
    let pageIndex: Int
    let onApply: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = "Confidential"
    /// The preview comes from a copy, see PageGridView.
    @State private var pictures: PDFDocument?

    var body: some View {
        NavigationStack {
            ToolPage {
                preview
                TextField("Watermark text", text: $text)
                    .accessibilityIdentifier("watermarkField")
                    .fieldBox()
                ToolNote("Added across the middle of every page. You can undo it.")
            } bar: {
                Button("Apply") { onApply(text); dismiss() }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("applyWatermarkButton")
            }
            .navigationTitle("Watermark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear { if pictures == nil { pictures = PDFOps.detached(doc, password: password) } }
    }

    private var preview: some View {
        PageThumb(page: pictures?.pageIfPresent(pageIndex), height: 260)
            .frame(width: 201)
            .overlay {
                Text(text.uppercased())
                    .font(.system(size: 24))
                    .foregroundStyle(Color(uiColor: PDFOps.watermarkColor))
                    .lineLimit(1)
                    .minimumScaleFactor(0.3)
                    .padding(.horizontal, 10)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Preview")
    }
}
