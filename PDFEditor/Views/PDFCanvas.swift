import SwiftUI
import PDFKit

/// Lets SwiftUI code reach the live PDFView (for text selection and view ↔ page conversions).
final class PDFViewProxy {
    weak var pdfView: PDFView?
}

extension UIColor {
    /// Same colours as `Kit.page`, for UIKit views.
    static let kitPage = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.086, green: 0.059, blue: 0.059, alpha: 1)
            : UIColor(red: 0.988, green: 0.969, blue: 0.965, alpha: 1)
    }
}

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let version: Int
    let proxy: PDFViewProxy
    @Binding var currentPage: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.pageShadowsEnabled = true
        v.backgroundColor = .kitPage
        v.document = document
        proxy.pdfView = v
        context.coordinator.lastVersion = version
        context.coordinator.lastDocument = document
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)),
                                               name: .PDFViewPageChanged, object: v)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        context.coordinator.parent = self
        proxy.pdfView = v
        let c = context.coordinator
        if c.lastDocument !== document || c.lastVersion != version {
            c.lastDocument = document
            c.lastVersion = version
            let target = currentPage
            v.document = nil
            v.document = document
            if let page = document.page(at: min(max(target, 0), max(document.pageCount - 1, 0))) {
                v.go(to: page)
            }
        }
    }

    static func dismantleUIView(_ v: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject {
        var parent: PDFKitView
        var lastVersion = 0
        var lastDocument: PDFDocument?

        init(_ parent: PDFKitView) { self.parent = parent }

        @objc func pageChanged(_ n: Notification) {
            guard let v = n.object as? PDFView, let page = v.currentPage, let doc = v.document else { return }
            let i = doc.index(for: page)
            guard i != NSNotFound else { return }
            DispatchQueue.main.async { self.parent.currentPage = i }
        }
    }
}

enum CanvasEvent {
    case stroke([CGPoint])
    case shape(CGPoint, CGPoint)
    case tap(CGPoint)
}

/// Transparent layer above the page that captures pen strokes, shapes and taps.
/// Its coordinates are the PDFView's coordinates (both fill the same frame).
struct DrawingOverlay: View {
    let tool: EditTool
    let color: UIColor
    let width: CGFloat
    let onEvent: (CanvasEvent) -> Void
    @State private var points: [CGPoint] = []

    var body: some View {
        Canvas { ctx, _ in
            guard points.count > 1, let first = points.first, let last = points.last else { return }
            let shading = GraphicsContext.Shading.color(Color(uiColor: color))
            let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            switch tool {
            case .pen:
                var p = Path()
                p.addLines(points)
                ctx.stroke(p, with: shading, style: style)
            case .rectangle:
                ctx.stroke(Path(ShapeGeometry.rect(from: first, to: last)), with: shading, style: style)
            case .oval:
                ctx.stroke(Path(ellipseIn: ShapeGeometry.rect(from: first, to: last)), with: shading, style: style)
            case .arrow:
                let head = ShapeGeometry.arrowHead(from: first, to: last, length: 10 + width * 2)
                var p = Path()
                p.move(to: first)
                p.addLine(to: last)
                p.move(to: head.0)
                p.addLine(to: last)
                p.addLine(to: head.1)
                ctx.stroke(p, with: shading, style: style)
            default:
                break
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if points.isEmpty { points.append(g.startLocation) }
                    points.append(g.location)
                }
                .onEnded { g in finish(g) }
        )
        .accessibilityElement()
        .accessibilityLabel("Drawing area")
        .accessibilityIdentifier("drawingCanvas")
    }

    private func finish(_ g: DragGesture.Value) {
        let moved = ShapeGeometry.distance(g.startLocation, g.location)
        let captured = points
        points = []
        if tool.placesByTap {
            onEvent(.tap(g.location))
        } else if tool == .pen {
            if captured.count > 2 { onEvent(.stroke(captured)) }
        } else if moved > 8 {
            onEvent(.shape(g.startLocation, g.location))
        }
    }
}

/// Draws a saved signature scaled to fit its frame.
struct SignatureStrokes: View {
    let signature: SavedSignature
    var lineWidth: CGFloat = 2.5

    var body: some View {
        Canvas { ctx, size in
            let fit = PDFOps.fitRect(for: signature.canvas, in: CGRect(origin: .zero, size: size))
            let scale = signature.canvas.width > 0 ? fit.width / signature.canvas.width : 1
            for stroke in signature.strokes where stroke.count > 1 {
                var p = Path()
                p.addLines(stroke.map { CGPoint(x: fit.minX + $0.x * scale, y: fit.minY + $0.y * scale) })
                ctx.stroke(p, with: .color(Color(uiColor: Annotations.signatureColor)),
                           style: StrokeStyle(lineWidth: max(1, lineWidth * scale), lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// Move and resize a signature on the page before it's committed.
struct SignaturePlacementOverlay: View {
    let signature: SavedSignature
    let onCancel: () -> Void
    let onRedraw: () -> Void
    let onPlace: (CGRect) -> Void

    @State private var rect: CGRect = .zero
    @State private var dragStart: CGRect?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.06)
                    .allowsHitTesting(false)

                SignatureStrokes(signature: signature)
                    .frame(width: max(rect.width, 1), height: max(rect.height, 1))
                    .background(Color.white.opacity(0.55))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Kit.blue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    )
                    .overlay(alignment: .bottomTrailing) { resizeHandle }
                    .contentShape(Rectangle())
                    .gesture(moveGesture)
                    .accessibilityElement()
                    .accessibilityLabel("Signature, drag to move")
                    .accessibilityIdentifier("signaturePlacement")
                    .position(x: rect.midX, y: rect.midY)

                VStack {
                    Text("Drag to move · drag the corner to resize")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 10)
                    Spacer()
                    controls
                }
            }
            .onAppear { setInitialRect(in: geo.size) }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { onCancel() } label: { pill("Cancel") }
            Button { onRedraw() } label: { pill("Redraw") }
                .accessibilityIdentifier("redrawSignatureButton")
            Button { onPlace(rect) } label: {
                Label("Place", systemImage: "checkmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 48)
                    .background(Kit.gradient, in: Capsule())
                    .contentShape(Capsule())
            }
            .accessibilityIdentifier("placeSignatureButton")
        }
        .buttonStyle(.plain)
        .padding(8)
        .background(Kit.card, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func pill(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Kit.blue)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(Kit.tint, in: Capsule())
            .contentShape(Capsule())
    }

    private var resizeHandle: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(Kit.blue, in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .offset(x: 20, y: 20)
            .gesture(resizeGesture)
            .accessibilityLabel("Resize signature")
            .accessibilityIdentifier("signatureResizeHandle")
    }

    private var moveGesture: some Gesture {
        DragGesture()
            .onChanged { g in
                let start = dragStart ?? rect
                if dragStart == nil { dragStart = rect }
                rect.origin = CGPoint(x: start.minX + g.translation.width, y: start.minY + g.translation.height)
            }
            .onEnded { _ in dragStart = nil }
    }

    private var resizeGesture: some Gesture {
        DragGesture()
            .onChanged { g in
                let start = dragStart ?? rect
                if dragStart == nil { dragStart = rect }
                let w = min(max(60, start.width + g.translation.width), 600)
                rect.size = CGSize(width: w, height: w * signature.aspect)
            }
            .onEnded { _ in dragStart = nil }
    }

    private func setInitialRect(in size: CGSize) {
        guard rect == .zero, size.width > 0 else { return }
        let w = size.width * 0.5
        let h = w * signature.aspect
        rect = CGRect(x: (size.width - w) / 2, y: size.height * 0.5 - h / 2, width: w, height: h)
    }
}
