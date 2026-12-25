import SwiftUI

/// Draw a signature once; it's saved on this iPhone and reused for every document.
struct SignaturePadView: View {
    let onSave: (SavedSignature) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                HStack(spacing: 14) {
                    KitIconBox(systemName: "signature", size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sign with your finger").font(.headline)
                        Text("Saved on this iPhone only, ready for any PDF.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                Canvas { ctx, _ in
                    for stroke in strokes + [current] where stroke.count > 1 {
                        var p = Path()
                        p.addLines(stroke)
                        ctx.stroke(p, with: .color(Color(uiColor: Annotations.signatureColor)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    }
                }
                .background(Color.white)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 6) {
                        Image(systemName: "xmark").font(.caption2)
                        Rectangle().frame(height: 1)
                    }
                    .foregroundStyle(Color.gray.opacity(0.6))
                    .padding(.horizontal, 24)
                    .padding(.bottom, 44)
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { current.append($0.location) }
                        .onEnded { _ in
                            // A tap is a dot, as on an "i": a very short line, so it can be seen in the PDF.
                            if let p = current.first, Annotations.boundingRect(current).width < 1.5,
                               Annotations.boundingRect(current).height < 1.5 {
                                current = [p, CGPoint(x: p.x + 1.5, y: p.y)]
                            }
                            strokes.append(current)
                            current = []
                        }
                )
                .frame(height: 230)
                .clipShape(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous)
                    .stroke(strokes.isEmpty ? Kit.line : Kit.blue, lineWidth: 2))
                .accessibilityElement()
                .accessibilityLabel("Signature pad")
                .accessibilityIdentifier("signatureCanvas")

                HStack {
                    Button { _ = strokes.popLast() } label: {
                        Label("Undo Stroke", systemImage: "arrow.uturn.backward").frame(minHeight: 44)
                    }
                    .disabled(strokes.isEmpty)
                    Spacer()
                    Button(role: .destructive) { strokes = [] } label: {
                        Label("Clear", systemImage: "trash").frame(minHeight: 44)
                    }
                    .tint(.red)
                    .disabled(strokes.isEmpty)
                }
                .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Button("Save Signature") { save() }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .disabled(strokes.isEmpty)
                    .accessibilityIdentifier("saveSignatureButton")
            }
            .padding(16)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Your Signature")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!strokes.isEmpty)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func save() {
        guard let sig = SavedSignature.trimmed(strokes: strokes) else { return }
        onSave(sig)
        dismiss()
    }
}
