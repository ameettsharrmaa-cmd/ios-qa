import SwiftUI

enum ReaderPrefs {
    static let fontSize = "reader.fontSize"
    static let lineSpacing = "reader.lineSpacing"
    static let serif = "reader.serif"
    static let theme = "reader.theme"
    static let tray = "reader.tray"
}

/// Builds an AttributedString with background marks over NSRanges of the text.
enum Highlighter {
    static func attributed(_ text: String, _ marks: [(NSRange, Color)]) -> AttributedString {
        guard !marks.isEmpty else { return AttributedString(text) }
        let ns = text as NSString
        var out = AttributedString()
        var cursor = 0
        for (range, color) in marks.sorted(by: { $0.0.location < $1.0.location }) {
            guard range.location >= cursor, range.length > 0, NSMaxRange(range) <= ns.length else { continue }
            if range.location > cursor {
                out.append(AttributedString(ns.substring(with: NSRange(location: cursor, length: range.location - cursor))))
            }
            var piece = AttributedString(ns.substring(with: range))
            piece.backgroundColor = color
            out.append(piece)
            cursor = NSMaxRange(range)
        }
        if cursor < ns.length {
            out.append(AttributedString(ns.substring(from: cursor)))
        }
        return out
    }
}

/// Reader mode for TXT, RTF and Markdown: adjustable type, themes, search and read aloud.
struct TextReaderView: View {
    let url: URL
    let kind: DocKind
    let start: ReadingPosition?
    @Binding var position: ReadingPosition?
    @Binding var jump: ReadingPosition?
    @Binding var speakRequest: Int
    @ObservedObject var speech: SpeechReader

    @EnvironmentObject var pro: ProStore
    @AppStorage(ReaderPrefs.fontSize) private var fontSize: Double = 19
    @AppStorage(ReaderPrefs.lineSpacing) private var lineSpacing: Double = 7
    @AppStorage(ReaderPrefs.serif) private var serif = true
    @AppStorage(ReaderPrefs.theme) private var themeRaw = ReaderTheme.paper.rawValue
    @ScaledMetric(relativeTo: .body) private var bodyReference: CGFloat = 17

    @State private var paragraphs: [ReaderParagraph] = []
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var visible: Int?
    @State private var query = ""
    @State private var hits: [TextSearch.Hit] = []
    @State private var hitIndex = 0
    @State private var showSettings = false
    @State private var searching = false
    @State private var showPaywall = false
    @AppStorage(ReaderPrefs.tray) private var trayOpen = true

    /// Read aloud queues this many paragraphs at a time (the PDF reader: 40 pages).
    private static let speechParagraphLimit = 300

    private var theme: ReaderTheme {
        let chosen = ReaderTheme(rawValue: themeRaw) ?? .paper
        return chosen.isPro && !pro.isPro ? .paper : chosen
    }

    private var typeScale: CGFloat { bodyReference / 17 }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ZStack {
            theme.surround.ignoresSafeArea()
            if loadFailed {
                ContentUnavailableView("Can't read this file", systemImage: "doc.questionmark",
                                       description: Text("Its text couldn't be decoded."))
            } else if loaded && paragraphs.isEmpty {
                ContentUnavailableView("This document is empty", systemImage: "doc")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: CGFloat(fontSize) * 0.9) {
                        ForEach(paragraphs) { paragraph in
                            paragraphView(paragraph)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(paragraph.id)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 24)
                    .padding(.vertical, 28)
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
                }
                .scrollPosition(id: $visible)
                .accessibilityIdentifier("readerView")
                // The card is the scroll view's frame, not the text's: a card as tall as a huge file would be costly to draw.
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(theme.background)
                        .shadow(color: .black.opacity(0.07), radius: 10, y: 4)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 10)
            }
        }
        .foregroundStyle(theme.foreground)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomArea }
        .searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search in document")
        .toolbarBackground(theme.surround, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(theme.barScheme, for: .navigationBar)
        .sheet(isPresented: $showSettings) {
            ReaderSettingsView().presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .task { load() }
        .task(id: query) { await runSearch() }
        .onChange(of: visible) { _, newValue in
            if let newValue { position = ReadingPosition(index: newValue, total: paragraphs.count) }
        }
        .onChange(of: jump) { _, target in
            guard let target, !paragraphs.isEmpty else { return }
            withAnimation { visible = ReaderParser.index(for: target, in: paragraphs) }
            jump = nil
        }
        .onChange(of: speakRequest) { _, _ in startSpeech() }
        .onChange(of: speech.current) { _, segment in
            if let segment, segment.unit != visible {
                withAnimation(.easeInOut(duration: 0.35)) { visible = segment.unit }
            }
        }
    }

    // MARK: - Paragraphs

    private func readerFont(_ scale: CGFloat = 1, weight: Font.Weight = .regular) -> Font {
        .system(size: CGFloat(fontSize) * typeScale * scale, weight: weight, design: serif ? .serif : .default)
    }

    private func marks(for paragraph: ReaderParagraph) -> [(NSRange, Color)] {
        var result: [(NSRange, Color)] = []
        if let segment = speech.current, segment.unit == paragraph.id {
            result.append((segment.range, Theme.speechHighlight))
        }
        if trimmedQuery.count >= 2 {
            for range in TextSearch.ranges(of: trimmedQuery, in: paragraph.text) {
                result.append((range, Theme.searchHighlight))
            }
        }
        return result
    }

    @ViewBuilder private func paragraphView(_ paragraph: ReaderParagraph) -> some View {
        let text = Text(Highlighter.attributed(paragraph.text, marks(for: paragraph)))
        switch paragraph.style {
        case .heading(let level):
            text
                .font(readerFont(level == 1 ? 1.5 : (level == 2 ? 1.25 : 1.1), weight: .bold))
                .foregroundStyle(theme == .paper ? Theme.accent : theme.foreground)
                .padding(.top, level == 1 ? 4 : 10)
                .accessibilityAddTraits(.isHeader)
        case .bullet(let marker):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(marker).font(readerFont()).foregroundStyle(Theme.accent)
                text.font(readerFont()).lineSpacing(CGFloat(lineSpacing))
            }
            .padding(.leading, 4)
        case .quote:
            text
                .font(readerFont().italic())
                .lineSpacing(CGFloat(lineSpacing))
                .padding(.leading, 16)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.accent.opacity(0.6)).frame(width: 3)
                }
        case .code:
            text
                .font(.system(size: CGFloat(fontSize) * typeScale * 0.82, design: .monospaced))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.foreground.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        case .body:
            text
                .font(readerFont())
                .lineSpacing(CGFloat(lineSpacing))
        }
    }

    /// Search results, else the text tray. Hidden while the document is read aloud (that bar takes its place).
    @ViewBuilder private var bottomArea: some View {
        if !trimmedQuery.isEmpty {
            searchBar
        } else if !searching && !speech.isActive && loaded && !paragraphs.isEmpty {
            if trayOpen {
                ReaderTray(fontSize: $fontSize, current: theme, isPro: pro.isPro, choose: choose,
                           more: { showSettings = true },
                           collapse: { withAnimation(.easeInOut(duration: 0.2)) { trayOpen = false } })
            } else {
                HStack {
                    Spacer()
                    Button { withAnimation(.easeInOut(duration: 0.2)) { trayOpen = true } } label: {
                        KitCircleIcon(systemName: "textformat.size")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show text and theme controls")
                    .accessibilityIdentifier("trayOpenButton")
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
        }
    }

    private func choose(_ theme: ReaderTheme) {
        if theme.isPro && !pro.isPro {
            showPaywall = true
        } else {
            themeRaw = theme.rawValue
            Haptics.tap()
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(hits.isEmpty ? "No matches" : "\(hitIndex + 1) of \(hits.count)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .accessibilityIdentifier("matchCount")
                if hits.indices.contains(hitIndex) {
                    Text(hits[hitIndex].snippet).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button { step(-1) } label: { TrayIcon(systemName: "chevron.up").opacity(hits.isEmpty ? 0.4 : 1) }
                .disabled(hits.isEmpty)
                .accessibilityLabel("Previous match")
                .accessibilityIdentifier("prevMatch")
            Button { step(1) } label: { TrayIcon(systemName: "chevron.down").opacity(hits.isEmpty ? 0.4 : 1) }
                .disabled(hits.isEmpty)
                .accessibilityLabel("Next match")
                .accessibilityIdentifier("nextMatch")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background(TrayBackground())
    }

    // MARK: - Actions

    private func load() {
        guard !loaded else { return }
        do {
            let raw: String
            if kind == .rtf {
                raw = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                             documentAttributes: nil).string
            } else {
                raw = try TextLoader.load(url)
            }
            paragraphs = ReaderParser.paragraphs(from: raw, markdown: kind == .markdown)
            loaded = true
            guard !paragraphs.isEmpty else { return }
            let target = start.map { ReaderParser.index(for: $0, in: paragraphs) } ?? 0
            position = ReadingPosition(index: target, total: paragraphs.count)
            if target > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { visible = target }
            }
        } catch {
            loaded = true
            loadFailed = true
        }
    }

    private func runSearch() async {
        let q = trimmedQuery
        guard q.count >= 2 else {
            hits = []
            hitIndex = 0
            return
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled { return }
        hits = TextSearch.hits(for: q, in: paragraphs.map(\.text))
        hitIndex = 0
        if let first = hits.first { withAnimation { visible = first.paragraph } }
    }

    private func step(_ delta: Int) {
        guard !hits.isEmpty else { return }
        hitIndex = (hitIndex + delta + hits.count) % hits.count
        withAnimation { visible = hits[hitIndex].paragraph }
    }

    private func startSpeech() {
        let from = visible ?? position?.index ?? 0
        // Paragraph ids are their indices. Queueing an utterance for every sentence to the end of a 20 MB file
        // meant hundreds of thousands of AVSpeechUtterances, so queue a part at a time like the PDF reader does.
        let all = paragraphs
        let next: (Int) -> [SpeechSegment] = { index in
            let units = all.dropFirst(max(0, index)).prefix(Self.speechParagraphLimit).map { (unit: $0.id, text: $0.text) }
            return SpeechSettings.segments(units: units)
        }
        speech.speak(next(from), more: next)
    }
}

/// White panel with rounded top corners that also fills the bottom safe area.
struct TrayBackground: View {
    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26)
            .fill(Kit.card)
            .shadow(color: .black.opacity(0.08), radius: 10, y: -3)
            .ignoresSafeArea(edges: .bottom)
    }
}

/// Rounded square button face used in the reading trays.
struct TrayIcon: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(Kit.blue)
            .frame(width: 44, height: 44)
            .background(Kit.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// Tray under the page: text size and themes, with the full settings one tap away.
struct ReaderTray: View {
    @Binding var fontSize: Double
    let current: ReaderTheme
    let isPro: Bool
    let choose: (ReaderTheme) -> Void
    let more: () -> Void
    let collapse: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button { fontSize = max(14, fontSize - 1) } label: { TrayIcon(systemName: "textformat.size.smaller") }
                    .accessibilityLabel("Smaller text")
                    .accessibilityIdentifier("traySmaller")
                Slider(value: $fontSize, in: 14...32, step: 1) { Text("Text size") }
                    .tint(Kit.blue)
                    .accessibilityIdentifier("traySizeSlider")
                Button { fontSize = min(32, fontSize + 1) } label: { TrayIcon(systemName: "textformat.size.larger") }
                    .accessibilityLabel("Larger text")
                    .accessibilityIdentifier("trayLarger")
                Button(action: more) { TrayIcon(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Reading settings")
                    .accessibilityIdentifier("readerSettingsButton")
            }
            HStack(spacing: 8) {
                ForEach(ReaderTheme.allCases) { theme in themeButton(theme) }
                Button(action: collapse) { TrayIcon(systemName: "chevron.down") }
                    .accessibilityLabel("Hide controls")
                    .accessibilityIdentifier("trayCloseButton")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .background(TrayBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("readerTray")
    }

    private func themeButton(_ theme: ReaderTheme) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let locked = theme.isPro && !isPro
        return Button { choose(theme) } label: {
            HStack(spacing: 3) {
                if locked { Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold)) }
                Text(theme.name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(theme.foreground)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(theme.background, in: shape)
            .overlay(shape.stroke(current == theme ? Kit.blue : Color.secondary.opacity(0.3),
                                  lineWidth: current == theme ? 2 : 1))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(locked ? "\(theme.name) theme, Pro" : "\(theme.name) theme")
        .accessibilityAddTraits(current == theme ? .isSelected : [])
        .accessibilityIdentifier("trayTheme-\(theme.rawValue)")
    }
}

struct ReaderSettingsView: View {
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ReaderPrefs.fontSize) private var fontSize: Double = 19
    @AppStorage(ReaderPrefs.lineSpacing) private var lineSpacing: Double = 7
    @AppStorage(ReaderPrefs.serif) private var serif = true
    @AppStorage(ReaderPrefs.theme) private var themeRaw = ReaderTheme.paper.rawValue
    @State private var showPaywall = false

    private var current: ReaderTheme {
        let chosen = ReaderTheme(rawValue: themeRaw) ?? .paper
        return chosen.isPro && !pro.isPro ? .paper : chosen
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Theme") {
                    HStack(spacing: 0) {
                        ForEach(ReaderTheme.allCases) { theme in
                            Button { choose(theme) } label: { swatch(theme) }
                                .buttonStyle(.plain)
                                .frame(maxWidth: .infinity)
                                .accessibilityLabel(theme.isPro && !pro.isPro ? "\(theme.name) theme, Pro" : "\(theme.name) theme")
                                .accessibilityAddTraits(current == theme ? .isSelected : [])
                                .accessibilityIdentifier("theme-\(theme.rawValue)")
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Text") {
                    VStack(alignment: .leading) {
                        LabeledContent("Size", value: "\(Int(fontSize)) pt")
                        Slider(value: $fontSize, in: 14...32, step: 1) {
                            Text("Text size")
                        } minimumValueLabel: {
                            Image(systemName: "textformat.size.smaller")
                        } maximumValueLabel: {
                            Image(systemName: "textformat.size.larger")
                        }
                        .accessibilityIdentifier("fontSizeSlider")
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("Line spacing", value: "\(Int(lineSpacing))")
                        Slider(value: $lineSpacing, in: 0...16, step: 1) {
                            Text("Line spacing")
                        } minimumValueLabel: {
                            Image(systemName: "text.alignleft")
                        } maximumValueLabel: {
                            Image(systemName: "text.justify")
                        }
                        .accessibilityIdentifier("lineSpacingSlider")
                    }
                    Toggle("Serif typeface", isOn: $serif)
                        .tint(Theme.accent)
                        .accessibilityIdentifier("serifToggle")
                }

                Section("Preview") {
                    Text("Good reading needs nothing more than clear type, a calm page and a little room to breathe.")
                        .font(.system(size: CGFloat(fontSize), design: serif ? .serif : .default))
                        .lineSpacing(CGFloat(lineSpacing))
                        .foregroundStyle(current.foreground)
                        .padding(.vertical, 8)
                        .listRowBackground(current.background)
                }
            }
            .kitListBackground()
            .navigationTitle("Reading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("readerSettingsDone")
                }
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
    }

    private func choose(_ theme: ReaderTheme) {
        if theme.isPro && !pro.isPro {
            showPaywall = true
        } else {
            themeRaw = theme.rawValue
            Haptics.tap()
        }
    }

    private func swatch(_ theme: ReaderTheme) -> some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Circle()
                    .fill(theme.background)
                    .overlay(Circle().stroke(current == theme ? Theme.accent : Color.secondary.opacity(0.35),
                                             lineWidth: current == theme ? 3 : 1))
                    .overlay(Text("Aa").font(.system(size: 17, weight: .semibold, design: .serif)).foregroundStyle(theme.foreground))
                    .frame(width: 50, height: 50)
                if theme.isPro && !pro.isPro {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(Theme.accent))
                }
            }
            Text(theme.name).font(.caption)
        }
    }
}
