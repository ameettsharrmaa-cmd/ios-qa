import PDFKit
import PhotosUI
import SwiftUI
import UIKit

/// The signature pad: draw with a finger or import a photo of a signature, Clear to start again, the check mark to apply.
@MainActor
struct SignaturePadView: View {
    @EnvironmentObject private var app: AppModel

    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var hasDrawn = false
    @State private var canvasSize: CGSize = .zero

    // A signature from a photo takes the place of the drawing until Clear.
    @State private var photo: UIImage?
    @State private var photoData: Data?
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var importing = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Add Signature", titleSize: 15, onBack: { app.signaturePadBack() }, actions: {
                BarTextButton(title: "Clear", id: "signatureClear") {
                    strokes = []
                    current = []
                    hasDrawn = false
                    photo = nil
                    photoData = nil
                }
                BarIcon(symbol: "checkmark", label: "Done", id: "signatureDone", enabled: hasDrawn || photoData != nil) { done() }
            })
            VStack(alignment: .leading, spacing: 12) {
                Text("Sign with your finger below, or import a photo of your signature")
                    .font(.system(size: 13))
                    .foregroundStyle(Pal.textSecondary)
                if let photo {
                    photoPreview(photo)
                } else {
                    pad
                }
                OutlineButton(title: "Import from Gallery", symbol: "photo.on.rectangle", enabled: !importing, fullWidth: true,
                              id: "signatureImport") { importFromGallery() }
                Text("Tip: tap Clear to redo, the check mark to apply.").font(.system(size: 11)).foregroundStyle(Pal.textHint)
            }
            .padding(16)
            .screenBackground()
        }
        .background(Pal.surfaceWhite)
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            if let item { loadPhoto(item) }
        }
    }

    private func photoPreview(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .accessibilityLabel("Imported signature")
            .accessibilityIdentifier("signaturePhoto")
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Pal.borderGray, lineWidth: 1))
    }

    /// In a test run an invented photo stands in for the photo library, which is never opened.
    private func importFromGallery() {
        if LaunchSetup.mockPicker || LaunchSetup.sampleScan {
            usePhoto(SignatureRaster.samplePhoto())
        } else {
            showPhotos = true
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem) {
        photoItem = nil
        importing = true
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                usePhoto(image)
            } else {
                importing = false
                app.showToast("This picture could not be opened")
            }
        }
    }

    /// Takes the ink out of the photo and shows it in place of the drawing.
    private func usePhoto(_ image: UIImage) {
        importing = true
        Task {
            do {
                let png: Data = try await Background.run { () throws -> Data in
                    guard let ink = SignatureRaster.fromPhoto(image), let data = ink.pngData() else {
                        throw SignatureStamper.StampError.nothingDrawn
                    }
                    return data
                }
                strokes = []
                current = []
                hasDrawn = false
                photo = UIImage(data: png)
                photoData = png
            } catch {
                app.showToast("No signature found in this picture. Use dark ink on plain paper.")
            }
            importing = false
        }
    }

    private var pad: some View {
        GeometryReader { proxy in
            Canvas { context, _ in
                for stroke in strokes + [current] where stroke.count > 1 {
                    var path = Path()
                    path.addLines(stroke)
                    context.stroke(path, with: .color(Color.black), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
            }
            .background(Color.white)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        current.append(value.location)
                        hasDrawn = true
                    }
                    .onEnded { _ in
                        if current.count == 1, let point = current.first {
                            // A tap is a dot: a very short line, so it can be seen.
                            current.append(CGPoint(x: point.x + 1.5, y: point.y))
                        }
                        strokes.append(current)
                        current = []
                    }
            )
            .onAppear { canvasSize = proxy.size }
            .onChange(of: proxy.size) { _, size in canvasSize = size }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Pal.borderGray, lineWidth: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement()
        .accessibilityLabel("Signature pad")
        .accessibilityIdentifier("signatureCanvas")
    }

    private func done() {
        if let photo, let photoData {
            app.signaturePadDone(photo: photoData, width: Int(photo.size.width), height: Int(photo.size.height))
            return
        }
        let all = (strokes + [current]).filter { $0.count >= 2 }
        app.signaturePadDone(strokes: all, width: Int(canvasSize.width), height: Int(canvasSize.height))
    }
}

/// Drag-and-drop signature placement: shows the PDF page with the drawn signature on it. Confirm reports the
/// chosen position as page fractions (x from the left, y from the bottom).
@MainActor
struct PlaceSignatureView: View {
    @EnvironmentObject private var app: AppModel

    @State private var pageImage: UIImage?
    /// Height / width of the page.
    @State private var pageAspect: CGFloat = 1.414
    @State private var loaded = false
    /// The signature's top-left corner as fractions of the page. Its width is fixed at 38% of the page.
    @State private var fracX: CGFloat = 0.3
    @State private var fracYTop: CGFloat = 0.55
    @State private var dragStart: CGPoint?

    private let widthFrac: CGFloat = 0.38

    /// The signature as a picture, made once.
    @State private var signatureImage: UIImage?

    private var signatureAspect: CGFloat {
        guard let pending = app.pendingSignature, pending.canvasW > 0 else { return 0.4 }
        return CGFloat(pending.canvasH) / CGFloat(pending.canvasW)
    }

    /// Signature height as a fraction of the page height.
    private var heightFrac: CGFloat { widthFrac * signatureAspect / pageAspect }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Drag the signature into place", titleSize: 15, onBack: { app.placeSignatureCancel() }, actions: {
                BarTextButton(title: "Confirm", id: "placeConfirm", weight: .medium) { confirm() }
            })
            GeometryReader { proxy in
                page(in: proxy.size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .background(Pal.surfaceGray)
            Text("Drag the signature, then tap Confirm")
                .font(.system(size: 12))
                .foregroundStyle(Pal.textSecondary)
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(Pal.surfaceGray)
        }
        .background(Pal.surfaceGray)
        .task { await load() }
    }

    private func load() async {
        if let pending = app.pendingSignature {
            if let photo = pending.photo {
                signatureImage = UIImage(data: photo)
            } else {
                signatureImage = SignatureRaster.image(strokes: pending.strokes, width: pending.canvasW, height: pending.canvasH)
            }
        }
        guard let request = app.signRequest, let document = PDFDocument(url: request.url), document.pageCount > 0 else {
            loaded = true
            return
        }
        let index: Int = min(max(request.page, 0), document.pageCount - 1)
        if let page = document.page(at: index) {
            pageAspect = PDFOpen.aspect(of: page)
            pageImage = PDFOpen.image(of: page, width: 1080)
        }
        loaded = true
    }

    @ViewBuilder private func page(in available: CGSize) -> some View {
        if let pageImage {
            // As wide as the screen, or smaller when the page would be taller than the space.
            let pageW: CGFloat = min(available.width, available.height / max(pageAspect, 0.1))
            let pageH: CGFloat = pageW * pageAspect
            let sigW: CGFloat = pageW * widthFrac
            let sigH: CGFloat = sigW * signatureAspect
            ZStack(alignment: .topLeading) {
                Image(uiImage: pageImage)
                    .resizable()
                    .frame(width: pageW, height: pageH)
                    .accessibilityLabel("PDF page")
                    .accessibilityIdentifier("placePage")
                if let signatureImage {
                    Image(uiImage: signatureImage)
                        .resizable()
                        .frame(width: sigW, height: sigH)
                        .contentShape(Rectangle())
                        .offset(x: fracX * pageW, y: fracYTop * pageH)
                        .gesture(drag(pageW: pageW, pageH: pageH, sigH: sigH))
                        .accessibilityLabel("Signature")
                        .accessibilityIdentifier("placeSignature")
                }
            }
            .frame(width: pageW, height: pageH)
            .background(Color.white)
        } else if loaded {
            Text("Could not open file").foregroundStyle(Pal.textSecondary).padding(24)
        } else {
            ProgressView().tint(Pal.docxBlue).padding(40)
        }
    }

    private func drag(pageW: CGFloat, pageH: CGFloat, sigH: CGFloat) -> some Gesture {
        DragGesture()
            .onChanged { value in
                let start = dragStart ?? CGPoint(x: fracX, y: fracYTop)
                if dragStart == nil { dragStart = start }
                let maxTop: CGFloat = max(1 - sigH / max(pageH, 1), 0)
                fracX = min(max(start.x + value.translation.width / max(pageW, 1), 0), 1 - widthFrac)
                fracYTop = min(max(start.y + value.translation.height / max(pageH, 1), 0), maxTop)
            }
            .onEnded { _ in dragStart = nil }
    }

    private func confirm() {
        let yFromBottom: CGFloat = min(max(1 - fracYTop - heightFrac, 0), 1)
        let x: CGFloat = min(max(fracX, 0), 1 - widthFrac)
        app.placeSignatureConfirm(xFrac: x, yFrac: yFromBottom, widthFrac: widthFrac)
    }
}
