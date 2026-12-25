import SwiftUI
import PDFKit

/// First pages of PDFs as cover images, rendered off the main thread and kept in a small cache.
enum CoverLoader {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 40
        return cache
    }()

    static func pdfCover(_ url: URL) async -> UIImage? {
        let key = url.path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let image = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let document = PDFDocument(url: url), !document.isLocked, let page = document.page(at: 0) else { return nil }
            return page.thumbnail(of: CGSize(width: 480, height: 640), for: .mediaBox)
        }.value
        if let image { cache.setObject(image, forKey: key) }
        return image
    }
}

/// Cover of a document: the first page of a PDF, or a drawn cover in the file type's colour.
/// Fills the frame it is given.
struct DocCover: View {
    let kind: DocKind
    let ext: String
    let url: URL?
    var cornerRadius: CGFloat = 12
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay(alignment: .top) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    TypeCover(tint: kind.tint, label: ext)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
            .task(id: url) {
                image = nil
                if kind == .pdf, let url { image = await CoverLoader.pdfCover(url) }
            }
    }
}

/// Simple landscape in one colour, with the file extension at the bottom.
struct TypeCover: View {
    let tint: Color
    let label: String

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                Color.white
                tint.opacity(0.22)
                Circle()
                    .fill(Color.white.opacity(0.9))
                    .frame(width: geo.size.width * 0.28, height: geo.size.width * 0.28)
                    .position(x: geo.size.width * 0.70, y: geo.size.height * 0.26)
                HillShape(left: 0.42, right: 0.62).fill(tint.opacity(0.55))
                HillShape(left: 0.78, right: 0.48).fill(tint)
                Text(label.uppercased())
                    .font(.system(size: max(7, geo.size.width * 0.17), weight: .heavy))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(geo.size.width * 0.09)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Fills everything below a sloping line; `left` and `right` are its heights from the top (0...1).
private struct HillShape: Shape {
    let left: CGFloat
    let right: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * left))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * right))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
