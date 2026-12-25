import SwiftUI
import PDFKit

private struct HeroBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Scrolling page made of a blue hero and a white sheet. Once the hero has scrolled away, a blue strip stays
/// behind the status bar (readable clock) and `floating` appears at the bottom.
struct ScanHeroPage<Hero: View, Content: View, Floating: View>: View {
    let hero: Hero
    let content: Content
    let floating: Floating
    @State private var heroGone = false

    init(@ViewBuilder hero: () -> Hero, @ViewBuilder content: () -> Content, @ViewBuilder floating: () -> Floating) {
        self.hero = hero()
        self.content = content()
        self.floating = floating()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero.background(heroReader)
                KitSheet { content }
            }
            .padding(.bottom, 90) // room for the floating button
        }
        .coordinateSpace(name: "scanHeroPage")
        .onPreferenceChange(HeroBottomKey.self) { bottom in heroGone = bottom < 30 }
        .background(Kit.page.ignoresSafeArea())
        .overlay(alignment: .top) {
            if heroGone {
                Color.clear.frame(height: 0).background(Kit.blue, ignoresSafeAreaEdges: .top)
            }
        }
        .overlay(alignment: .bottom) {
            if heroGone { floating.padding(.bottom, 12) }
        }
    }

    private var heroReader: some View {
        GeometryReader { geo in
            Color.clear.preference(key: HeroBottomKey.self, value: geo.frame(in: .named("scanHeroPage")).maxY)
        }
    }
}

/// Four rounded viewfinder corners, the same mark as in the app icon.
struct ScanCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 14
        let len: CGFloat = min(30, min(rect.width, rect.height) / 3)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + len))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + len, y: rect.minY))

        p.move(to: CGPoint(x: rect.maxX - len, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + len))

        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - len))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - len, y: rect.maxY))

        p.move(to: CGPoint(x: rect.minX + len, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - len))
        return p
    }
}

/// The big scan target in the home hero. Use as a Button label.
struct ScanTarget: View {
    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    var body: some View {
        VStack(spacing: 14) {
            paper
            Label("Scan", systemImage: "camera.fill")
                .font(.headline)
                .foregroundStyle(Kit.blue)
                .padding(.horizontal, 30)
                .frame(minHeight: 46)
                .background(Color.white, in: Capsule())
        }
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.16), in: shape)
        .overlay {
            ScanCorners()
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .padding(12)
        }
        .contentShape(shape)
    }

    private var paper: some View {
        VStack(alignment: .leading, spacing: 7) {
            line(34)
            line(26)
            line(34)
            line(20)
        }
        .frame(width: 56, height: 68)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            Capsule().fill(Kit.sky).frame(width: 104, height: 4)
                .overlay(Capsule().stroke(Color.white, lineWidth: 1))
        }
        .accessibilityHidden(true)
    }

    private func line(_ width: CGFloat) -> some View {
        Capsule().fill(Kit.blue.opacity(0.3)).frame(width: width, height: 4)
    }
}

/// First page of a PDF, drawn once and again when `stamp` (its modification date) changes.
struct PDFThumbnail: View {
    let url: URL
    let stamp: Date
    @State private var image: UIImage?

    private struct Key: Hashable {
        let url: URL
        let stamp: Date
    }

    var body: some View {
        Kit.tint
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
            }
            .aspectRatio(0.773, contentMode: .fit) // US Letter
            .task(id: Key(url: url, stamp: stamp)) {
                image = PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox)
            }
    }
}

/// One scan in the grid: its first page, a second sheet behind it when there are more pages, name and date.
/// `order` is its place in a merge. Use as a Button label.
struct ScanTile: View {
    let doc: DocItem
    var order: Int? = nil

    private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            page.padding(.bottom, 6)
            Text(doc.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(2)
            Text(doc.modified.formatted(.relative(presentation: .named)))
                .font(.caption2)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    private var page: some View {
        PDFThumbnail(url: doc.url, stamp: doc.modified)
            .clipShape(shape)
            .overlay(shape.stroke(order == nil ? Kit.line : Kit.blue, lineWidth: order == nil ? 1 : 3))
            .overlay(alignment: .bottomLeading) { pageBadge }
            .overlay(alignment: .topLeading) { orderBadge }
            .background { backSheet }
            .shadow(color: .black.opacity(0.08), radius: 6, y: 3)
    }

    @ViewBuilder private var backSheet: some View {
        if doc.pageCount > 1 {
            shape.fill(Kit.card)
                .overlay(shape.stroke(Kit.line))
                .rotationEffect(.degrees(4))
        }
    }

    private var pageBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "doc.fill").font(.system(size: 9))
            Text("\(doc.pageCount)").font(.caption2.weight(.bold)).monospacedDigit()
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.black.opacity(0.55), in: Capsule())
        .padding(6)
    }

    @ViewBuilder private var orderBadge: some View {
        if let order {
            Text("\(order)")
                .font(.headline)
                .foregroundStyle(Color.white)
                .frame(minWidth: 30, minHeight: 30)
                .background(Kit.blue, in: Circle())
                .padding(6)
        }
    }
}

extension DocItem {
    /// VoiceOver text for a tile.
    var spokenSummary: String {
        "\(name), \(pageCount) page\(pageCount == 1 ? "" : "s"), \(Bytes.string(bytes)), "
            + modified.formatted(.relative(presentation: .named))
    }

    /// "3 scans · 4 pages" for the home header. Pure, tested.
    static func countText(_ docs: [DocItem]) -> String {
        guard !docs.isEmpty else { return "Paper to PDF, on your iPhone" }
        let pages = docs.reduce(0) { $0 + $1.pageCount }
        return "\(docs.count) scan\(docs.count == 1 ? "" : "s") · \(pages) page\(pages == 1 ? "" : "s")"
    }
}

/// Grid columns for page thumbnails: three on every iPhone, two with accessibility text sizes.
enum ScanGrid {
    static func columns(large: Bool) -> [GridItem] {
        [GridItem(.adaptive(minimum: large ? 145 : 98), spacing: 14, alignment: .top)]
    }
}
