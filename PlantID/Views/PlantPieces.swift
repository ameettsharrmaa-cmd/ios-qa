import SwiftUI
import UIKit
import ImageIO

// MARK: Page with a blue hero

private struct HeroBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Scrolling page made of a blue hero and a white sheet. Once the hero has scrolled away,
/// a blue strip stays behind the status bar so the clock never sits on top of photos.
struct HeroPage<Hero: View, Content: View>: View {
    let hero: Hero
    let content: Content
    @State private var heroGone = false

    init(@ViewBuilder hero: () -> Hero, @ViewBuilder content: () -> Content) {
        self.hero = hero()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero.background(heroReader)
                KitSheet { content }
            }
            .padding(.bottom, 20)
        }
        .coordinateSpace(name: "heroPage")
        .onPreferenceChange(HeroBottomKey.self) { bottom in heroGone = bottom < 30 }
        .background(Kit.page.ignoresSafeArea())
        .overlay(alignment: .top) {
            if heroGone {
                Color.clear.frame(height: 0).background(Kit.blue, ignoresSafeAreaEdges: .top)
            }
        }
    }

    private var heroReader: some View {
        GeometryReader { geo in
            Color.clear.preference(key: HeroBottomKey.self, value: geo.frame(in: .named("heroPage")).maxY)
        }
    }
}

// MARK: Viewfinder

/// Four rounded camera-frame corners.
struct ViewfinderCorners: Shape {
    var length: CGFloat = 30
    var radius: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + length))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        p.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + length, y: rect.minY))

        p.move(to: CGPoint(x: rect.maxX - length, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + length))

        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - length))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - length, y: rect.maxY))

        p.move(to: CGPoint(x: rect.minX + length, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - radius), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - length))
        return p
    }
}

extension View {
    /// White camera-frame corners just inside the edges.
    func viewfinder(inset: CGFloat = 14, length: CGFloat = 30) -> some View {
        overlay {
            ViewfinderCorners(length: length)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .padding(inset)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

// MARK: Photos

/// Fills whatever frame it is given without spilling out of it. Shows a leaf when there is no photo.
struct PlantPhoto: View {
    let image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        Kit.tint
                        Image(systemName: "leaf.fill").font(.title).foregroundStyle(Theme.leaf)
                    }
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Downsized copies of the garden photos, so a full garden scrolls smoothly.
enum PlantThumbnails {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(at url: URL, maxPixels: Int) async -> UIImage? {
        let key = "\(url.path)#\(maxPixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let made = await Task.detached(priority: .userInitiated) {
            downsample(url: url, maxPixels: maxPixels)
        }.value
        if let made { cache.setObject(made, forKey: key) }
        return made
    }

    static func downsample(url: URL, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// The saved photo of a garden plant.
@MainActor
struct GardenPhoto: View {
    @EnvironmentObject var garden: GardenStore
    let plant: GardenPlant
    var maxPixels = 900
    @State private var image: UIImage?

    var body: some View {
        PlantPhoto(image: image)
            .task(id: plant.photoFile) {
                guard let url = garden.photoURL(for: plant) else { image = nil; return }
                image = await PlantThumbnails.image(at: url, maxPixels: maxPixels)
            }
    }
}

// MARK: Watering card

/// A plant with its watering status and a one-tap "watered" drop.
@MainActor
struct WaterCard: View {
    let plant: GardenPlant
    let due: Bool
    let open: () -> Void
    let water: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) { summary }
                .buttonStyle(.plain)
                .accessibilityIdentifier("waterCard")
            Button(action: water) {
                Image(systemName: "drop.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(due ? Color.white : Kit.blue)
                    .frame(width: 46, height: 46)
                    .background(due ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.tint), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark \(plant.title) as watered")
            .accessibilityIdentifier("markWateredButton")
        }
        .kitCard(padding: 10)
    }

    private var summary: some View {
        HStack(spacing: 12) {
            GardenPhoto(plant: plant, maxPixels: 300)
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(plant.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(WateringPlan.status(plant, now: Date()))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(due ? Kit.blue : Color.secondary)
            }
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

// MARK: Small shared pieces

/// Icon with one short line. Used for photo tips and facts.
struct IconLine: View {
    let systemName: String
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: systemName, solid: false, size: 38)
            Text(text).font(.subheadline)
            Spacer(minLength: 0)
        }
    }
}

struct PhotoTips: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            KitSectionTitle("Tips for a good match")
            IconLine(systemName: "viewfinder", text: "Fill the frame with one leaf or flower.")
            IconLine(systemName: "sun.min", text: "Use even daylight and avoid blurry shots.")
            IconLine(systemName: "square.stack", text: "Add up to 3 photos of the same plant, such as a leaf and a flower.")
        }
        .kitCard()
    }
}

/// Round crown for hero headers; opens the paywall.
@MainActor
struct HeroCrown: View {
    @EnvironmentObject var pro: ProStore
    let action: () -> Void

    var body: some View {
        Button(action: action) { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
            .buttonStyle(.plain)
            .accessibilityLabel(pro.isPro ? "Pro" : "Go Pro")
            .accessibilityIdentifier("crownButton")
    }
}

/// Card that opens the paywall for a Pro feature.
struct ProCard: View {
    let systemName: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: systemName, solid: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(subtitle).font(.footnote).foregroundStyle(Color.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "crown.fill").foregroundStyle(Kit.blue).accessibilityLabel("Pro")
        }
        .kitCard()
        .contentShape(Rectangle())
    }
}
