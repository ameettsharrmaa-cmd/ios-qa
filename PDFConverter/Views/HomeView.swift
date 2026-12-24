import SwiftUI
import UniformTypeIdentifiers

/// The converter: pick from → to in the hero, or tap any conversion below.
@MainActor
struct HomeView: View {
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var usage: UsageLimiter
    @StateObject private var router = Router()
    @Environment(\.scenePhase) private var scenePhase
    @State private var pair = FormatPair()
    @State private var showPaywall = false
    @State private var showImporter = false
    @State private var incomingPDF: URL?

    private static let recentCount = 6
    private static let importTypes: [UTType] = [.pdf] + FileToPDFView.types
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack(path: $router.path) {
            page
                .navigationTitle("PDF Converter")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { route in destination(route) }
                .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.importTypes) { result in
                    if case .success(let url) = result { openPicked(url) }
                }
                // Inside the stack (like the other apps): attached outside it, next to the confirmation dialog,
                // the crown button didn't open the sheet on iOS 26.
                .sheet(isPresented: $showPaywall) { PaywallView() }
        }
        .environmentObject(router)
        .overlay(alignment: .top) {
            if let toast = router.toast { ToastView(text: toast) }
        }
        .confirmationDialog("Convert this PDF", isPresented: Binding(get: { incomingPDF != nil }, set: { if !$0 { incomingPDF = nil } }),
                            titleVisibility: .visible) {
            ForEach(ConverterKind.pdfInputKinds) { kind in
                Button(kind.title) {
                    if let url = incomingPDF { router.path = [.converter(kind, url)] }
                    incomingPDF = nil
                }
            }
            Button("Cancel", role: .cancel) { incomingPDF = nil }
        }
        .onOpenURL { url in handleIncoming(url) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { usage.refresh() } }
    }

    private var page: some View {
        HeroPage {
            KitHero(eyebrow: "PDF Converter", title: "Convert a file") {
                heroButtons
            } extra: {
                VStack(spacing: 14) {
                    ConverterPanel(pair: $pair) { router.path.append(.converter(pair.kind, nil)) }
                    usageStrip
                }
            }
        } content: {
            anyFileButton
            ForEach(ConverterGroup.allCases) { group in groupSection(group) }
            recentSection
        }
    }

    // MARK: Hero

    private var heroButtons: some View {
        HStack(spacing: 10) {
            NavigationLink(value: Route.history) { KitHeroIcon(systemName: "clock.arrow.circlepath") }
                .accessibilityLabel("Recent conversions")
                .accessibilityIdentifier("historyButton")
            Button { showPaywall = true } label: { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
                .accessibilityLabel(pro.isPro ? "Pro" : "Go Pro")
                .accessibilityIdentifier("crownButton")
        }
        .buttonStyle(.plain)
    }

    private var usageStrip: some View {
        HStack(spacing: 10) {
            if pro.isPro {
                Image(systemName: "infinity").font(.headline).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("PDF Converter Pro").font(.subheadline.weight(.semibold))
                    Text("Unlimited conversions, batch and OCR").font(.caption).opacity(0.92)
                }
                Spacer(minLength: 0)
            } else {
                freeUsage
            }
        }
        .foregroundStyle(.white)
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usageCard")
    }

    @ViewBuilder private var freeUsage: some View {
        let left = usage.remaining(isPro: false) ?? 0
        HStack(spacing: 4) {
            ForEach(0..<usage.limit, id: \.self) { index in
                Circle().fill(Color.white.opacity(index < left ? 1 : 0.3)).frame(width: 9, height: 9)
            }
        }
        .accessibilityHidden(true)
        Text("\(left) of \(usage.limit) free conversions left today")
            .font(.footnote.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("usageLabel")
        Spacer(minLength: 0)
        Button { showPaywall = true } label: {
            Text("Go Pro")
                .font(.footnote.weight(.bold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.22), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("goProButton")
    }

    // MARK: Sheet

    private var anyFileButton: some View {
        Button { showImporter = true } label: {
            HStack(spacing: 13) {
                KitIconBox(systemName: "folder.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open any file").font(.headline).foregroundStyle(Color.primary)
                    Text("PDF, Office, iWork, text or HTML").font(.caption).foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("openAnyFileButton")
    }

    private func groupSection(_ group: ConverterGroup) -> some View {
        // With an odd count the first conversion gets a wide tile, so the grid has no hole.
        let kinds = group.kinds
        let wide = kinds.count % 2 == 1 ? kinds.first : nil
        return VStack(alignment: .leading, spacing: 12) {
            KitSectionTitle(group.rawValue)
            if let wide { tileLink(wide, wide: true) }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(wide == nil ? kinds : Array(kinds.dropFirst())) { kind in tileLink(kind, wide: false) }
            }
        }
        .padding(.top, 6)
    }

    private func tileLink(_ kind: ConverterKind, wide: Bool) -> some View {
        NavigationLink(value: Route.converter(kind, nil)) {
            ConverterTile(kind: kind, wide: wide, unlimited: !pro.isPro && !kind.countsTowardLimit)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tile-\(kind.rawValue)")
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                KitSectionTitle("Recent Conversions")
                if !history.items.isEmpty {
                    NavigationLink(value: Route.history) {
                        Text("See All")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Kit.blue)
                            .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("seeAllButton")
                }
            }
            if history.items.isEmpty {
                KitEmpty(systemName: "tray", title: "No conversions yet", message: "Results are saved here, ready to share.")
                    .kitCard(padding: 0)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("recentEmpty")
            } else {
                recentStrip
            }
        }
        .padding(.top, 6)
    }

    private var recentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(history.items.prefix(Self.recentCount))) { c in
                    NavigationLink(value: Route.result(c.id)) {
                        RecentCard(conversion: c, url: history.urls(for: c).first)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("recentRow")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, -16)
    }

    // MARK: Navigation

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .history:
            HistoryView()
        case .result(let id):
            ResultView(id: id)
        case .converter(let kind, let input):
            // The id makes a second file opened from another app replace the first one on screen.
            switch kind {
            case .photosToPDF, .scanToPDF: ImagesToPDFView(kind: kind)
            case .fileToPDF: FileToPDFView(initial: input).id(input)
            case .webToPDF: WebToPDFView()
            case .textToPDF: TextToPDFView()
            case .pdfToImages, .pdfToText, .pdfToWord, .pdfToLongImage: FromPDFView(kind: kind, initial: input).id(input)
            case .mergePDF: MergeView(initial: input).id(input)
            case .compressPDF: CompressView(initial: input).id(input)
            }
        }
    }

    /// "Open in PDF Converter" from Files, Mail and other apps.
    private func handleIncoming(_ url: URL) {
        guard let copy = InputFiles.importCopy(url) else {
            router.flash("Couldn't open that file")
            return
        }
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        offerConversions(for: copy)
    }

    /// "Open any file" on the home screen. The picked original is never touched.
    private func openPicked(_ url: URL) {
        guard let copy = InputFiles.importCopy(url) else {
            router.flash("Couldn't open that file")
            return
        }
        Task { @MainActor in
            // Let the file browser close first, or the dialog can't be presented.
            try? await Task.sleep(nanoseconds: 600_000_000)
            offerConversions(for: copy)
        }
    }

    private func offerConversions(for copy: URL) {
        let ext = copy.pathExtension.lowercased()
        if ext == "pdf" {
            incomingPDF = copy
        } else if ConvertEngine.sourceKind(forExtension: ext) != nil {
            router.path = [.converter(.fileToPDF, copy)]
        } else {
            router.flash("This file type isn't supported")
        }
    }
}

// MARK: - From → to panel

/// Frosted panel in the hero: tap either sheet to change the type, the arrows to turn around, then Convert.
struct ConverterPanel: View {
    @Binding var pair: FormatPair
    let start: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 8) {
                fromMenu
                Button {
                    pair.reverse()
                    Haptics.tap()
                } label: {
                    KitHeroIcon(systemName: "arrow.left.arrow.right")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Swap direction")
                .accessibilityIdentifier("panelSwap")
                toSlot
            }
            Button(action: start) {
                Text("Convert \(pair.from.name) to \(pair.to.name)")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(Kit.blue)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("panelConvertButton")
        }
        .kitGlass()
    }

    private var fromMenu: some View {
        Menu {
            Picker("From", selection: Binding(get: { pair.from }, set: { pair.setFrom($0) })) {
                ForEach(FormatPair.sources) { format in
                    Label(format.name, systemImage: format.icon).tag(format)
                }
            }
        } label: {
            FormatSlot(caption: "From", format: pair.from, canChange: true)
        }
        .accessibilityLabel("From \(pair.from.name)")
        .accessibilityIdentifier("panelFrom")
    }

    @ViewBuilder private var toSlot: some View {
        let targets = FormatPair.targets(for: pair.from)
        if targets.count > 1 {
            Menu {
                Picker("To", selection: Binding(get: { pair.to }, set: { pair.setTo($0) })) {
                    ForEach(targets) { format in
                        Label(format.name, systemImage: format.icon).tag(format)
                    }
                }
            } label: {
                FormatSlot(caption: "To", format: pair.to, canChange: true)
            }
            .accessibilityLabel("To \(pair.to.name)")
            .accessibilityIdentifier("panelTo")
        } else {
            FormatSlot(caption: "To", format: pair.to, canChange: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("To \(pair.to.name)")
                .accessibilityIdentifier("panelTo")
        }
    }
}

struct FormatSlot: View {
    let caption: String
    let format: FileFormat
    let canChange: Bool

    var body: some View {
        VStack(spacing: 7) {
            Text(caption).font(.caption.weight(.semibold)).opacity(0.9)
            FormatSheet(format, width: 58)
            HStack(spacing: 4) {
                Text(format.name).font(.subheadline.weight(.semibold))
                if canChange { Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .foregroundStyle(Color.white)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// One conversion, drawn as input sheet → output sheet.
struct ConverterTile: View {
    let kind: ConverterKind
    let wide: Bool
    let unlimited: Bool

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 16) {
                    FormatFlow(kind: kind, width: 36)
                    title
                    Spacer(minLength: 0)
                    if unlimited { freeBadge }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 4) {
                        FormatFlow(kind: kind, width: 30).frame(height: 38)
                        Spacer(minLength: 0)
                        if unlimited { freeBadge }
                    }
                    title
                }
            }
        }
        .kitCard()
        .contentShape(Rectangle())
    }

    private var title: some View {
        Text(kind.title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.primary)
            .multilineTextAlignment(.leading)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
    }

    private var freeBadge: some View {
        Text("FREE")
            .font(.caption2.weight(.heavy))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Kit.blue)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Kit.tint, in: Capsule())
    }
}
