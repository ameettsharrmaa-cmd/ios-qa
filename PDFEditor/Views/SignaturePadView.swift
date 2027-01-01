import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Draw a signature once, or bring one in from Photos or Files; it's saved on this iPhone and reused for every document.
struct SignaturePadView: View {
    let onSave: (SavedSignature) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    /// A signature taken from a picture or a PDF, shown in place of the drawing.
    @State private var imported: SavedSignature?
    @State private var photoItem: PhotosPickerItem?
    @State private var showFiles = false
    @State private var importProblem = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                HStack(spacing: 14) {
                    Picture(QuickAction.sign.picture, width: 64, height: 50)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sign with your finger").font(.headline)
                        Text("Or bring your signature in from Photos or Files. Saved on this iPhone only.")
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
                .overlay {
                    if let imported {
                        SignatureStrokes(signature: imported)
                            .padding(24)
                            .background(Color.white)
                            .accessibilityIdentifier("importedSignature")
                    }
                }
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
                        .onChanged { if imported == nil { current.append($0.location) } }
                        .onEnded { _ in
                            guard imported == nil else { return }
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
                    .stroke(isEmpty ? Kit.line : Kit.blue, lineWidth: 2))
                .accessibilityElement()
                .accessibilityLabel("Signature pad")
                .accessibilityIdentifier("signatureCanvas")

                HStack {
                    Button { _ = strokes.popLast() } label: {
                        Label("Undo Stroke", systemImage: "arrow.uturn.backward").frame(minHeight: 44)
                    }
                    .disabled(strokes.isEmpty || imported != nil)
                    Spacer()
                    Button(role: .destructive) { strokes = []; imported = nil } label: {
                        Label("Clear", systemImage: "trash").frame(minHeight: 44)
                    }
                    .tint(.red)
                    .disabled(isEmpty)
                }
                .font(.subheadline.weight(.semibold))
                HStack(spacing: 12) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("From Photos", systemImage: "photo").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("signatureFromPhotos")
                    Button { showFiles = true } label: {
                        Label("From Files", systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("signatureFromFiles")
                }
                .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Button("Save Signature") { save() }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .disabled(isEmpty)
                    .accessibilityIdentifier("saveSignatureButton")
            }
            .padding(16)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Your Signature")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!isEmpty)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    let data = try? await item.loadTransferable(type: Data.self)
                    use(data.flatMap { SignatureImport.signature(fromImageData: $0) })
                    photoItem = nil
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .pdf]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                use(SignatureImport.signature(fromFile: url))
            }
            .alert("No signature found", isPresented: $importProblem) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Use a picture or PDF with a dark signature on plain light paper, without other writing around it.")
            }
        }
    }

    private var isEmpty: Bool { strokes.isEmpty && imported == nil }

    /// Shows an imported signature, or says that none was found.
    private func use(_ signature: SavedSignature?) {
        if let signature {
            strokes = []
            current = []
            imported = signature
        } else {
            importProblem = true
        }
    }

    private func save() {
        guard let sig = imported ?? SavedSignature.trimmed(strokes: strokes) else { return }
        onSave(sig)
        dismiss()
    }
}
