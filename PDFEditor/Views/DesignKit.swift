import SwiftUI
import UIKit

// Shared white + blue design kit. Master copy: ios-tools/kit/DesignKit.swift.
// Edit the master and copy it into the apps; do not change it inside one app.
// LucyPDF only: the colours below are red, the colour people know from PDF apps. Keep them when copying the master.
// The names `blue` and `sky` stay so the shared views compile unchanged.

enum Kit {
    static let blue = Color(red: 220 / 255, green: 38 / 255, blue: 38 / 255)
    static let sky = Color(red: 244 / 255, green: 85 / 255, blue: 72 / 255)
    static let gradient = LinearGradient(colors: [blue, sky], startPoint: .topLeading, endPoint: .bottomTrailing)
    /// Page background: near-white in light mode, warm black in dark mode.
    static let page = dynamic(light: UIColor(red: 0.988, green: 0.969, blue: 0.965, alpha: 1),
                              dark: UIColor(red: 0.086, green: 0.059, blue: 0.059, alpha: 1))
    static let card = dynamic(light: .white, dark: UIColor(red: 0.149, green: 0.106, blue: 0.106, alpha: 1))
    static let tint = dynamic(light: UIColor(red: 1.0, green: 0.910, blue: 0.902, alpha: 1),
                              dark: UIColor(red: 0.290, green: 0.118, blue: 0.118, alpha: 1))
    static let line = Color.primary.opacity(0.08)
    static let cardRadius: CGFloat = 20

    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

// MARK: Hero header + white sheet

/// Blue header that runs under the status bar. Put it first in a `ScrollView` / `VStack`, then a `KitSheet`.
struct KitHero<Trailing: View, Extra: View>: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    let trailing: Trailing
    let extra: Extra

    init(eyebrow: String = "", title: String, subtitle: String = "",
         @ViewBuilder trailing: () -> Trailing, @ViewBuilder extra: () -> Extra) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
        self.extra = extra()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if !eyebrow.isEmpty { Text(eyebrow).font(.subheadline).opacity(0.9) }
                    Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    if !subtitle.isEmpty { Text(subtitle).font(.subheadline).opacity(0.9) }
                }
                Spacer(minLength: 0)
                trailing
            }
            extra
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Kit.gradient
                RadialGradient(colors: [.white.opacity(0.28), .clear], center: .topTrailing, startRadius: 0, endRadius: 260)
            }
            .padding(.top, -600) // stays blue when the scroll view bounces
        }
    }
}

extension KitHero where Extra == EmptyView {
    init(eyebrow: String = "", title: String, subtitle: String = "", @ViewBuilder trailing: () -> Trailing) {
        self.init(eyebrow: eyebrow, title: title, subtitle: subtitle, trailing: trailing, extra: { EmptyView() })
    }
}

/// Rounded page that overlaps the bottom of a `KitHero`.
struct KitSheet<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Kit.page, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
            .padding(.top, -28)
    }
}

/// Round translucent icon for a hero header. Use as a Button label.
struct KitHeroIcon: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.white.opacity(0.2), in: Circle())
            .contentShape(Circle())
    }
}

/// Round card-coloured icon for normal screens. Use as a Button label.
struct KitCircleIcon: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Kit.blue)
            .frame(width: 44, height: 44)
            .background(Kit.card, in: Circle())
            .shadow(color: .black.opacity(0.07), radius: 6, y: 2)
            .contentShape(Circle())
    }
}

// MARK: Cards, tiles, chips

extension View {
    func kitCard(padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }

    /// Frosted panel inside a hero header.
    func kitGlass() -> some View {
        self.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous).stroke(.white.opacity(0.25)))
    }
}

/// Rounded-square icon, solid blue or soft blue.
struct KitIconBox: View {
    let systemName: String
    var solid = true
    var size: CGFloat = 44
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.43, weight: .semibold))
            .foregroundStyle(solid ? Color.white : Kit.blue)
            .frame(width: size, height: size)
            .background(solid ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.tint),
                        in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Big shortcut tile. Use as a Button label.
struct KitTile: View {
    let systemName: String
    let title: String
    var subtitle = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            KitIconBox(systemName: systemName, size: 40).padding(.bottom, 6)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
            if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(Color.secondary) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Kit.tint, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct KitSectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.headline).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// Pill filter. Use as a Button label.
struct KitChip: View {
    let title: String
    let selected: Bool
    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .padding(.horizontal, 15)
            .frame(minHeight: 38)
            .background(selected ? AnyShapeStyle(Kit.blue) : AnyShapeStyle(Kit.card), in: Capsule())
            .contentShape(Capsule())
    }
}

/// Decorative waveform. `levels` are 0...1; bars after `progress` are faded.
struct KitWaveform: View {
    let levels: [CGFloat]
    var progress: Double = 1
    var color: Color = .white
    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 0) {
                ForEach(Array(levels.enumerated()), id: \.offset) { i, level in
                    Capsule()
                        .fill(color.opacity(Double(i) < progress * Double(max(levels.count, 1)) ? 1 : 0.35))
                        .frame(width: 3, height: max(4, geo.size.height * min(max(level, 0), 1)))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }

    /// Stable made-up shape for places with no real audio levels.
    static func shape(_ count: Int, seed: Int = 1) -> [CGFloat] {
        (0..<max(count, 0)).map { i in
            let x = Double(i) + Double(abs(seed) % 97)
            return CGFloat(0.18 + 0.82 * abs(sin(x * 1.7) * cos(x * 0.43)))
        }
    }
}

// MARK: Buttons

/// Full-width blue button: `Button("Save") {}.buttonStyle(KitPrimaryButtonStyle())`
struct KitPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

struct KitSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Kit.blue)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Kit.tint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

// MARK: Bottom bar

struct KitTab<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    let systemName: String
    init(_ id: ID, _ title: String, _ systemName: String) {
        self.id = id
        self.title = title
        self.systemName = systemName
    }
}

/// Floating bar with a raised centre button. Place with `.safeAreaInset(edge: .bottom, spacing: 0)`.
/// Tab identifiers are "tab-<title>"; the centre button uses `actionID`.
struct KitTabBar<ID: Hashable>: View {
    let tabs: [KitTab<ID>]
    @Binding var selection: ID
    let actionIcon: String
    let actionLabel: String
    let actionID: String
    let action: () -> Void

    var body: some View {
        let half = (tabs.count + 1) / 2
        HStack(spacing: 0) {
            ForEach(tabs.prefix(half)) { item($0) }
            Button(action: action) {
                Image(systemName: actionIcon)
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(Kit.gradient, in: Circle())
                    .overlay(Circle().stroke(Kit.card, lineWidth: 4))
                    .shadow(color: Kit.blue.opacity(0.35), radius: 8, y: 5)
            }
            .buttonStyle(.plain)
            .offset(y: -16)
            .accessibilityLabel(actionLabel)
            .accessibilityIdentifier(actionID)
            ForEach(tabs.dropFirst(half)) { item($0) }
        }
        .padding(.horizontal, 6)
        .frame(height: 66)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 5)
        .padding(.horizontal, 14)
        .padding(.top, 18)
        .padding(.bottom, 4)
    }

    private func item(_ tab: KitTab<ID>) -> some View {
        Button { selection = tab.id } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.systemName).font(.system(size: 19, weight: .semibold))
                Text(tab.title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(selection == tab.id ? Kit.blue : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab-\(tab.title)")
        .accessibilityAddTraits(selection == tab.id ? [.isSelected] : [])
    }
}

// MARK: Empty state and paywall pieces

struct KitEmpty: View {
    let systemName: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemName)
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .frame(width: 104, height: 104)
                .background(Kit.tint, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
                .padding(.bottom, 8)
                .accessibilityHidden(true)
            Text(title).font(.title3.bold())
            Text(message).font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
    }
}

/// Top of a paywall: blue, big icon, name and one line.
struct KitPaywallHeader: View {
    let systemName: String
    let title: String
    let subtitle: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 46, weight: .semibold))
                .frame(width: 104, height: 104)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 34, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(.white.opacity(0.35)))
                .rotationEffect(.degrees(-6))
                .padding(.bottom, 10)
                .accessibilityHidden(true)
            Text(title).font(.title.bold())
            Text(subtitle).font(.subheadline).opacity(0.92)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.top, 44)
        .padding(.bottom, 56)
        .frame(maxWidth: .infinity)
        .background(Kit.gradient.padding(.top, -600))
    }
}

struct KitFeature: View {
    let text: String
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Kit.blue).accessibilityHidden(true)
            Text(text).font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
        }
    }
}

/// One plan in a two-column grid. Use as a Button label.
struct KitPlanCard: View {
    let title: String
    let price: String
    let period: String
    var trial: String? = nil
    var badge: String? = nil
    let selected: Bool
    var body: some View {
        VStack(spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(price).font(.title3.bold())
            Text(period).font(.caption).foregroundStyle(.secondary)
            if let trial { Text(trial).font(.caption2.weight(.semibold)).foregroundStyle(Kit.blue) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 6)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, minHeight: 104)
        .background(selected ? Kit.tint : Kit.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(selected ? Kit.blue : Kit.line, lineWidth: selected ? 2 : 1))
        .overlay(alignment: .top) {
            if let badge {
                Text(badge).font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Kit.blue, in: Capsule())
                    .offset(y: -9)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
