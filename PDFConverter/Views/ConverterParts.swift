import SwiftUI
import ImageIO
import PDFKit

// Pieces of this app's look that are not in the shared DesignKit: file-type sheets, the from → to picture,
// option cards and file thumbnails.

// MARK: - Hero page

private struct HeroBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Scrolling page made of a blue hero and a white sheet. Once the hero has scrolled away,
/// a blue strip stays behind the status bar so the clock never sits on top of cards.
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

// MARK: - File-type pictures

/// A little sheet of paper with the type's symbol and a coloured label strip.
struct FormatSheet: View {
    let label: String
    let icon: String
    let tint: Color
    let width: CGFloat

    init(_ format: FileFormat, width: CGFloat = 44) {
        label = format.badge
        icon = format.icon
        tint = format.tint
        self.width = width
    }

    /// For a real file: the strip shows its own extension.
    init(ext: String, width: CGFloat = 44) {
        let format = FileFormat.forExtension(ext)
        label = ext.isEmpty ? "FILE" : ext.uppercased()
        icon = format?.icon ?? "doc"
        tint = format?.tint ?? Color.gray
        self.width = width
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.16, style: .continuous)
        VStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: width * 0.4, weight: .semibold))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(label)
                .font(.system(size: width * 0.24, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity)
                .frame(height: width * 0.36)
                .background(tint)
        }
        .frame(width: width, height: width * 1.26)
        .background(Color.white)
        .clipShape(shape)
        .overlay(shape.stroke(Color.black.opacity(0.08)))
        .shadow(color: .black.opacity(0.10), radius: 3, y: 2)
        .accessibilityHidden(true)
    }
}

/// What a converter does, as a picture: input sheets → output sheet.
struct FormatFlow: View {
    let kind: ConverterKind
    var width: CGFloat = 32
    var arrow: Color = Kit.blue

    private var step: CGFloat { width * 0.3 }
    private var outputWidth: CGFloat { kind == .compressPDF ? width * 0.68 : width }

    var body: some View {
        HStack(spacing: width * 0.26) {
            inputs
            Image(systemName: "arrow.right")
                .font(.system(size: width * 0.38, weight: .bold))
                .foregroundStyle(arrow)
            FormatSheet(kind.output, width: outputWidth)
        }
        .accessibilityHidden(true)
    }

    private var inputs: some View {
        let formats = kind.inputs
        let extra = CGFloat(formats.count - 1)
        return ZStack(alignment: .trailing) {
            ForEach(Array(formats.enumerated()), id: \.offset) { index, format in
                FormatSheet(format, width: width)
                    .offset(x: (CGFloat(index) - extra) * step)
            }
        }
        .padding(.leading, extra * step)
    }
}

// MARK: - Cards and options

/// White card with a small heading.
struct OptionCard<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content
        }
        .kitCard(padding: 16)
    }
}

/// Labelled segmented control.
struct OptionPicker<Value: Hashable>: View {
    let title: String
    let options: [Value]
    @Binding var selection: Value
    let identifier: String
    let label: (Value) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier(identifier)
        }
    }
}

/// Soft tile with a symbol over a short title. Use as a Button label.
struct ActionTile: View {
    let systemName: String
    let title: String
    var tint: Color = Kit.blue

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: systemName).font(.system(size: 20, weight: .semibold))
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(tint == Kit.blue ? Kit.tint : tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Dashed area shown while nothing has been chosen.
struct EmptyInput: View {
    let text: String
    let systemName: String
    let identifier: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(identifier)
        }
        .frame(maxWidth: .infinity, minHeight: 112)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Kit.blue.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
    }
}

extension View {
    /// Text input look inside a card.
    func fieldBox() -> some View {
        self.padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(Kit.page, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// List row drawn as a separate white card.
    func cardRow() -> some View {
        self.listRowInsets(EdgeInsets(top: 15, leading: 30, bottom: 15, trailing: 30))
            .listRowSeparator(.hidden)
            .listRowBackground(
                RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous)
                    .fill(Kit.card)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 5)
            )
    }
}

// MARK: - Thumbnails

/// Small previews. Images are decoded straight to thumbnail size, so large results cost little memory.
enum FileThumb {
    static func load(_ url: URL, maxSide: CGFloat) -> UIImage? {
        switch url.pathExtension.lowercased() {
        case "pdf":
            return autoreleasepool {
                PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: maxSide, height: maxSide), for: .mediaBox)
            }
        case "jpg", "jpeg", "png":
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxSide),
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        default:
            return nil
        }
    }
}

/// Recent result on the home screen: the top of the first page, its type and name.
@MainActor
struct RecentCard: View {
    let conversion: Conversion
    let url: URL?
    @State private var image: UIImage?

    private var ext: String { url?.pathExtension ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            picture
            VStack(alignment: .leading, spacing: 2) {
                Text(conversion.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(conversion.date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Color.secondary)
            }
            .lineLimit(1)
        }
        .padding(10)
        .frame(width: 154)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
        .contentShape(Rectangle())
        .task(id: url) { await load() }
    }

    private var picture: some View {
        ZStack(alignment: .top) {
            Kit.tint
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 134, height: 112, alignment: .top)
                    .overlay(alignment: .bottomLeading) { FormatSheet(ext: ext, width: 30).padding(7) }
            } else {
                FormatSheet(ext: ext, width: 58).frame(height: 112)
            }
        }
        .frame(width: 134, height: 112)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .accessibilityHidden(true)
    }

    private func load() async {
        guard let url else { return }
        // A very tall image needs more pixels to stay readable at card width.
        let side: CGFloat = conversion.kind == .pdfToLongImage ? 1600 : 420
        image = await Task.detached(priority: .utility) { FileThumb.load(url, maxSide: side) }.value
    }
}
