import SwiftUI
import UIKit

/// Cover pictures, kept in a small memory cache.
@MainActor
enum CoverImages {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 60
        return cache
    }()

    static func cached(_ id: UUID) -> UIImage? { cache.object(forKey: id.uuidString as NSString) }

    static func load(_ id: UUID, from url: URL) async -> UIImage? {
        if let image = cached(id) { return image }
        let loaded = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
            return image.preparingForDisplay() ?? image
        }.value
        if let loaded { cache.setObject(loaded, forKey: id.uuidString as NSString) }
        return loaded
    }

    /// For the lock screen: the book's own cover, or a picture of the drawn one.
    static func image(for book: EPBook, url: URL?) -> UIImage? {
        if let image = cached(book.id) { return image }
        if let url, let data = try? Data(contentsOf: url), let image = UIImage(data: data) { return image }
        let renderer = ImageRenderer(content: DrawnCover(title: book.title, author: book.author)
            .frame(width: 400, height: 540))
        return renderer.uiImage
    }
}

/// A book's cover at the shape of a paperback. Drawn when the file has none.
@MainActor
struct BookCover: View {
    @EnvironmentObject var library: LibraryStore
    let book: EPBook
    var corner: CGFloat = 14
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .aspectRatio(0.74, contentMode: .fit)
            .overlay {
                if let shown = image ?? CoverImages.cached(book.id) {
                    Image(uiImage: shown).resizable().scaledToFill()
                } else {
                    DrawnCover(title: book.title, author: book.author)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).stroke(Color.primary.opacity(0.08)))
            .task(id: book.id) {
                image = nil
                if let url = library.coverURL(book) { image = await CoverImages.load(book.id, from: url) }
            }
            .accessibilityHidden(true)
    }
}

/// A simple blue cover: the title over a few rolling hills whose shape depends on the title.
struct DrawnCover: View {
    let title: String
    var author = ""

    private struct Shades {
        let top: Color
        let bottom: Color
        let hills: Color
    }

    private static let shades: [Shades] = [
        Shades(top: Color(red: 0.15, green: 0.39, blue: 0.92), bottom: Color(red: 0.22, green: 0.64, blue: 0.97), hills: .white),
        Shades(top: Color(red: 0.07, green: 0.18, blue: 0.45), bottom: Color(red: 0.15, green: 0.39, blue: 0.92), hills: Color(red: 0.55, green: 0.80, blue: 1)),
        Shades(top: Color(red: 0.32, green: 0.68, blue: 0.98), bottom: Color(red: 0.66, green: 0.86, blue: 1), hills: Color(red: 0.10, green: 0.30, blue: 0.75)),
        Shades(top: Color(red: 0.09, green: 0.33, blue: 0.66), bottom: Color(red: 0.25, green: 0.55, blue: 0.85), hills: Color(red: 0.80, green: 0.92, blue: 1))
    ]

    /// Stable between launches, unlike hashValue.
    static func seed(_ title: String) -> Int {
        title.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) % 100_003 }
    }

    var body: some View {
        let seed = Self.seed(title)
        let shade = Self.shades[seed % Self.shades.count]
        let sunX: CGFloat = 0.25 + CGFloat(seed % 7) * 0.07
        let phase = Double(seed % 13)
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [shade.top, shade.bottom], startPoint: .top, endPoint: .bottom)
                Circle()
                    .fill(shade.hills.opacity(0.85))
                    .frame(width: geo.size.width * 0.24)
                    .position(x: geo.size.width * sunX, y: geo.size.height * 0.56)
                Hill(phase: phase, base: 0.68).fill(shade.hills.opacity(0.35))
                Hill(phase: phase + 2.2, base: 0.80).fill(shade.hills.opacity(0.75))
                VStack(alignment: .leading, spacing: geo.size.height * 0.02) {
                    Text(title)
                        .font(.system(size: geo.size.width * 0.125, weight: .bold, design: .serif))
                        .lineLimit(4)
                        .minimumScaleFactor(0.6)
                    if !author.isEmpty {
                        Text(author).font(.system(size: geo.size.width * 0.07, weight: .medium)).lineLimit(1).opacity(0.85)
                    }
                }
                .foregroundStyle(.white)
                .padding(geo.size.width * 0.09)
            }
        }
    }
}

private struct Hill: Shape {
    let phase: Double
    /// Height of the hill line, as a share of the cover from the top.
    let base: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for step in 0...24 {
            let t = Double(step) / 24
            let wave = sin(t * 4.4 + phase) * 0.05
            let y = rect.minY + rect.height * CGFloat(base + wave)
            path.addLine(to: CGPoint(x: rect.minX + rect.width * CGFloat(t), y: y))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
