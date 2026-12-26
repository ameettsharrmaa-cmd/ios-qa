import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Every screen of the app (the Android `Screen` sealed class). There is no back stack: each Back goes to a fixed screen.
enum AppScreen: Equatable {
    case splash
    case home
    case tools
    case paywall
    /// A real file; the document view model's state picks the PDF, Word, Excel or Slides viewer.
    case liveDoc
    case liveEdit
    case signaturePad
    case placeSignature
    case browse
    case imageToPdf
    case convert
    case slideShow
    case pptxEdit
    case xlsxEdit
    case settings
    case cameraScan
    case cropScan
    case scanResult
    case pdfMerge
    case pdfSplit
    case pdfCompress
    // Sample screens of the first draft. No button leads to them (as on Android); `-startScreen` shows them.
    case sampleDocxEditor
    case sampleFind
    case samplePdfSign
    case samplePdfViewer
    case sampleXlsxViewer
}

/// A single conversion handed to the Convert screen.
struct ConvertRequest: Equatable {
    let url: URL
    let displayName: String
    let target: ConversionTarget
    let label: String
}

struct SignRequest: Equatable {
    let url: URL
    let page: Int
}

/// A drawn signature that still has to be placed on the PDF page.
struct PendingSignature: Equatable {
    let strokes: [[CGPoint]]
    let canvasW: Int
    let canvasH: Int
}

struct PresentSource: Equatable {
    let url: URL
    let name: String
}

struct ShareRequest: Identifiable {
    let id = UUID()
    let url: URL
}

struct SaveRequest: Identifiable {
    let id = UUID()
    let url: URL
    let onSaved: () -> Void
}

/// A request to let the user choose files.
struct PickRequest: Identifiable {
    let id = UUID()
    let title: String
    let extensions: [String]
    let multiple: Bool
    let onPick: ([URL]) -> Void

    var contentTypes: [UTType] {
        var types: [UTType] = []
        for ext in extensions {
            if ext == "txt" {
                types.append(.plainText)
            } else if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types.isEmpty ? [.data] : types
    }
}

/// Navigation and the plumbing between screens (the Android MainActivity).
@MainActor
final class AppModel: ObservableObject {
    @Published var screen: AppScreen = .splash {
        didSet {
            // Home always shows the current recent list.
            if screen == .home { filesVM.refreshRecents() }
        }
    }
    @Published var toast: String?
    @Published var showPdfToWordNote = false
    @Published var shareRequest: ShareRequest?
    @Published var saveRequest: SaveRequest?
    @Published var pickRequest: PickRequest?
    /// The request whose picker is on screen (kept while the system dismisses it).
    private(set) var activePick: PickRequest?

    let docVM = DocumentViewModel()
    let editorVM = EditorViewModel()
    let filesVM = FilesViewModel()
    let convVM = ConversionViewModel()
    let signVM = SignViewModel()
    let presentationVM = PresentationViewModel()
    let pptxEditorVM = PptxEditorViewModel()
    let xlsxEditorVM = XlsxEditorViewModel()
    let scannerVM = ScannerViewModel()
    let store = ProStore()

    // Signature: which PDF page is being signed, or whether the open Word file is.
    @Published var signRequest: SignRequest?
    @Published var docSignPending = false
    @Published var pendingSignature: PendingSignature?
    @Published var convRequest: ConvertRequest?
    @Published var presentSource: PresentSource?

    private var toastNumber = 0

    init() {
        let models: [NotifyingModel] = [docVM, editorVM, filesVM, pptxEditorVM, xlsxEditorVM, scannerVM]
        for model in models {
            model.notify = { [weak self] text in self?.showToast(text) }
            model.requireSubscription = { [weak self] in self?.screen = .paywall }
        }
    }

    /// Whether gated features may be used. Always true while the paywall is switched off.
    var entitled: Bool { Subscription.shared.entitled() }

    func showToast(_ text: String) {
        toastNumber += 1
        let number = toastNumber
        toast = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, self.toastNumber == number else { return }
            self.toast = nil
        }
    }

    // MARK: Start

    /// Where the splash screen leads: Home, or the screen named by `-startScreen`.
    func finishSplash() {
        switch LaunchSetup.startScreen ?? "" {
        case "paywall": screen = .paywall
        case "sampleDocx": screen = .sampleDocxEditor
        case "sampleFind": screen = .sampleFind
        case "sampleSign": screen = .samplePdfSign
        case "samplePdf": screen = .samplePdfViewer
        case "sampleXlsx": screen = .sampleXlsxViewer
        default: screen = .home
        }
    }

    func home() { screen = .home }

    func openFiles() {
        filesVM.refreshRecents()
        screen = .browse
    }

    // MARK: Pickers

    static let openExtensions: [String] = ["pdf", "docx", "doc", "xlsx", "xls", "pptx", "txt"]

    func pick(title: String, extensions: [String], multiple: Bool = false, onPick: @escaping ([URL]) -> Void) {
        let request = PickRequest(title: title, extensions: extensions, multiple: multiple, onPick: onPick)
        activePick = request
        pickRequest = request
    }

    /// The system picker (or the test list) returned these files: copy them in and hand them on.
    func finishPick(_ urls: [URL]) {
        let request = activePick
        activePick = nil
        pickRequest = nil
        var local: [URL] = []
        for url in urls {
            if let copy = try? FileStore.importFile(from: url) { local.append(copy) }
        }
        if urls.isEmpty { return }
        if local.isEmpty {
            showToast("Could not read file")
            return
        }
        request?.onPick(local)
    }

    func cancelPick() {
        activePick = nil
        pickRequest = nil
    }

    /// The "+" button: opens a real file from the Files app.
    func pickFileToOpen() {
        pick(title: "Open a file", extensions: AppModel.openExtensions) { [weak self] urls in
            if let url = urls.first { self?.openDocument(url) }
        }
    }

    /// The pencil on Home: picks a Word file and opens it in the editor.
    func pickDocxToEdit() {
        pick(title: "Edit a Word doc", extensions: ["docx"]) { [weak self] urls in
            guard let self, let url = urls.first else { return }
            self.editDocx(url)
        }
    }

    /// The card on the Files screen: brings documents from the Files app into the app's folder.
    func pickFilesToImport() {
        pick(title: "Add files", extensions: AppModel.openExtensions + ["ppt", "csv", "md", "log"], multiple: true) { [weak self] urls in
            self?.filesVM.importFiles(urls)
        }
    }

    func share(_ url: URL) {
        shareRequest = ShareRequest(url: url)
    }

    /// A file opened from another app ("Open in All Doc Reader").
    func openExternal(_ url: URL) {
        guard let local = try? FileStore.importFile(from: url) else {
            showToast("Could not read file")
            return
        }
        openDocument(local)
    }

    // MARK: Opening and editing

    func openDocument(_ url: URL) {
        docVM.openDocument(url)
        screen = .liveDoc
    }

    /// True for the old binary formats, which have no editor here.
    static func isLegacyName(_ name: String) -> Bool {
        ["doc", "xls", "ppt"].contains((name as NSString).pathExtension.lowercased())
    }

    func editDocx(_ url: URL) {
        editorVM.load(url)
        screen = .liveEdit
    }

    func editXlsx(_ url: URL, name: String) {
        xlsxEditorVM.load(url: url, name: name)
        screen = .xlsxEdit
    }

    func editPptx(_ url: URL, name: String) {
        pptxEditorVM.load(url: url, name: name)
        screen = .pptxEdit
    }

    /// Opens a file in the right editor by its format; what cannot be edited is opened in the viewer.
    func openInEditor(url: URL, name: String, format: DocFormat) {
        if AppModel.isLegacyName(name) {
            openDocument(url)
            return
        }
        switch format {
        case .docx: editDocx(url)
        case .xlsx: editXlsx(url, name: name)
        case .pptx: editPptx(url, name: name)
        case .pdf, .txt, .unknown: openDocument(url)
        }
    }

    func present(_ url: URL, name: String) {
        presentSource = PresentSource(url: url, name: name)
        presentationVM.reset()
        screen = .slideShow
    }

    // MARK: Conversion

    static func convertLabel(for format: DocFormat) -> String {
        switch format {
        case .docx: return "Word → PDF"
        case .xlsx: return "Excel → PDF"
        case .pptx: return "PPT → PDF"
        case .pdf, .txt, .unknown: return "Convert → PDF"
        }
    }

    func convert(url: URL, name: String, target: ConversionTarget, label: String) {
        convVM.reset()
        convRequest = ConvertRequest(url: url, displayName: name, target: target, label: label)
        screen = .convert
    }

    /// Lets the user pick a file, then converts it. Conversions are gated while the paywall is on.
    func startConvert(target: ConversionTarget, label: String, extensions: [String]) {
        if !entitled {
            screen = .paywall
            return
        }
        pick(title: label, extensions: extensions) { [weak self] urls in
            guard let self, let url = urls.first else { return }
            self.convert(url: url, name: url.lastPathComponent, target: target, label: label)
        }
    }

    // MARK: Tools

    func startScan() {
        scannerVM.startSession()
        screen = .cameraScan
    }

    func onTool(_ label: String) {
        switch label {
        case "Word → PDF": startConvert(target: .pdf, label: label, extensions: ["docx", "doc"])
        case "Excel → PDF": startConvert(target: .pdf, label: label, extensions: ["xlsx", "xls"])
        case "PPT → PDF": startConvert(target: .pdf, label: label, extensions: ["pptx", "ppt"])
        case "PDF → Word": showPdfToWordNote = true // warn before any effort
        case "Image → PDF": screen = .imageToPdf
        case "Sign": screen = .signaturePad
        case "Scan": startScan()
        case "Merge files": screen = .pdfMerge
        case "Split PDF": screen = .pdfSplit
        case "Compress PDF": screen = .pdfCompress
        default: break
        }
    }

    func confirmPdfToWord() {
        showPdfToWordNote = false
        startConvert(target: .docx, label: "PDF → Word", extensions: ["pdf"])
    }

    // MARK: Signature

    func signPdf(url: URL, page: Int) {
        signRequest = SignRequest(url: url, page: page)
        screen = .signaturePad
    }

    func signOpenDocx() {
        docSignPending = true
        screen = .signaturePad
    }

    func signaturePadBack() {
        if docSignPending {
            docSignPending = false
            screen = .liveEdit
        } else if signRequest != nil {
            signRequest = nil
            screen = .liveDoc
        } else {
            home()
        }
    }

    func signaturePadDone(strokes: [[CGPoint]], width: Int, height: Int) {
        let usable = !strokes.isEmpty && width > 0 && height > 0
        if docSignPending && usable {
            docSignPending = false
            if let signed = editorVM.addSignature(strokes: strokes, canvasW: width, canvasH: height) {
                openDocument(signed)
            } else {
                screen = .liveEdit
            }
        } else if signRequest != nil && usable {
            // PDF: let the user drag the signature into place before stamping.
            pendingSignature = PendingSignature(strokes: strokes, canvasW: width, canvasH: height)
            screen = .placeSignature
        } else {
            home()
        }
    }

    func placeSignatureCancel() {
        pendingSignature = nil
        screen = .signaturePad
    }

    func placeSignatureConfirm(xFrac: CGFloat, yFrac: CGFloat, widthFrac: CGFloat) {
        guard let request = signRequest, let signature = pendingSignature else {
            screen = .liveDoc
            return
        }
        pendingSignature = nil
        let canvas = CGSize(width: signature.canvasW, height: signature.canvasH)
        signVM.stampAt(pdfURL: request.url, page: request.page, strokes: signature.strokes, canvas: canvas,
                       xFrac: xFrac, yFrac: yFrac, widthFrac: widthFrac) { [weak self] signed in
            guard let self else { return }
            self.signRequest = nil
            self.signVM.clear()
            self.openDocument(signed)
        }
        if let message = signVM.error {
            showToast(message)
            signVM.clear()
            screen = .liveDoc
        }
    }
}
