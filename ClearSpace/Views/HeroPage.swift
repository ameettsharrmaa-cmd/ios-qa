import SwiftUI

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
            .padding(.bottom, 24)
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

/// Ring for a measured share, 0...1, with anything in the middle. Made for the blue hero.
struct HeroRing<Center: View>: View {
    let fraction: Double
    let center: Center
    private let width: CGFloat = 15

    init(fraction: Double, @ViewBuilder center: () -> Center) {
        self.fraction = min(max(fraction, 0), 1)
        self.center = center()
    }

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.24), lineWidth: width)
            Circle()
                .trim(from: 0, to: CGFloat(fraction))
                .stroke(Color.white, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: fraction)
            center.padding(24)
        }
        .padding(width / 2)
        .frame(width: 150, height: 150)
    }
}

/// White button on the blue hero.
struct HeroButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Kit.blue)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Rectangle())
    }
}

/// Red is only used for buttons that lead to a delete. iOS still asks before anything goes.
struct DeleteButtonStyle: ButtonStyle {
    var solid = true
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.center)
            .foregroundStyle(solid ? Color.white : Color.red)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: solid ? 54 : 46)
            .background(solid ? Color.red : Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

/// Shown when Photos access is off, or limited to chosen photos.
struct PhotoAccessCard: View {
    let limited: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                KitIconBox(systemName: limited ? "checkmark.circle" : "photo.on.rectangle.angled", solid: !limited)
                VStack(alignment: .leading, spacing: 3) {
                    Text(limited ? "Only your chosen photos" : "Photos access is off").font(.headline)
                    Text(limited ? "The scan sees just the photos you picked." : "Turn it on in Settings. Checking happens on your iPhone.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("openPhotoSettings")
        }
        .kitCard()
    }
}
