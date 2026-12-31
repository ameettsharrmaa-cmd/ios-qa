import StoreKit
import SwiftUI
import UIKit

@main
struct AllDocReaderApp: App {
    @StateObject private var app: AppModel
    @StateObject private var locale = LocaleStore()
    @StateObject private var subscription = Subscription.shared
    @Environment(\.scenePhase) private var phase

    @MainActor
    init() {
        // Launch arguments first: they wipe or seed the stored data before anything reads it.
        LaunchSetup.prepare()
        _app = StateObject(wrappedValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(locale)
                .environmentObject(subscription)
                .environmentObject(app.store)
                // Light only, as the Android theme.
                .preferredColorScheme(.light)
                .task { await app.store.load() }
                // A plan can end, or be cancelled in Settings, while the app is away.
                .onChange(of: phase) { _, now in
                    if now == .active { Task { await app.store.refreshEntitlement() } }
                }
        }
    }
}

/// Shows the current screen, plus what can lie over any screen: the toast, the PDF → Word note, the pickers.
@MainActor
struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var locale: LocaleStore
    @Environment(\.requestReview) private var requestReview

    var body: some View {
        ZStack(alignment: .bottom) {
            // A new language redraws every screen.
            currentScreen().id(locale.tag)
            if app.addSheetOpen { AddFileSheet() }
            if app.deckTemplatesOpen { DeckTemplateSheet() }
            if let file = app.exportFile { ExportSheet(file: file) }
            if app.exportWorking { ExportWorkingView() }
            if let text = app.mockExport {
                MockExportView(text: text) { app.mockExport = nil }
            }
            if let popup = app.popup {
                PopupMenuOverlay(model: popup) { app.popup = nil }
            }
            if let toast = app.toast {
                ToastView(text: toast).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.toast)
        .environment(\.layoutDirection, L10n.isRightToLeft ? .rightToLeft : .leftToRight)
        .alert(L10n.t("pdf_word_title"), isPresented: $app.showPdfToWordNote) {
            Button(L10n.t("pdf_word_choose")) { app.confirmPdfToWord() }
            Button(L10n.t("action_cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t("pdf_word_note"))
        }
        .sheet(item: $app.shareRequest) { request in
            ShareSheet(items: [request.url])
        }
        .sheet(item: $app.saveRequest) { request in
            SaveToPicker(files: [request.url]) { _ in
                request.onSaved()
                app.saveRequest = nil
            }
        }
        .sheet(item: mockPick) { request in
            MockPickerView(request: request, onPick: { app.finishPick($0) }, onCancel: { app.cancelPick() })
        }
        .fileImporter(isPresented: systemPick, allowedContentTypes: app.pickRequest?.contentTypes ?? [.data],
                      allowsMultipleSelection: app.pickRequest?.multiple ?? false) { result in
            switch result {
            case .success(let urls): app.finishPick(urls)
            case .failure: app.cancelPick()
            }
        }
        .modifier(GalleryPicker())
        .onOpenURL { url in app.openExternal(url) }
        .onChange(of: app.screen) { _, screen in
            if screen == .home, !RatingPrompt.isTestRun,
               RatingPrompt.takeTurn(version: RatingPrompt.currentVersion) { requestReview() }
        }
    }

    /// The test list of files, only with `-mockPicker`.
    private var mockPick: Binding<PickRequest?> {
        Binding(get: { LaunchSetup.mockPicker ? app.pickRequest : nil },
                set: { if $0 == nil && LaunchSetup.mockPicker { app.cancelPick() } })
    }

    /// The system Files picker.
    private var systemPick: Binding<Bool> {
        Binding(get: { !LaunchSetup.mockPicker && app.pickRequest != nil },
                set: { if !$0 && !LaunchSetup.mockPicker { app.pickRequest = nil } })
    }

    private func currentScreen() -> AnyView {
        switch app.screen {
        case .splash: return AnyView(SplashView())
        case .home: return AnyView(HomeView(files: app.filesVM))
        case .tools: return AnyView(ToolsView())
        case .paywall: return AnyView(PaywallView())
        case .liveDoc: return AnyView(LiveDocView(vm: app.docVM))
        case .liveEdit: return AnyView(DocxEditorView(vm: app.editorVM))
        case .signaturePad: return AnyView(SignaturePadView())
        case .placeSignature: return AnyView(PlaceSignatureView())
        case .browse: return AnyView(BrowseView(vm: app.filesVM))
        case .imageToPdf: return AnyView(ImageToPdfView())
        case .convert: return AnyView(ConvertView(vm: app.convVM))
        case .slideShow: return AnyView(SlideShowView(vm: app.presentationVM))
        case .pptxEdit: return AnyView(PptxEditorView(vm: app.pptxEditorVM))
        case .xlsxEdit: return AnyView(XlsxEditorView(vm: app.xlsxEditorVM))
        case .settings: return AnyView(SettingsView())
        case .cameraScan: return AnyView(CameraScanView(vm: app.scannerVM))
        case .cropScan: return AnyView(CropScanView(vm: app.scannerVM))
        case .scanResult: return AnyView(ScanResultView(vm: app.scannerVM))
        case .pdfMerge: return AnyView(PdfToolsView(mode: .merge))
        case .pdfSplit: return AnyView(PdfToolsView(mode: .split))
        case .pdfCompress: return AnyView(PdfToolsView(mode: .compress))
        case .sampleDocxEditor: return AnyView(SampleDocxEditorView())
        case .sampleFind: return AnyView(SampleFindView())
        case .samplePdfSign: return AnyView(SamplePdfSignView())
        case .samplePdfViewer: return AnyView(SamplePdfViewerView())
        case .sampleXlsxViewer: return AnyView(SampleXlsxViewerView())
        }
    }
}
