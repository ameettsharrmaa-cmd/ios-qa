import SwiftUI
import PDFKit

private struct DeskHeroBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Scrolling blue hero with a white sheet. Once the hero has scrolled away, a blue strip stays
/// behind the status bar so the clock never sits on top of page thumbnails.
struct DeskPage<Hero: View, Content: View>: View {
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
        .coordinateSpace(name: "desk")
        .onPreferenceChange(DeskHeroBottomKey.self) { bottom in heroGone = bottom < 30 }
        .scrollDismissesKeyboard(.interactively)
        .background(Kit.page.ignoresSafeArea())
        .overlay(alignment: .top) {
            if heroGone {
                Color.clear.frame(height: 0).background(Kit.blue, ignoresSafeAreaEdges: .top)
            }
        }
    }

    private var heroReader: some View {
        GeometryReader { geo in
            Color.clear.preference(key: DeskHeroBottomKey.self, value: geo.frame(in: .named("desk")).maxY)
        }
    }
}

// MARK: - Latest PDF

/// The PDF that was changed last: its real pages fanned out, with Sign and Fill right next to them.
struct LatestPDFPanel: View {
    let doc: DocItem
    let locked: Bool
    let open: () -> Void
    let run: (QuickAction) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        layout {
            Button(action: open) { PageFan(doc: doc) }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(doc.name)")
                .accessibilityIdentifier("latestPDF")
            details
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(doc.name).font(.headline).lineLimit(2)
            Text(doc.detail).font(.caption).opacity(0.92)
            HStack(spacing: 8) {
                actionButton(.sign)
                actionButton(.fill)
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionButton(_ action: QuickAction) -> some View {
        Button { run(action) } label: {
            HStack(spacing: 6) {
                Image(systemName: locked ? "lock.fill" : action.icon).font(.footnote.weight(.bold))
                Text(action.title).font(.subheadline.weight(.semibold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(Kit.blue)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.white, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(action.title) \(doc.name)")
        .accessibilityHint(locked ? "Needs LucyPDF Pro" : "")
        .accessibilityIdentifier("latest-\(action.rawValue)")
    }
}

/// Up to three real pages of a PDF, stacked like sheets of paper.
struct PageFan: View {
    let doc: DocItem
    @State private var pages: [UIImage] = []

    var body: some View {
        ZStack {
            if doc.isLocked {
                paper {
                    Image(systemName: "lock.doc.fill").font(.system(size: 36)).foregroundStyle(Kit.blue)
                }
            } else if pages.isEmpty {
                paper { Color.clear }
            } else {
                ForEach(Array(pages.indices.reversed()), id: \.self) { i in
                    paper { Image(uiImage: pages[i]).resizable().scaledToFit() }
                        .scaleEffect(1 - CGFloat(i) * 0.06)
                        .rotationEffect(.degrees(Double(i) * 5), anchor: .bottomLeading)
                        .offset(x: CGFloat(i) * 5)
                }
                .offset(x: pages.count > 1 ? -12 : 0)
            }
        }
        .frame(width: 134, height: 146)
        .contentShape(Rectangle())
        .task(id: doc) { loadPages() }
        .accessibilityHidden(true)
    }

    private func paper<Page: View>(@ViewBuilder _ page: () -> Page) -> some View {
        page()
            .frame(width: 104, height: 135)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
    }

    private func loadPages() {
        guard !doc.isLocked, let pdf = PDFDocument(url: doc.url) else { pages = []; return }
        var images: [UIImage] = []
        for i in 0..<min(3, pdf.pageCount) {
            guard let page = pdf.page(at: i) else { continue }
            images.append(page.thumbnail(of: CGSize(width: 300, height: 390), for: .cropBox))
        }
        pages = images
    }
}

// MARK: - Tools and signature

/// Everything else the editor can do, one tap away.
struct ToolRow: View {
    let isPro: Bool
    let run: (QuickAction) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 4) {
                ForEach(QuickAction.toolRow) { action in
                    Button { run(action) } label: { label(action) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(action.title)
                        .accessibilityHint(action.isPro && !isPro ? "Needs LucyPDF Pro" : "")
                        .accessibilityIdentifier("quick-\(action.rawValue)")
                }
            }
            .padding(.horizontal, 10)
        }
        .padding(.horizontal, -16) // run to the screen edges, past the sheet's padding
    }

    private func label(_ action: QuickAction) -> some View {
        VStack(spacing: 6) {
            KitIconBox(systemName: action.icon, solid: false, size: 52)
                .overlay(alignment: .topTrailing) {
                    if action.isPro && !isPro { LockBadge().offset(x: 4, y: -4) }
                }
            Text(action.title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.top, 4)
        .frame(width: 74)
        .contentShape(Rectangle())
    }
}

/// Small padlock on tools that need Pro.
struct LockBadge: View {
    var body: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 17, height: 17)
            .background(Kit.blue, in: Circle())
            .accessibilityHidden(true)
    }
}

/// Shows the saved signature itself, so it's clear what "Sign" will place.
struct SignatureCard: View {
    let signature: SavedSignature?
    let locked: Bool

    var body: some View {
        HStack(spacing: 14) {
            preview
                .frame(width: 104, height: 60)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Kit.blue.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: signature == nil ? [5, 4] : [])))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("My signature").font(.subheadline.weight(.semibold))
                Text(signature == nil ? "Draw it once" : "Tap to redraw").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: locked ? "lock.fill" : "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .foregroundStyle(Color.primary)
        .kitCard()
        .contentShape(Rectangle())
    }

    @ViewBuilder private var preview: some View {
        if let signature {
            SignatureStrokes(signature: signature).padding(8)
        } else {
            Image(systemName: "signature").font(.title2).foregroundStyle(Kit.blue)
        }
    }
}

// MARK: - Page thumbnails of whole PDFs

extension DocItem {
    /// "2 pages · 48 KB"
    var detail: String {
        let size = Bytes.string(bytes)
        if isLocked { return "Locked · \(size)" }
        return "\(pageCount) page\(pageCount == 1 ? "" : "s") · \(size)"
    }
}

struct DocCard: View {
    let doc: DocItem

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                Color.white
                if doc.isLocked {
                    Image(systemName: "lock.doc.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(Kit.blue)
                } else {
                    PDFThumbnail(url: doc.url, stamp: doc.modified)
                }
            }
            .aspectRatio(0.77, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Kit.line))
            .shadow(color: .black.opacity(0.08), radius: 6, y: 3)

            VStack(alignment: .leading, spacing: 1) {
                Text(doc.name)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(doc.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(Color.primary)
        .contentShape(Rectangle())
    }
}

struct PDFThumbnail: View {
    let url: URL
    var stamp: Date = .distantPast
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color.secondary.opacity(0.1)
            }
        }
        .task(id: stamp) {
            image = PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 300, height: 390), for: .cropBox)
        }
        .accessibilityHidden(true)
    }
}

/// Thumbnail grid columns: three pages across on every iPhone, two with very large text.
enum PageColumns {
    static func grid(_ typeSize: DynamicTypeSize) -> [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 150 : 100), spacing: 14, alignment: .top)]
    }
}

/// "Which PDF?" after tapping a tool on the home screen.
struct PickPDFSheet: View {
    let action: QuickAction
    let onPick: (URL) -> Void
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: PageColumns.grid(typeSize), spacing: 20) {
                    ForEach(library.docs) { doc in
                        Button {
                            onPick(doc.url)
                            dismiss()
                        } label: {
                            DocCard(doc: doc)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("pickCard")
                    }
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle(action.question)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
