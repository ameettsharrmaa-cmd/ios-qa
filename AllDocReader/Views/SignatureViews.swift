import PDFKit
import SwiftUI
import UIKit

/// The signature pad: draw with a finger, Clear to start again, the check mark to apply.
@MainActor
struct SignaturePadView: View {
    @EnvironmentObject private var app: AppModel

    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var hasDrawn = false
    @State private var canvasSize: CGSize = .zero

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Add Signature", titleSize: 15, onBack: { app.signaturePadBack() }, actions: {
                BarTextButton(title: "Clear", id: "signatureClear") {
                    strokes = []
                    current = []
                    hasDrawn = false
                }
                BarIcon(symbol: "checkmark", label: "Done", id: "signatureDone", enabled: hasDrawn) { done() }
            })
            VStack(alignment: .leading, spacing: 12) {
                Text("Sign with your finger below").font(.system(size: 13)).foregroundStyle(Pal.textSecondary)
                pad
                Text("Tip: tap Clear to redo, the check mark to apply.").font(.system(size: 11)).foregroundStyle(Pal.textHint)
            }
            .padding(16)
            .screenBackground()
        }
        .background(Pal.surfaceWhite)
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

    /// The drawn signature as a picture, made once.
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
            signatureImage = SignatureRaster.image(strokes: pending.strokes, width: pending.canvasW, height: pending.canvasH)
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
