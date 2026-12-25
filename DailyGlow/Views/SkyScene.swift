import SwiftUI
import UIKit

/// Colours of the drawn sky: soft day sky in light mode, calm night sky in dark mode.
enum Sky {
    static let top = pair(light: (0.612, 0.812, 0.992), dark: (0.063, 0.118, 0.239))
    static let low = pair(light: (0.898, 0.953, 1.0), dark: (0.122, 0.224, 0.420))
    static let farHill = pair(light: (0.600, 0.796, 0.980), dark: (0.106, 0.216, 0.416))
    static let nearHill = pair(light: (0.337, 0.655, 0.965), dark: (0.075, 0.161, 0.325))
    static let orb = pair(light: (1.0, 1.0, 1.0), dark: (0.882, 0.925, 1.0))
    /// Text on the sky: navy by day, white by night.
    static let ink = pair(light: (0.043, 0.137, 0.337), dark: (1.0, 1.0, 1.0))

    private static func pair(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        let day = UIColor(red: light.0, green: light.1, blue: light.2, alpha: 1)
        let night = UIColor(red: dark.0, green: dark.1, blue: dark.2, alpha: 1)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? night : day })
    }
}

/// Decorative landscape: sky, sun (moon and stars in dark mode), clouds and two hills.
/// Everything drawn sits in the lowest `ground` points, so text above it stays clear.
struct SkyScene: View {
    var ground: CGFloat = 120
    @Environment(\.colorScheme) private var scheme

    /// x and y as fractions of the scene.
    private static let stars: [CGPoint] = [
        CGPoint(x: 0.08, y: 0.10), CGPoint(x: 0.31, y: 0.05), CGPoint(x: 0.55, y: 0.13), CGPoint(x: 0.72, y: 0.06),
        CGPoint(x: 0.93, y: 0.34), CGPoint(x: 0.05, y: 0.52), CGPoint(x: 0.42, y: 0.66), CGPoint(x: 0.62, y: 0.60),
    ]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [Sky.top, Sky.low], startPoint: .top, endPoint: .bottom)
                if scheme == .dark { starField(geo.size) }
                orb(geo.size)
                clouds(geo.size)
                hills(geo.size)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func starField(_ size: CGSize) -> some View {
        ForEach(0..<Self.stars.count, id: \.self) { i in
            Circle()
                .fill(Color.white.opacity(i % 2 == 0 ? 0.7 : 0.4))
                .frame(width: i % 3 == 0 ? 3 : 2, height: i % 3 == 0 ? 3 : 2)
                .position(x: size.width * Self.stars[i].x, y: size.height * Self.stars[i].y)
        }
    }

    private func orb(_ size: CGSize) -> some View {
        let glow = RadialGradient(colors: [Sky.orb.opacity(0.55), Sky.orb.opacity(0)], center: .center,
                                  startRadius: ground * 0.2, endRadius: ground * 0.65)
        return ZStack {
            Circle().fill(glow).frame(width: ground * 1.3, height: ground * 1.3)
            Circle().fill(Sky.orb).frame(width: ground * 0.5, height: ground * 0.5)
        }
        .position(x: size.width * 0.76, y: size.height - ground * 0.62)
    }

    private func clouds(_ size: CGSize) -> some View {
        let tone = Color.white.opacity(scheme == .dark ? 0.12 : 0.85)
        return ZStack {
            CloudShape().fill(tone)
                .frame(width: 78, height: 30)
                .position(x: size.width * 0.20, y: size.height - ground * 0.74)
            CloudShape().fill(tone)
                .frame(width: 50, height: 19)
                .position(x: size.width * 0.50, y: size.height - ground * 0.86)
        }
    }

    private func hills(_ size: CGSize) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ZStack(alignment: .bottom) {
                HillShape(left: 0.45, right: 0.55, control1: -0.15, control2: 1.0).fill(Sky.farHill)
                    .frame(height: ground * 0.62)
                HillShape(left: 0.75, right: 0.15, control1: 1.05, control2: 0.10).fill(Sky.nearHill)
                    .frame(height: ground * 0.50)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

struct CloudShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.addRoundedRect(in: CGRect(x: rect.minX, y: rect.minY + h * 0.5, width: w, height: h * 0.5),
                         cornerSize: CGSize(width: h * 0.25, height: h * 0.25))
        p.addEllipse(in: CGRect(x: rect.minX + w * 0.14, y: rect.minY + h * 0.22, width: w * 0.34, height: h * 0.72))
        p.addEllipse(in: CGRect(x: rect.minX + w * 0.36, y: rect.minY, width: w * 0.42, height: h * 0.95))
        return p
    }
}

/// Rolling hill. All values are fractions of the height, 0 is the top.
struct HillShape: Shape {
    let left: CGFloat
    let right: CGFloat
    let control1: CGFloat
    let control2: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * left))
        p.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * right),
                   control1: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.minY + rect.height * control1),
                   control2: CGPoint(x: rect.minX + rect.width * 0.65, y: rect.minY + rect.height * control2))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// Header with the landscape behind it. Put it first in a scroll view, then a `KitSheet`.
struct SkyHero<Content: View>: View {
    var ground: CGFloat
    let content: Content

    init(ground: CGFloat = 120, @ViewBuilder content: () -> Content) {
        self.ground = ground
        self.content = content()
    }

    var body: some View {
        content
            .foregroundStyle(Sky.ink)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, ground + 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { SkyScene(ground: ground) }
            .background { Sky.top.padding(.top, -600) } // stays sky when the scroll view bounces
    }
}

// MARK: Shared page pieces

extension View {
    /// Coloured strip behind the status bar, so the clock never sits on top of scrolled cards.
    func clockStrip(_ color: Color) -> some View {
        overlay(alignment: .top) {
            Color.clear.frame(height: 0).background(color, ignoresSafeAreaEdges: .top)
        }
    }

    /// List row without the system look, for cards inside a plain `List`.
    func glowRow() -> some View {
        self.listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    func glowList() -> some View {
        self.listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Kit.page.ignoresSafeArea())
            .clockStrip(Kit.page)
    }
}

struct PageTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title)
            .font(.largeTitle.bold())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

struct StatTile: View {
    let icon: String
    let value: String
    let label: String
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .accessibilityHidden(true)
            Text(value).font(.title3.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 4)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

extension Mood {
    /// Used only where the colour tells the mood: calendar, chart, chosen mood.
    var tint: Color {
        switch self {
        case .awful: return Color(red: 0.51, green: 0.45, blue: 0.80)
        case .low: return Color(red: 0.42, green: 0.55, blue: 0.75)
        case .okay: return Color(red: 0.22, green: 0.64, blue: 0.97)
        case .good: return Color(red: 0.18, green: 0.70, blue: 0.62)
        case .great: return Color(red: 0.95, green: 0.68, blue: 0.20)
        }
    }
}

/// Photo that fills its frame, decoded off the main thread at a small size.
struct JournalPhoto: View {
    let url: URL
    var maxSide: CGFloat = 500
    @State private var image: UIImage?

    var body: some View {
        Kit.tint
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
                }
            }
            .clipped()
            .task(id: url) { image = await Self.load(url, maxSide: maxSide) }
            .accessibilityHidden(true)
    }

    private static func load(_ url: URL, maxSide: CGFloat) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let full = UIImage(contentsOfFile: url.path) else { return nil }
            let longest = max(full.size.width, full.size.height)
            guard longest > maxSide else { return full }
            let scale = maxSide / longest
            let size = CGSize(width: full.size.width * scale, height: full.size.height * scale)
            return full.preparingThumbnail(of: size) ?? full
        }.value
    }
}
