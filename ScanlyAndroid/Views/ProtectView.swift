import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Protect: pick one of the app's documents or a PDF from Files, add a password, a watermark or both,
/// and save the protected PDF where the user chooses.
@MainActor
struct ProtectView: View {
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    @State private var chosenDoc: Int64?
    /// Started from a document: only that one is listed until another file is asked for.
    @State private var onlyDoc: Int64?
    /// A PDF picked from Files, copied into the app's export folder.
    @State private var pickedPdf: URL?
    @State private var pickedName = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var watermark = ""
    @State private var showFiles = false
    @State private var working = false
    @FocusState private var focused: Bool

    init(startDoc: Int64? = nil) {
        _chosenDoc = State(initialValue: startDoc)
        _onlyDoc = State(initialValue: startDoc)
    }

    private var hasSource: Bool { chosenDoc != nil || pickedPdf != nil }
    private var hasProtection: Bool {
        !password.isEmpty || !watermark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let docs: [DocWithMeta] = repo.observeDocs(query: "").filter { onlyDoc == nil || $0.doc.id == onlyDoc }
        VStack(spacing: 0) {
            TopBar(title: "Protect PDF", onBack: { router.pop() })
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    StepTitle(number: "1", title: onlyDoc == nil ? "Choose a file" : "Your document")
                    if onlyDoc == nil { pickButton }
                    if pickedPdf != nil {
                        SourceRow(icon: "doc.richtext", name: pickedName, detail: "PDF from Files", selected: true, id: "protectPicked") {}
                    }
                    ForEach(docs) { item in
                        SourceRow(icon: "doc.text", name: item.doc.name, detail: ScanFormat.pagesText(item.pageCount),
                                  selected: chosenDoc == item.doc.id && pickedPdf == nil, id: "protectDoc") {
                            chosenDoc = item.doc.id
                            pickedPdf = nil
                        }
                    }
                    if onlyDoc != nil { OtherFileButton(id: "protectOther") { onlyDoc = nil } }
                    if docs.isEmpty && pickedPdf == nil {
                        Text("No scans yet. Pick a PDF from Files, or scan a document first.")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.ink2)
                    }
                    StepTitle(number: "2", title: "Add protection")
                        .padding(.top, 6)
                    passwordField
                    TextField("Watermark text, for example COPY", text: $watermark)
                        .font(Typo.rowLabel)
                        .focused($focused)
                        .submitLabel(.done)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 52)
                        .cardSurface()
                        .accessibilityIdentifier("protectWatermark")
                    Text("Fill in one or both. The password is asked every time the PDF is opened.")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                    Button {
                        save()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill")
                            Text(working ? "Protecting…" : "Save protected PDF")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 54, font: Typo.font(16, .bold)))
                    .disabled(working || !hasSource || !hasProtection)
                    .padding(.top, 6)
                    .accessibilityLabel("Save protected PDF")
                    .accessibilityIdentifier("protectSave")
                }
                .padding(.horizontal, Metrics.side)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .screenFrame()
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [UTType.pdf]) { result in
            if case .success(let url) = result { takePdf(url) }
        }
    }

    private var pickButton: some View {
        Button {
            focused = false
            if LaunchSetup.sampleScan {
                useSamplePdf()
            } else {
                showFiles = true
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
        .accessibilityIdentifier("protectPick")
    }

    private var passwordField: some View {
        HStack(spacing: 8) {
            Group {
                if showPassword {
                    TextField("Password", text: $password)
                } else {
                    SecureField("Password", text: $password)
                }
            }
            .font(Typo.rowLabel)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focused)
            .submitLabel(.done)
            .accessibilityIdentifier("protectPassword")
            Button {
                showPassword.toggle()
            } label: {
                Image(systemName: showPassword ? "eye.slash" : "eye")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Palette.ink2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showPassword ? "Hide password" : "Show password")
            .accessibilityIdentifier("protectShowPassword")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 52)
        .cardSurface()
    }

    /// Test runs: an invented one-page PDF stands in for the Files picker.
    private func useSamplePdf() {
        let dir = repo.store.exportDir()
        let page = dir.appendingPathComponent("protect-sample.jpg")
        let copy = dir.appendingPathComponent("protect-source.pdf")
        try? FileManager.default.removeItem(at: copy)
        guard (try? SampleContent.invoicePage().write(to: page, options: [.atomic])) != nil,
              (try? PdfService(store: repo.store).createPdf(imageFiles: [page], output: copy)) != nil else {
            overlays.showToast("This PDF could not be opened")
            return
        }
        pickedPdf = copy
        pickedName = "Sample invoice"
        chosenDoc = nil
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
            overlays.showToast("This PDF already has a password")
            return
        }
        let copy = repo.store.exportDir().appendingPathComponent("protect-source.pdf")
        try? FileManager.default.removeItem(at: copy)
        guard (try? data.write(to: copy, options: [.atomic])) != nil else {
            overlays.showToast("This PDF could not be opened")
            return
        }
        pickedPdf = copy
        pickedName = url.deletingPathExtension().lastPathComponent
        chosenDoc = nil
    }

    private func save() {
        focused = false
        let service = PdfService(store: repo.store)
        let mark: String = watermark
        let secret: String = password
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
        let outName: String = "\(baseName) protected"
        let place = router.path
        working = true
        Task { @MainActor in
            let result: Result<URL, Error> = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
                do {
                    if let external {
                        return .success(try service.protect(pdf: external, baseName: outName, watermarkText: mark, password: secret))
                    }
                    return .success(try service.exportDoc(imageFiles: files, baseName: outName, watermarkText: mark, password: secret))
                } catch {
                    return .failure(error)
                }
            }.value
            working = false
            // Left this screen meanwhile: nothing may open over the next one.
            guard router.path == place else { return }
            switch result {
            case .success(let url):
                Analytics.log("pdf_protected", ["watermark": "\(!mark.isEmpty)", "password": "\(!secret.isEmpty)"])
                overlays.saveToFiles(url)
            case .failure(let error):
                overlays.showToast(error.localizedDescription, long: true)
            }
        }
    }
}

/// "1 Choose a file": the numbered headings of Protect and Compress.
struct StepTitle: View {
    let number: String
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Text(number)
                .font(Typo.font(13, .bold))
                .foregroundStyle(Color.white)
                .frame(width: 26, height: 26)
                .background(Palette.blue, in: Rectangle())
                .accessibilityHidden(true)
            Text(title)
                .font(Typo.heading)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// A row with an icon and a round check mark: one of several choices.
struct SourceRow: View {
    let icon: String
    let name: String
    let detail: String
    let selected: Bool
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconTile(systemName: icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(Typo.rowTitle)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(detail)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(selected ? Palette.blue : Palette.soft)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 60)
            .cardSurface(fill: selected ? Palette.blueTint : Palette.page,
                         border: selected ? Palette.blue : Palette.line)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(selected ? "selected" : "not selected")
        .accessibilityIdentifier(id)
    }
}

/// Under the one document a tool was started with: shows the whole list again.
struct OtherFileButton: View {
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Choose another file")
                .font(Typo.metaStrong)
                .foregroundStyle(Palette.blueDark)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
