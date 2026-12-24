import SwiftUI
import PDFKit

/// Gives SwiftUI code access to the PDFView for navigation.
final class PDFProxy {
    weak var view: PDFView?
}

struct PDFReaderView: View {
    let url: URL
    let startIndex: Int
    @Binding var position: ReadingPosition?
    @Binding var jump: ReadingPosition?
    @Binding var speakRequest: Int
    @ObservedObject var speech: SpeechReader

    @State private var document: PDFDocument?
    @State private var failed = false
    @State private var locked = false
    @State private var askPassword = false
    @State private var password = ""
    @State private var proxy = PDFProxy()
    @State private var page = 0
    @State private var query = ""
    @State private var results: [PDFSelection] = []
    @State private var resultIndex = 0
    @State private var speechSelection: PDFSelection?

    /// Read aloud queues this many pages at a time.
    private static let speechPageLimit = 40

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var highlights: [PDFSelection] {
        var all = results
        if let speechSelection { all.append(speechSelection) }
        return all
    }

    var body: some View {
        VStack(spacing: 0) {
            if let document, !locked {
                PDFKitView(document: document, proxy: proxy, startPage: startIndex, highlights: highlights) { index in
                    pageChanged(index)
                }
                .accessibilityIdentifier("pdfView")
                footer(document)
            } else if failed {
                ContentUnavailableView("Can't open this PDF", systemImage: "exclamationmark.triangle",
                                       description: Text("The file may be damaged."))
            } else if locked {
                ContentUnavailableView {
                    Label("This PDF is protected", systemImage: "lock.doc")
                } description: {
                    Text("Enter its password to read it. The password isn't stored.")
                } actions: {
                    Button("Enter Password") { askPassword = true }.buttonStyle(.borderedProminent).tint(Kit.blue)
                }
            } else {
                ProgressView()
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search in PDF")
        .task { load() }
        .task(id: query) { await search() }
        .onChange(of: jump) { _, target in
            guard let target else { return }
            go(to: target.index)
            jump = nil
        }
        .onChange(of: speakRequest) { _, _ in startSpeech() }
        .onChange(of: speech.current) { _, segment in followSpeech(segment) }
        .alert("Password", isPresented: $askPassword) {
            SecureField("Password", text: $password)
            Button("Unlock") { unlock() }
            Button("Cancel", role: .cancel) { password = "" }
        } message: {
            Text("This document is password protected.")
        }
    }

    /// White tray: matches while searching, else page progress with page buttons.
    private func footer(_ document: PDFDocument) -> some View {
        VStack(spacing: 8) {
            ProgressView(value: Double(min(page + 1, document.pageCount)), total: Double(max(1, document.pageCount)))
                .tint(Kit.blue)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                if !trimmedQuery.isEmpty {
                    matchControls
                } else {
                    footerButton("chevron.left", label: "Previous page", id: "prevPage", disabled: page <= 0) { go(to: page - 1) }
                }
                Spacer(minLength: 4)
                Text("Page \(page + 1) of \(document.pageCount)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityIdentifier("pageIndicator")
                if trimmedQuery.isEmpty {
                    Spacer(minLength: 4)
                    footerButton("chevron.right", label: "Next page", id: "nextPage", disabled: page >= document.pageCount - 1) {
                        go(to: page + 1)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background(TrayBackground())
    }

    private var matchControls: some View {
        HStack(spacing: 6) {
            Text(results.isEmpty ? "No matches" : "\(resultIndex + 1) of \(results.count)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .accessibilityIdentifier("matchCount")
            footerButton("chevron.up", label: "Previous match", id: "prevMatch", disabled: results.isEmpty) { step(-1) }
            footerButton("chevron.down", label: "Next match", id: "nextMatch", disabled: results.isEmpty) { step(1) }
        }
    }

    private func footerButton(_ icon: String, label: String, id: String, disabled: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) { TrayIcon(systemName: icon).opacity(disabled ? 0.4 : 1) }
            .buttonStyle(.plain)
            .disabled(disabled)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    private func load() {
        guard document == nil else { return }
        guard let doc = PDFDocument(url: url) else { failed = true; return }
        document = doc
        locked = doc.isLocked
        if doc.isLocked {
            askPassword = true
        } else {
            didOpen(doc)
        }
    }

    private func unlock() {
        guard let document else { return }
        if document.unlock(withPassword: password) {
            locked = false
            didOpen(document)
        } else {
            askPassword = true
        }
        password = ""
    }

    private func didOpen(_ doc: PDFDocument) {
        page = min(max(0, startIndex), max(0, doc.pageCount - 1))
        position = ReadingPosition(index: page, total: doc.pageCount)
    }

    private func pageChanged(_ index: Int) {
        guard let document else { return }
        page = index
        position = ReadingPosition(index: index, total: document.pageCount)
    }

    private func go(to index: Int) {
        guard let document, let target = document.page(at: min(max(0, index), document.pageCount - 1)) else { return }
        proxy.view?.go(to: target)
    }

    private func search() async {
        let q = trimmedQuery
        guard q.count >= 2, let document else {
            results = []
            return
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        if Task.isCancelled { return }
        let found = document.findString(q, withOptions: [.caseInsensitive, .diacriticInsensitive])
        for selection in found {
            selection.color = UIColor.systemYellow.withAlphaComponent(0.55)
        }
        results = found
        resultIndex = 0
        if let first = found.first { proxy.view?.go(to: first) }
    }

    private func step(_ delta: Int) {
        guard !results.isEmpty else { return }
        resultIndex = (resultIndex + delta + results.count) % results.count
        proxy.view?.go(to: results[resultIndex])
    }

    private func startSpeech() {
        guard let document else { return }
        let next: (Int) -> [SpeechSegment] = { first in
            var start = first
            while start < document.pageCount {
                let end = min(document.pageCount, start + Self.speechPageLimit)
                var units: [(unit: Int, text: String)] = []
                for index in start..<end {
                    units.append((unit: index, text: document.page(at: index)?.string ?? ""))
                }
                let segments = SpeechSettings.segments(units: units)
                if !segments.isEmpty { return segments }
                start = end // only pictures here: look further on
            }
            return []
        }
        speech.speak(next(page), more: next)
    }

    private func followSpeech(_ segment: SpeechSegment?) {
        guard let segment, let document, let pdfPage = document.page(at: segment.unit) else {
            speechSelection = nil
            return
        }
        let selection = pdfPage.selection(for: segment.range)
        selection?.color = UIColor(red: 0.22, green: 0.64, blue: 0.97, alpha: 0.4)
        speechSelection = selection
        if segment.unit != page { go(to: segment.unit) }
    }
}

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let proxy: PDFProxy
    let startPage: Int
    let highlights: [PDFSelection]
    let onPageChange: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPageChange: onPageChange) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.pageShadowsEnabled = true
        view.backgroundColor = UIColor(Kit.page)
        view.document = document
        proxy.view = view
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)),
                                               name: .PDFViewPageChanged, object: view)
        if startPage > 0, let target = document.page(at: min(startPage, document.pageCount - 1)) {
            DispatchQueue.main.async { view.go(to: target) }
        }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.onPageChange = onPageChange
        if view.document !== document { view.document = document }
        view.highlightedSelections = highlights.isEmpty ? nil : highlights
    }

    final class Coordinator: NSObject {
        var onPageChange: (Int) -> Void
        init(onPageChange: @escaping (Int) -> Void) { self.onPageChange = onPageChange }

        @objc func pageChanged(_ note: Notification) {
            guard let view = note.object as? PDFView, let page = view.currentPage, let document = view.document else { return }
            let index = document.index(for: page)
            DispatchQueue.main.async { self.onPageChange(index) }
        }
    }
}
