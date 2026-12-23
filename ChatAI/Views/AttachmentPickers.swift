import AVFoundation
import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

enum AttachKind: String, Identifiable {
    case file
    case paste
    case camera
    case cameraOff
    case library

    var id: String { rawValue }

    /// The camera when the device has one (the simulator doesn't), else the photo library.
    @MainActor static var cameraOrLibrary: AttachKind {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return .library }
        // Without permission the camera would only show a black picture.
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted: return .cameraOff
        default: return .camera
        }
    }
}

enum AttachmentResult {
    case text(title: String, text: String)
    case failure(String)
}

/// Presents the file importer, paste sheet, camera or photo picker and turns the choice into text.
@MainActor
struct AttachmentPickers: ViewModifier {
    @Binding var kind: AttachKind?
    let onResult: (AttachmentResult) -> Void
    @State private var photoItem: PhotosPickerItem?
    @State private var reading = false
    @Environment(\.openURL) private var openURL

    init(kind: Binding<AttachKind?>, onResult: @escaping (AttachmentResult) -> Void) {
        _kind = kind
        self.onResult = onResult
    }

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: binding(.file), allowedContentTypes: [.plainText, .pdf]) { result in
                importFile(result)
            }
            .sheet(isPresented: binding(.paste)) {
                PasteTextSheet { text in
                    onResult(.text(title: "Pasted text", text: text))
                }
            }
            .fullScreenCover(isPresented: binding(.camera)) {
                CameraPicker { image in
                    kind = nil
                    if let image { readText(in: image) }
                }
                .ignoresSafeArea()
            }
            .alert("The camera is off", isPresented: binding(.cameraOff)) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow the camera for Chat AI in Settings to take a photo.")
            }
            .photosPicker(isPresented: binding(.library), selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                loadPhoto(item)
            }
            .overlay {
                if reading {
                    ProgressView("Reading text…")
                        .tint(Kit.blue)
                        .padding(24)
                        .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                        .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
                }
            }
    }

    private func binding(_ target: AttachKind) -> Binding<Bool> {
        Binding(
            get: { kind == target },
            set: { shown in if !shown && kind == target { kind = nil } }
        )
    }

    private func importFile(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            reading = true
            Task {
                // Not on the main thread: a large file would freeze the screen.
                let text = await Task.detached(priority: .userInitiated) { () -> String in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return DocumentText.extract(from: url) ?? ""
                }.value
                reading = false
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    onResult(.failure("No readable text in that file. For a scanned page, try Photo Text."))
                } else {
                    onResult(.text(title: url.deletingPathExtension().lastPathComponent, text: text))
                }
            }
        case .failure:
            onResult(.failure("Couldn't open that file."))
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem) {
        reading = true
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            photoItem = nil
            if let data, let image = UIImage(data: data) {
                readText(in: image)
            } else {
                reading = false
                onResult(.failure("Couldn't load that photo."))
            }
        }
    }

    private func readText(in image: UIImage) {
        reading = true
        Task {
            let text = await TextRecognizer.recognize(image)
            reading = false
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                onResult(.failure("No text found in that photo."))
            } else {
                onResult(.text(title: "Photo text", text: text))
            }
        }
    }
}

@MainActor
struct PasteTextSheet: View {
    let onUse: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    init(onUse: @escaping (String) -> Void) {
        self.onUse = onUse
    }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    KitIconBox(systemName: "doc.on.clipboard", size: 44)
                    Text("Paste an article, notes or any text, then ask questions about it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                PasteButton(payloadType: String.self) { strings in
                    let joined = strings.joined(separator: "\n")
                    Task { @MainActor in text = joined }
                }
                .labelStyle(.titleAndIcon)
                .tint(Kit.blue)
                TextEditor(text: $text)
                    .padding(12)
                    .scrollContentBackground(.hidden)
                    .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous).stroke(Kit.line))
                    .accessibilityIdentifier("pasteEditor")
                Text(DocumentText.isTooLong(text)
                     ? "\(text.count) characters. Long text will be shortened to fit."
                     : "\(text.count) characters")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Paste Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Text") {
                        onUse(text)
                        dismiss()
                    }
                    .disabled(isEmpty)
                    .accessibilityIdentifier("usePasteButton")
                }
            }
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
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

struct AvailabilityView: View {
    let availability: AIAvailability
    let onRetry: () -> Void
    @Environment(\.openURL) private var openURL

    init(availability: AIAvailability, onRetry: @escaping () -> Void) {
        self.availability = availability
        self.onRetry = onRetry
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: availability.icon)
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 104, height: 104)
                    .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
                Text(availability.title)
                    .font(.title2.bold())
                    .accessibilityIdentifier("availabilityTitle")
                Text(availability.message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if availability == .modelNotReady {
                    ProgressView().tint(Kit.blue)
                }
                buttons
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .kitCard(padding: 22)
            .padding(16)
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            if availability == .appleIntelligenceNotEnabled {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(KitPrimaryButtonStyle())
            }
            Button("Check Again", action: onRetry)
                .buttonStyle(KitSecondaryButtonStyle())
                .accessibilityIdentifier("checkAgainButton")
        }
        .padding(.top, 8)
    }
}
