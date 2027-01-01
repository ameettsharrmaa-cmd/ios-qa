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

/// What happens when the page itself is touched. Points are in the view's coordinates.
struct PageTouch {
    var tap: (CGPoint) -> Void
    /// Off while a tool is on: a tap on linked words then belongs to the tool.
    var followsLinks: Bool
    /// Something lies here that follows the finger; otherwise the page scrolls.
    var canDrag: (CGPoint) -> Bool
    var drag: (UIGestureRecognizer.State, _ from: CGPoint, _ by: CGSize) -> Void
}

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let version: Int
    let proxy: PDFViewProxy
    let touch: PageTouch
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
        v.delegate = context.coordinator
        proxy.pdfView = v
        context.coordinator.lastVersion = version
        context.coordinator.lastDocument = document
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        v.addGestureRecognizer(tap)
        let drag = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.dragged(_:)))
        drag.maximumNumberOfTouches = 1
        drag.delegate = context.coordinator
        context.coordinator.drag = drag
        v.addGestureRecognizer(drag)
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

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, PDFViewDelegate {
        var parent: PDFKitView
        var lastVersion = 0
        var lastDocument: PDFDocument?
        weak var drag: UIPanGestureRecognizer?
        private var dragFrom: CGPoint = .zero

        init(_ parent: PDFKitView) { self.parent = parent }

        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
            if parent.touch.followsLinks { UIApplication.shared.open(url) }
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            if g.state == .ended { parent.touch.tap(g.location(in: g.view)) }
        }

        @objc func dragged(_ g: UIPanGestureRecognizer) {
            let by = g.translation(in: g.view)
            if g.state == .began {
                let now = g.location(in: g.view)
                dragFrom = CGPoint(x: now.x - by.x, y: now.y - by.y)
            }
            parent.touch.drag(g.state, dragFrom, CGSize(width: by.x, height: by.y))
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === drag, let pan = g as? UIPanGestureRecognizer else { return true }
            let now = pan.location(in: pan.view), by = pan.translation(in: pan.view)
            return parent.touch.canDrag(CGPoint(x: now.x - by.x, y: now.y - by.y))
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            g !== drag
        }

        /// The page scrolls only when the finger did not start on something that moves.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            g === drag && other is UIPanGestureRecognizer
        }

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

/// Move and resize a signature on the page before it's committed. Also used for anything on the page that was
/// picked up again: then `onRemove` is set, and a picture stands in for what is not a signature.
struct SignaturePlacementOverlay: View {
    let signature: SavedSignature?
    var picture: UIImage?
    var lineWidth: CGFloat = 2.5
    @Binding var rect: CGRect
    /// Where it starts, for the part of the screen without buttons; nil while the page is not laid out yet.
    let start: (CGRect) -> CGRect?
    var onRemove: (() -> Void)?
    let onCancel: () -> Void
    let onRedraw: () -> Void
    let onPlace: (CGRect) -> Void

    @State private var dragStart: CGRect?
    @State private var moved = false
    @State private var size: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.06)
                    .allowsHitTesting(false)

                content
                    .frame(width: max(rect.width, 1), height: max(rect.height, 1))
                    .background(Color.white.opacity(0.55))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Kit.blue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    )
                    // A thin signature is hard to hit: the finger may be a little beside it.
                    .contentShape(.interaction, Rectangle().inset(by: -22))
                    .gesture(moveGesture)
                    .accessibilityElement()
                    .accessibilityLabel(signature == nil ? "Drag to move" : "Signature, drag it anywhere")
                    .accessibilityIdentifier("signaturePlacement")
                    .position(x: rect.midX, y: rect.midY)

                // By itself and on top: inside the signature its drags were taken for moving.
                if signature != nil { resizeHandle.position(x: rect.maxX - 2, y: rect.maxY - 2) }

                VStack {
                    Text(onRemove != nil && signature == nil ? "Drag to move" : "Drag it anywhere · corner to resize")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 10)
                    Spacer()
                    if let onRemove { liftedControls(onRemove) } else { controls }
                }
            }
            .onAppear { setInitialRect(in: geo.size) }
        }
    }

    @ViewBuilder private var content: some View {
        if let signature {
            SignatureStrokes(signature: signature, lineWidth: lineWidth)
        } else if let picture {
            Image(uiImage: picture).resizable()
        } else {
            Color.clear
        }
    }

    private var aspect: CGFloat { signature?.aspect ?? (rect.width > 0 ? rect.height / rect.width : 0.35) }

    private func liftedControls(_ remove: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button(action: remove) { pill("Delete") }.accessibilityIdentifier("deleteMarkButton")
            Button { onPlace(rect) } label: { mainPill("Done") }.accessibilityIdentifier("doneMarkButton")
        }
        .buttonStyle(.plain)
        .padding(8)
        .background(Kit.card, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .padding(.bottom, 12)
    }

    private func mainPill(_ title: String) -> some View {
        Label(title, systemImage: "checkmark")
            .font(.headline)
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 20)
            .frame(minHeight: 48)
            .background(Kit.gradient, in: Capsule())
            .contentShape(Capsule())
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { onCancel() } label: { pill("Cancel") }
            Button { onRedraw() } label: { pill("Redraw") }
                .accessibilityIdentifier("redrawSignatureButton")
            Button { onPlace(rect) } label: { mainPill("Place") }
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
            .frame(width: 52, height: 52)
            .contentShape(Circle())
            .gesture(resizeGesture)
            .accessibilityElement()
            .accessibilityLabel("Resize signature")
            .accessibilityIdentifier("signatureResizeHandle")
    }

    // Measured on the screen: the signature itself moves under the finger, so its own coordinates gave half the way.
    private var moveGesture: some Gesture {
        DragGesture(coordinateSpace: .global)
            .onChanged { g in
                let start = dragStart ?? rect
                if dragStart == nil { dragStart = rect }
                moved = true
                rect = SignatureSpot.kept(start.offsetBy(dx: g.translation.width, dy: g.translation.height), in: size)
            }
            .onEnded { _ in dragStart = nil }
    }

    private var resizeGesture: some Gesture {
        DragGesture(coordinateSpace: .global)
            .onChanged { g in
                let start = dragStart ?? rect
                if dragStart == nil { dragStart = rect }
                moved = true
                let w = min(max(60, start.width + g.translation.width), 600)
                rect.size = CGSize(width: w, height: w * aspect)
            }
            .onEnded { _ in dragStart = nil }
    }

    private func setInitialRect(in size: CGSize) {
        self.size = size
        guard rect == .zero, size.width > 0 else { return }
        // Free of the hint at the top and the buttons at the bottom.
        let top: CGFloat = 50, bottom: CGFloat = 80
        let area = CGRect(x: 0, y: top, width: size.width, height: max(size.height - top - bottom, 60))
        rect = start(area) ?? SignatureSpot.start(page: area, area: area, aspect: aspect, ink: nil)
        settle(in: area, tries: 4)
    }

    /// A page that has only just opened gets its final size a moment later: look again, unless the user moved it.
    private func settle(in area: CGRect, tries: Int) {
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard !moved, dragStart == nil else { return }
            if let found = start(area), found != rect { rect = found; settle(in: area, tries: tries - 1) }
        }
    }
}
