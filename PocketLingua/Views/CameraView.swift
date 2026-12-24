import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

/// Take or choose a photo, read its text, translate each line.
@MainActor
struct CameraView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var speech: SpeechOutput
    @State private var photo: UIImage?
    @State private var lines: [PhotoLine] = []
    @State private var entry: TranslationEntry?
    @State private var busy = false
    @State private var errorText: String?
    @State private var showCamera = false
    @State private var captured: UIImage?
    @State private var pickerItem: PhotosPickerItem?

    private struct PhotoLine: Identifiable {
        let id: Int
        let source: String
        let target: String
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                LanguageBar().kitCard().disabled(busy)
                PackBanner(source: model.pair.source, target: model.pair.target)
                preview
                buttons
                if let errorText { ErrorCard(message: errorText) }
                results
            }
            .padding(16)
        }
        .background(Kit.page)
        .navigationTitle("Camera")
        .navigationBarTitleDisplayMode(.inline)
        // The photo is used after the camera has closed, so iOS can show its download prompt.
        .fullScreenCover(isPresented: $showCamera, onDismiss: useCaptured) {
            PhotoCapture { image in
                captured = image
                showCamera = false
            }
            .ignoresSafeArea()
        }
        .onChange(of: pickerItem) { _, item in
            if let item { load(item) }
        }
        .task {
            if AppFlags.samplePhoto && photo == nil { read(PhotoTextReader.sampleSign()) }
        }
        .onDisappear { speech.stop() }
    }

    private var preview: some View {
        ZStack {
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityLabel("Your photo")
                    .accessibilityIdentifier("photoPreview")
            } else {
                KitEmpty(systemName: "text.viewfinder", title: "Point at any text", message: "Signs, menus, labels and letters.")
            }
            if busy {
                ProgressView("Translating…")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 320)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button { openCamera() } label: { Label("Camera", systemImage: "camera.fill") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("takePhotoButton")
            PhotosPicker(selection: $pickerItem, matching: .images) { Label("Photos", systemImage: "photo.on.rectangle") }
                .buttonStyle(KitSecondaryButtonStyle())
                .accessibilityIdentifier("choosePhotoButton")
        }
        .disabled(busy)
    }

    @ViewBuilder private var results: some View {
        if let entry {
            HStack(spacing: 8) {
                LangBadge(id: entry.sourceID, size: 32)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel("to")
                LangBadge(id: entry.targetID, size: 32)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in lineRow(line) }
            }
            .kitCard()
            EntryActions(entry: entry)
        }
    }

    private func lineRow(_ line: PhotoLine) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(line.source).font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier("lineSource")
            Text(line.target).font(.headline).accessibilityIdentifier("lineTarget")
            if line.id != lines.last?.id { Divider().padding(.top, 8) }
        }
        .textSelection(.enabled)
        .padding(.vertical, 6)
    }

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            errorText = "This device has no camera. Choose a photo instead."
            return
        }
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) {
                errorText = nil
                showCamera = true
            } else {
                errorText = "Allow the camera in Settings, or choose a photo instead."
            }
        }
    }

    private func useCaptured() {
        guard let image = captured else { return }
        captured = nil
        read(image)
    }

    private func load(_ item: PhotosPickerItem) {
        guard !busy else { return }
        busy = true // a photo from iCloud can take a while
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            pickerItem = nil
            busy = false
            if let data, let image = UIImage(data: data) {
                read(image)
            } else {
                errorText = PhotoTextFailure.unreadable.localizedDescription
            }
        }
    }

    private func read(_ image: UIImage) {
        guard !busy else { return }
        speech.stop()
        photo = image
        lines = []
        entry = nil
        errorText = nil
        busy = true
        let source = model.pair.source
        let target = model.pair.target
        Task {
            do {
                let found = try await PhotoTextReader.lines(in: image, languageID: source)
                let output = try await model.translate(found, from: source, to: target)
                var rows: [PhotoLine] = []
                for (index, pair) in zip(found, output.texts).enumerated() {
                    rows.append(PhotoLine(id: index, source: pair.0, target: pair.1))
                }
                lines = rows
                let saved = TranslationEntry(kind: .photo, sourceID: output.source, targetID: target,
                                             sourceText: found.joined(separator: "\n"),
                                             targetText: output.texts.joined(separator: "\n"))
                model.history.add(saved)
                entry = saved
            } catch {
                errorText = model.message(for: error)
            }
            busy = false
        }
    }
}

struct PhotoCapture: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(nil)
        }
    }
}
