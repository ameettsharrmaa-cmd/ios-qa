import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

/// The colours of the approved design (`design/*.dc.html`): white pages, bordered white cards, one blue.
enum Palette {
    /// Page and card background.
    static let page = Color(hex: 0xFFFFFF)
    /// Card border.
    static let line = Color(hex: 0xE2E8F0)
    /// Divider inside a card, thumbnail backdrop.
    static let hairline = Color(hex: 0xF1F5F9)
    static let blue = Color(hex: 0x2563EB)
    /// Pressed blue, blue text and icons on light blue.
    static let blueDark = Color(hex: 0x1D4ED8)
    static let blueDeep = Color(hex: 0x1E3A8A)
    static let blueLight = Color(hex: 0xDBEAFE)
    static let blueTint = Color(hex: 0xEFF6FF)
    static let blueBright = Color(hex: 0x3B82F6)
    static let blueSky = Color(hex: 0x60A5FA)
    static let blueMist = Color(hex: 0xBFDBFE)
    static let ink = Color(hex: 0x0F172A)
    /// Secondary text.
    static let ink2 = Color(hex: 0x475569)
    static let muted = Color(hex: 0x64748B)
    static let faint = Color(hex: 0x94A3B8)
    static let soft = Color(hex: 0xCBD5E1)
    /// The two Premium tool tiles.
    static let indigoLight = Color(hex: 0xE0E7FF)
    static let indigo = Color(hex: 0x3730A3)
    /// PRO chip text, Premium star.
    static let gold = Color(hex: 0xFACC15)
    /// Camera screens.
    static let night = Color(hex: 0x0B1220)
    static let nightCard = Color(hex: 0x1E293B)
    static let nightPanel = Color(hex: 0x16213A)
    static let green = Color(hex: 0x4ADE80)
    static let danger = Color(hex: 0xB91C1C)
}

/// The design's type sizes with the system font. Sizes follow the user's text size, up to one and a half times.
enum Typo {
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let scaled: CGFloat = UIFontMetrics.default.scaledValue(for: size)
        let capped: CGFloat = min(scaled, size * 1.5)
        return Font.system(size: capped, weight: weight)
    }

    /// 28 bold: the title of a tab, onboarding and the paywall.
    static var screenTitle: Font { font(28, .bold) }
    /// 20 bold: dialog and sheet titles.
    static var sheetTitle: Font { font(20, .bold) }
    /// 18 bold: the title in a top bar.
    static var barTitle: Font { font(18, .bold) }
    /// 16 bold: section headings, card titles.
    static var heading: Font { font(16, .bold) }
    /// 17 bold: the main button.
    static var buttonLarge: Font { font(17, .bold) }
    /// 16 semibold: the second button.
    static var buttonMedium: Font { font(16, .semibold) }
    /// 15 bold: buttons inside cards.
    static var buttonSmall: Font { font(15, .bold) }
    /// 15 semibold: row titles.
    static var rowTitle: Font { font(15, .semibold) }
    /// 15 medium: settings rows, feature lines.
    static var rowLabel: Font { font(15, .medium) }
    static var body: Font { font(15) }
    /// 14 semibold: tile labels.
    static var tileLabel: Font { font(14, .semibold) }
    static var bodySmall: Font { font(14) }
    /// 13 regular: meta lines.
    static var meta: Font { font(13) }
    static var metaStrong: Font { font(13, .semibold) }
    /// 12 semibold: bottom bar labels, links.
    static var barLabel: Font { font(12, .semibold) }
    static var small: Font { font(12) }
    /// 11 semibold: tab labels.
    static var tabLabel: Font { font(11, .semibold) }
    /// 11 bold: chips.
    static var chip: Font { font(11, .bold) }
}

/// Sizes that several screens share.
enum Metrics {
    /// Side margin of every screen.
    static let side: CGFloat = 20
    /// Room that scrolling content leaves for a floating bar at the bottom.
    static let barClearance: CGFloat = 108
}

// MARK: Buttons

/// The main button: filled blue, rounded.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 54
    var radius: CGFloat = 18
    var font: Font = Typo.buttonLarge
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let fill: Color = !enabled ? Palette.soft : (configuration.isPressed ? Palette.blueDark : Palette.blue)
        return configuration.label
            .font(font)
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(fill, in: shape)
            .contentShape(shape)
    }
}

/// The second button: white with a border.
struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 54
    var radius: CGFloat = 18
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return configuration.label
            .font(Typo.buttonMedium)
            .foregroundStyle(enabled ? Palette.ink : Palette.faint)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(configuration.isPressed ? Palette.hairline : Palette.page, in: shape)
            .overlay(shape.stroke(Palette.line, lineWidth: 1))
            .contentShape(shape)
    }
}

/// A light blue button inside a card.
struct SoftButtonStyle: ButtonStyle {
    var height: CGFloat = 50
    var radius: CGFloat = 16
    var wide: Bool = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return configuration.label
            .font(Typo.buttonSmall)
            .foregroundStyle(enabled ? Palette.blueDark : Palette.faint)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: height)
            .background(configuration.isPressed ? Palette.blueMist : Palette.blueLight, in: shape)
            .contentShape(shape)
    }
}

/// A plain text button, 44 pt high.
struct QuietButtonStyle: ButtonStyle {
    var color: Color = Palette.ink2
    var font: Font = Typo.rowTitle

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 6)
            .frame(minWidth: 44, minHeight: 44)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

/// A 44 pt icon button.
struct IconButton: View {
    let systemName: String
    let label: String
    var tint: Color = Palette.ink
    var id: String? = nil
    var size: CGFloat = 20
    var weight: Font.Weight = .semibold
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id ?? label)
    }
}

// MARK: Small parts

/// The dark "PRO" chip of the Premium tools.
struct ProChip: View {
    @ViewBuilder
    var body: some View {
        if !LaunchSetup.allFree { chip }
    }

    private var chip: some View {
        Text("PRO")
            .font(Typo.chip)
            .foregroundStyle(Palette.gold)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Palette.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel("Premium feature")
    }
}

/// A small chip: bold text on a tinted, rounded background.
struct TagChip: View {
    let text: String
    var foreground: Color = Palette.blueDark
    var background: Color = Palette.blueLight

    var body: some View {
        Text(text)
            .font(Typo.chip)
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// A line icon on a rounded, tinted square.
struct IconTile: View {
    let systemName: String
    var side: CGFloat = 40
    var radius: CGFloat = 13
    var iconSize: CGFloat = 18
    var background: Color = Palette.blueLight
    var foreground: Color = Palette.blueDark

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: iconSize, weight: .medium))
            .foregroundStyle(foreground)
            .frame(width: side, height: side)
            .background(background, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: Surfaces

extension View {
    /// A white card with the design's 1 pt border.
    func cardSurface(radius: CGFloat = 18, fill: Color = Palette.page, border: Color = Palette.line) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(fill, in: shape)
            .clipShape(shape)
            .overlay(shape.stroke(border, lineWidth: 1))
    }

    /// A screen pushed over the tabs: no system bar, the app's own background.
    func screenFrame(_ background: Color = Palette.page) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
    }

    /// The floating, rounded white bar at the bottom of a screen (tabs, document actions, page tools).
    func floatingBar(height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return frame(minHeight: height)
            .background(Palette.page, in: shape)
            .overlay(shape.stroke(Palette.line, lineWidth: 1))
            .shadow(color: Palette.ink.opacity(0.06), radius: 10, y: 3)
            .padding(.horizontal, 16)
    }
}

/// Holds a floating bar 24 pt above the bottom edge of the screen, over the content.
struct BottomDock<Bar: View>: View {
    let bar: Bar

    init(@ViewBuilder bar: () -> Bar) {
        self.bar = bar()
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            bar
        }
        .padding(.bottom, 24)
        .ignoresSafeArea(edges: .bottom)
    }
}

/// Top bar of a pushed screen: back arrow, title, actions.
struct TopBar<Actions: View>: View {
    let title: String
    let onBack: () -> Void
    let actions: Actions

    init(title: String, onBack: @escaping () -> Void, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.onBack = onBack
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: 4) {
            IconButton(systemName: "chevron.left", label: "Back", id: "backButton", size: 20, weight: .semibold, action: onBack)
            Text(title)
                .font(Typo.barTitle)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("screenTitle")
                .accessibilityAddTraits(.isHeader)
            actions
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(Palette.page)
    }
}

extension TopBar where Actions == EmptyView {
    init(title: String, onBack: @escaping () -> Void) {
        self.init(title: title, onBack: onBack) { EmptyView() }
    }
}

/// The search field of Home and Documents: rounded, bordered, with a magnifier.
struct SearchField: View {
    @Binding var text: String
    var id: String = "searchField"
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.ink2)
                .accessibilityHidden(true)
            TextField("Search documents", text: $text)
                .font(Typo.body)
                .foregroundStyle(Palette.ink)
                .focused($focused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(Palette.page, in: shape)
        .overlay(shape.stroke(focused ? Palette.blue : Palette.line, lineWidth: focused ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

/// A text field of a dialog or sheet: bordered, rounded, with its name above it.
struct LabeledField: View {
    var label: String? = nil
    var placeholder: String = ""
    @Binding var text: String
    var id: String
    var spaced: Bool = false
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            if let label {
                Text(label)
                    .font(Typo.metaStrong)
                    .foregroundStyle(Palette.ink2)
                    .accessibilityHidden(true)
            }
            TextField(placeholder, text: $text)
                .font(Typo.rowTitle)
                .tracking(spaced ? 1 : 0)
                .foregroundStyle(Palette.ink)
                .focused($focused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .background(Palette.page, in: shape)
                .overlay(shape.stroke(focused ? Palette.blue : Palette.faint, lineWidth: focused ? 2 : 1))
                .accessibilityLabel(label ?? placeholder)
                .accessibilityIdentifier(id)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

/// A short message near the bottom of the screen.
struct ToastView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(Typo.font(14, .medium))
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Palette.ink.opacity(0.96), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 32)
            .accessibilityIdentifier("toast")
    }
}

/// A picture from a file, loaded off the main thread and again whenever `stamp` changes.
struct FileImage: View {
    let url: URL
    let stamp: Int64
    var fill: Bool = true
    var maxPixels: CGFloat = 700
    var backdrop: Color = Palette.hairline

    @State private var image: UIImage?

    private struct Key: Hashable {
        let url: URL
        let stamp: Int64
    }

    var body: some View {
        backdrop
            .overlay {
                if let image {
                    // Fit: the whole picture inside the frame, centred. Fill: the frame covered, the rest cut off.
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            // A wide picture that fills a tall cell is wider than the cell: only the cell itself takes taps.
            .contentShape(Rectangle())
            .task(id: Key(url: url, stamp: stamp)) {
                let path = url.path
                let limit = maxPixels
                let loaded: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    PictureLoader.load(path: path, maxPixels: limit)
                }.value
                image = loaded
            }
    }
}

/// The small page picture at the start of a document row (52 x 68), or a drawn sheet when there is no page.
struct DocThumb: View {
    let url: URL?
    let stamp: Int64

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Group {
            if let url {
                FileImage(url: url, stamp: stamp, maxPixels: 240)
            } else {
                Palette.hairline
                    .overlay {
                        Image(systemName: "doc.text")
                            .font(.system(size: 20))
                            .foregroundStyle(Palette.faint)
                    }
            }
        }
        .frame(width: 52, height: 68)
        .clipShape(shape)
        .overlay(shape.stroke(Palette.line, lineWidth: 1))
        .shadow(color: Palette.ink.opacity(0.10), radius: 5, y: 3)
    }
}

/// Reads picture files. Not a view, so it can run off the main thread.
enum PictureLoader {
    /// The picture, made smaller when its longer side is over `maxPixels`.
    static func load(path: String, maxPixels: CGFloat) -> UIImage? {
        guard let full = UIImage(contentsOfFile: path) else { return nil }
        let size = ImageFilters.pixelSize(of: full)
        let longest: CGFloat = max(size.width, size.height)
        guard longest > maxPixels, longest > 0 else { return full }
        let ratio: CGFloat = maxPixels / longest
        let target = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            full.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
