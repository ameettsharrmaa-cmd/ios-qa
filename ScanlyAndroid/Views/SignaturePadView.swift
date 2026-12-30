import PhotosUI
import SwiftUI
import UIKit

@MainActor
struct SignaturePadView: View {
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var importing = false

    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var canvasSize = CGSize.zero

    /// Stroke width on screen, in points: 8 px in the saved picture.
    private let lineWidth: CGFloat = SignatureRenderer.strokeWidth / SignatureRenderer.pixelsPerPoint

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Draw signature", onBack: { router.pop() }) {
                ProChip()
                    .padding(.trailing, 8)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Draw your signature in the box, or import a photo of it from your gallery. Then place it on any page.")
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.leading)
                    .accessibilityIdentifier("signatureHint")
                pad
                    .frame(height: 260)
                    .padding(.top, 16)
                Button {
                    importFromGallery()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Import from gallery")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(importing)
                .padding(.top, 12)
                .accessibilityLabel("Import from gallery")
                .accessibilityIdentifier("signatureImport")
                Spacer(minLength: 16)
                HStack(spacing: 10) {
                    Button("Clear") {
                        strokes = []
                        current = []
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(width: 116)
                    .accessibilityIdentifier("signatureClear")
                    Button {
                        save()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .bold))
                            Text("Save signature")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 54, radius: 18, font: Typo.font(16, .bold)))
                    .disabled(strokes.isEmpty)
                    .accessibilityLabel("Save signature")
                    .accessibilityIdentifier("signatureSave")
                }
            }
            .padding(.horizontal, Metrics.side)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
        .screenFrame()
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            if let item { loadPhoto(item) }
        }
    }

    /// A photo of a signature from the gallery. In a test run an invented photo stands in for the picker.
    private func importFromGallery() {
        if LaunchSetup.sampleScan {
            useSignaturePhoto(SignatureRenderer.samplePhoto())
        } else {
            showPhotos = true
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem) {
        importing = true
        Task { @MainActor in
            let data: Data? = try? await item.loadTransferable(type: Data.self)
            photoItem = nil
            guard let data, let image = UIImage(data: data) else {
                importing = false
                overlays.showToast("This picture could not be opened")
                return
            }
            useSignaturePhoto(image)
        }
    }

    /// Takes the ink out of the photo, saves it as the signature and goes back.
    private func useSignaturePhoto(_ image: UIImage) {
        importing = true
        let file = repo.store.signatureFile()
        Task { @MainActor in
            let saved: Bool = await Task.detached(priority: .userInitiated) { () -> Bool in
                guard let ink = SignatureRenderer.fromPhoto(image), let data = ink.pngData() else { return false }
                return (try? data.write(to: file, options: [.atomic])) != nil
            }.value
            importing = false
            if saved {
                overlays.showToast("Signature imported")
                router.pop()
            } else {
                overlays.showToast("No signature found in this picture. Use dark ink on plain paper.", long: true)
            }
        }
    }

    private var pad: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return GeometryReader { geo in
            Canvas { context, _ in
                var lines = strokes
                if !current.isEmpty { lines.append(current) }
                for points in lines {
                    guard let first = points.first else { continue }
                    var path = Path()
                    path.move(to: first)
                    if points.count == 1 {
                        path.addLine(to: CGPoint(x: first.x + 0.4, y: first.y + 0.4))
                    } else {
                        for p in points.dropFirst() { path.addLine(to: p) }
                    }
                    context.stroke(path, with: .color(.black),
                                   style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
            }
            .background {
                // The dotted line to sign on, with its small cross: on screen only, never in the saved picture.
                SignatureGuide()
                    .stroke(Palette.faint, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 8]))
                    .background(Color.white)
            }
            .clipShape(shape)
            .overlay(shape.stroke(Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in current.append(value.location) }
                    .onEnded { _ in
                        if !current.isEmpty { strokes.append(current) }
                        current = []
                    }
            )
            .onAppear { canvasSize = geo.size }
            .onChange(of: geo.size) { _, size in canvasSize = size }
            .accessibilityElement()
            .accessibilityLabel("Signature pad")
            .accessibilityIdentifier("signatureCanvas")
        }
    }

    /// Saves the drawing as a transparent PNG cut to the ink, then goes back.
    private func save() {
        let scale: CGFloat = SignatureRenderer.pixelsPerPoint
        let pixelStrokes: [[CGPoint]] = strokes.map { points in
            points.map { CGPoint(x: $0.x * scale, y: $0.y * scale) }
        }
        let pixelCanvas = CGSize(width: canvasSize.width * scale, height: canvasSize.height * scale)
        let file = repo.store.signatureFile()
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                if let image = SignatureRenderer.render(strokes: pixelStrokes, canvas: pixelCanvas),
                   let data = image.pngData() {
                    try? data.write(to: file, options: [.atomic])
                }
            }.value
            router.pop()
        }
    }
}

/// The line to sign on, near the bottom of the box.
struct SignatureGuide: Shape {
    func path(in rect: CGRect) -> Path {
        let y: CGFloat = rect.height * 0.79
        var path = Path()
        path.move(to: CGPoint(x: 30, y: y))
        path.addLine(to: CGPoint(x: rect.width - 30, y: y))
        return path
    }
}
