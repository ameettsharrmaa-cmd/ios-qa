import SwiftUI
import PhotosUI
import UIKit

@MainActor
struct OcrView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var picture: UIImage?
    @State private var text: String?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Extract text (OCR)", onBack: { router.pop() })
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button(picture == nil ? "Pick an image" : "Pick another image") { pick() }
                        .buttonStyle(WideFilledButtonStyle())
                        .accessibilityIdentifier("ocrPick")
                    preview
                    progress
                    errorText
                    result
                }
                .padding(16)
            }
        }
        .screenFrame()
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            load(item)
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let picture {
            Image(uiImage: picture)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity)
                .frame(height: 200)
                .accessibilityLabel("Selected image")
                .accessibilityIdentifier("ocrImage")
        }
    }

    @ViewBuilder
    private var progress: some View {
        if working {
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.large)
                    .tint(Palette.brandBlue)
                Text("Recognizing text…")
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.onSurface)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var errorText: some View {
        if let error {
            Text(error)
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.error)
                .accessibilityIdentifier("ocrError")
        }
    }

    @ViewBuilder
    private var result: some View {
        if let text {
            Text(text)
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurface)
                .textSelection(.enabled)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
                .accessibilityIdentifier("ocrText")
            HStack(spacing: 12) {
                Button("Copy") { overlays.copyToClipboard(text) }
                    .buttonStyle(OutlinedButtonStyle())
                    .accessibilityIdentifier("ocrCopy")
                Button {
                    overlays.share = ShareUtils.textRequest(text)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.up")
                        Text("Share")
                    }
                }
                .buttonStyle(OutlinedButtonStyle())
                .accessibilityIdentifier("ocrShare")
            }
        }
    }

    private func pick() {
        if LaunchSetup.sampleScan {
            recognize(SampleContent.invoicePage())
        } else {
            showPhotos = true
        }
    }

    private func load(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task { @MainActor in
            let data = try? await item.loadTransferable(type: Data.self)
            photoItem = nil
            if let data { recognize(data) }
        }
    }

    private func recognize(_ data: Data) {
        guard let image = UIImage(data: data) else {
            picture = nil
            text = nil
            error = "Text recognition failed"
            return
        }
        picture = image
        text = nil
        error = nil
        working = true
        Task { @MainActor in
            do {
                let found = try await OcrService.recognize(image)
                Analytics.log("ocr_used", ["chars": "\(found.count)"])
                let blank: Bool = found.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                text = blank ? nil : found
                error = blank ? "No text found in this image" : nil
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
