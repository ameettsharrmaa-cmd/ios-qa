import SwiftUI

enum ConversionUiState: Equatable {
    case idle
    case converting
    case success(jobId: String, resultPath: String?)
    case error(String)
}

/// Port of `ConversionViewModel`. The Android app asks its server; here the conversion runs on the device
/// and the new file is added to the list.
@MainActor
final class ConversionModel: ObservableObject {
    @Published private(set) var state: ConversionUiState = .idle

    private let store: DocumentStore

    init(store: DocumentStore) {
        self.store = store
    }

    func convert(documentId: String, targetFormat: String) async {
        state = .converting
        // Let the spinner appear before the work starts.
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard let document = store.getDocument(documentId) else {
            state = .error(ConversionError.notFound.localizedDescription)
            return
        }
        do {
            // The reading, the layout and the drawing run off the main thread; the screen shows "Converting…".
            let url = store.url(for: document)
            let type = document.fileType
            let data = try await Task.detached(priority: .userInitiated) { () -> Data in
                try ConversionEngine.convert(url: url, type: type, targetFormat: targetFormat)
            }.value
            let base = FileUtils.getFileNameWithoutExtension(document.fileName)
            let name = store.freeFileName(base: base, ending: targetFormat.lowercased())
            let item = try store.addFile(data: data, fileName: name)
            state = .success(jobId: UUID().uuidString, resultPath: item.fileName)
        } catch let error as ConversionError {
            state = .error(error.localizedDescription)
        } catch {
            state = .error("Conversion failed: \(error.localizedDescription)")
        }
    }

    func reset() {
        state = .idle
    }
}

/// `ConversionScreen.kt`: choose a target format and convert.
@MainActor
struct ConversionView: View {
    let documentId: String

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: DocumentStore
    @EnvironmentObject private var files: FileListModel

    @State private var document: DocItem?
    @State private var selectedFormat = "PDF"
    @State private var model: ConversionModel?

    private var availableFormats: [String] {
        ConversionEngine.availableFormats(for: document?.fileType)
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Convert document", onBack: { router.pop() }) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    sourceCard
                    formatMenu
                    if let model {
                        ConversionStatusView(model: model, selectedFormat: selectedFormat) {
                            start()
                        }
                    }
                }
                .padding(24)
            }
        }
        .screenFrame()
        .onAppear { load() }
    }

    private var sourceCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 0) {
                Text("Source document")
                    .font(Typo.labelMedium)
                    .foregroundStyle(Palette.onSurfaceVariant)
                Spacer().frame(height: 4)
                Text(document?.fileName ?? "Loading…")
                    .font(Typo.font(16, .bold))
                    .foregroundStyle(Palette.onSurface)
                    .accessibilityIdentifier("conversionSource")
                Text("Type: \(document?.fileType.name ?? "—")")
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .accessibilityIdentifier("conversionType")
            }
            .padding(16)
        }
    }

    private var formatMenu: some View {
        Menu {
            ForEach(availableFormats, id: \.self) { format in
                Button(format) { selectedFormat = format }
            }
        } label: {
            NamedMenuLabel(name: "Target format, \(selectedFormat)") {
                DropdownField(label: "Target format", value: selectedFormat)
            }
        }
        .accessibilityLabel("Target format, \(selectedFormat)")
        .accessibilityIdentifier("formatMenu")
    }

    private func load() {
        if model == nil { model = ConversionModel(store: store) }
        guard document == nil else { return }
        document = store.openDocument(documentId)
        let formats = availableFormats
        if !formats.contains(selectedFormat), let first = formats.first {
            selectedFormat = first
        }
    }

    private func start() {
        guard let model else { return }
        let format = selectedFormat
        Task {
            await model.convert(documentId: documentId, targetFormat: format)
            files.loadFiles()
        }
    }
}

/// The part under the format menu: the button, the spinner, the result or the error.
@MainActor
struct ConversionStatusView: View {
    @ObservedObject var model: ConversionModel
    let selectedFormat: String
    let onConvert: () -> Void

    var body: some View {
        switch model.state {
        case .idle:
            Button("Convert to \(selectedFormat)", action: onConvert)
                .buttonStyle(FilledButtonStyle(height: 52, fullWidth: true))
                .accessibilityIdentifier("convertButton")
        case .converting:
            VStack(spacing: 8) {
                Spinner()
                Text("Converting…")
                    .font(Typo.bodyMedium)
                    .foregroundStyle(Palette.onSurface)
            }
            .frame(maxWidth: .infinity)
        case .success(_, let resultPath):
            successView(resultPath)
        case .error(let message):
            errorView(message)
        }
    }

    private func successView(_ resultPath: String?) -> some View {
        VStack(spacing: 0) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(Palette.primary)
                .accessibilityHidden(true)
            Spacer().frame(height: 8)
            Text("Conversion complete")
                .font(Typo.titleMedium)
                .foregroundStyle(Palette.onSurface)
                .accessibilityIdentifier("conversionDone")
            if let resultPath {
                Text("Result: \(resultPath)")
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("conversionResult")
            }
            Spacer().frame(height: 16)
            Button("Convert another") { model.reset() }
                .buttonStyle(OutlinedButtonStyle())
                .accessibilityIdentifier("convertAnother")
        }
        .frame(maxWidth: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 0) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(Palette.error)
                .accessibilityHidden(true)
            Spacer().frame(height: 8)
            Text(message)
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurface)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("conversionError")
            Spacer().frame(height: 16)
            Button("Retry", action: onConvert)
                .buttonStyle(FilledButtonStyle())
                .accessibilityIdentifier("conversionRetry")
        }
        .frame(maxWidth: .infinity)
    }
}
