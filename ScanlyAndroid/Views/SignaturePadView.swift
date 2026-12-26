import SwiftUI
import UIKit

@MainActor
struct SignaturePadView: View {
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter

    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var canvasSize = CGSize.zero

    /// Stroke width on screen, in points: 8 px in the saved picture.
    private let lineWidth: CGFloat = SignatureRenderer.strokeWidth / SignatureRenderer.pixelsPerPoint

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Draw signature", onBack: { router.pop() })
            VStack(alignment: .leading, spacing: 0) {
                Text("Sign in the box below. It will be saved and can be placed on any page.")
                    .font(Typo.bodyMedium)
                    .foregroundStyle(Palette.onSurfaceVariant)
                pad
                    .padding(.vertical, 16)
                HStack(spacing: 12) {
                    Button("Clear") {
                        strokes = []
                        current = []
                    }
                    .buttonStyle(WideOutlinedButtonStyle())
                    .accessibilityIdentifier("signatureClear")
                    Button("Save signature") { save() }
                        .buttonStyle(WideFilledButtonStyle())
                        .disabled(strokes.isEmpty)
                        .accessibilityIdentifier("signatureSave")
                }
            }
            .padding(16)
        }
        .screenFrame()
    }

    private var pad: some View {
        GeometryReader { geo in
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
            .background(Color.white)
            .border(Palette.outline, width: 1)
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
