import SwiftUI
import PDFKit
import UniformTypeIdentifiers

/// How many files of a batch are really finished. There is no invented percentage for a single file.
@MainActor
final class JobProgress: ObservableObject {
    @Published private(set) var done = 0
    @Published private(set) var total = 1

    func begin(_ count: Int) {
        done = 0
        total = max(1, count)
    }

    func step() { done = min(done + 1, total) }

    /// Files of the last batch that couldn't be converted, or nil.
    private(set) var problem: String?

    /// Converts each file. In a batch, a file that fails doesn't stop the others.
    func each(_ urls: [URL], _ convert: @MainActor (URL) async throws -> Conversion) async throws -> [Conversion] {
        problem = nil
        var out: [Conversion] = []
        var failed: [String] = []
        var firstError: Error?
        for url in urls {
            do {
                out.append(try await convert(url))
            } catch {
                if urls.count == 1 || Task.isCancelled { throw error }
                failed.append(url.lastPathComponent)
                firstError = firstError ?? error
            }
            step()
        }
        if out.isEmpty, let firstError { throw firstError }
        if !failed.isEmpty { problem = "\(failed.count) not converted: \(failed.joined(separator: ", "))" }
        return out
    }
}

/// Common frame for every converter screen: the from → to header, option cards, a pinned Convert button,
/// the daily-limit gate, progress overlay, errors, and navigation to the result.
@MainActor
struct ConverterScaffold<Content: View>: View {
    let kind: ConverterKind
    let ready: Bool
    let actionTitle: String
    let jobs: Int
    let run: @MainActor (JobProgress) async throws -> [Conversion]
    let content: Content

    @EnvironmentObject private var pro: ProStore
    @EnvironmentObject private var usage: UsageLimiter
    @EnvironmentObject private var router: Router
    @StateObject private var progress = JobProgress()
    @State private var working = false
    /// Set to open the paywall; `.sheet(item:)` hands the reason to the sheet (with `isPresented:` the sheet could
    /// read a stale nil reason because the state was set in the same update).
    @State private var paywall: PaywallRequest?
    @State private var errorText: String?
    @State private var errorTitle = "Conversion failed"
    @State private var job: Task<Void, Never>?

    init(kind: ConverterKind, ready: Bool, actionTitle: String = "Convert", jobs: Int = 1,
         run: @escaping @MainActor (JobProgress) async throws -> [Conversion], @ViewBuilder content: () -> Content) {
        self.kind = kind
        self.ready = ready
        self.actionTitle = actionTitle
        self.jobs = jobs
        self.run = run
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                content
                Text(usageFooter)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
                    .accessibilityIdentifier("usageFooter")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .background(Kit.page.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { convertBar }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(working) // Cancel is the way out of a running conversion
        .onDisappear { job?.cancel() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !pro.isPro {
                    Button { paywall = PaywallRequest(reason: nil) } label: {
                        Image(systemName: "crown.fill").foregroundStyle(Kit.blue)
                    }
                    .accessibilityLabel("Go Pro")
                    .accessibilityIdentifier("crownButton")
                }
            }
        }
        .overlay {
            if working { workingOverlay }
        }
        .sheet(item: $paywall) { request in PaywallView(reason: request.reason) }
        .alert(errorTitle, isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            FormatFlow(kind: kind, width: 52, arrow: .white)
            Text(kind.subtitle)
                .font(.subheadline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var convertBar: some View {
        Button { start() } label: { Label(actionTitle, systemImage: "arrow.triangle.2.circlepath") }
            .buttonStyle(KitPrimaryButtonStyle())
            .disabled(!ready || working)
            .accessibilityIdentifier("convertButton")
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Kit.page)
    }

    private var workingOverlay: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 18) {
                FormatFlow(kind: kind, width: 46)
                if progress.total > 1 {
                    ProgressView(value: Double(progress.done), total: Double(progress.total)).tint(Kit.blue)
                    Text("File \(min(progress.done + 1, progress.total)) of \(progress.total)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                } else {
                    ProgressView().controlSize(.large).tint(Kit.blue)
                    Text("Converting…").font(.subheadline.weight(.semibold))
                }
                Button { cancel() } label: {
                    Text("Cancel")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Kit.blue)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Kit.tint, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("cancelConvertButton")
            }
            .padding(26)
            .frame(maxWidth: 270)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workingOverlay")
    }

    private var usageFooter: String {
        if pro.isPro { return "Pro: unlimited conversions. Everything is converted on your iPhone." }
        if !kind.countsTowardLimit { return "Unlimited on the free plan. Free PDFs include a small watermark." }
        let left = usage.remaining(isPro: false) ?? 0
        return "\(left) of \(usage.limit) free conversions left today."
    }

    private func cancel() {
        job?.cancel()
        job = nil
        working = false
    }

    private func start() {
        if kind.countsTowardLimit && !usage.canConvert(isPro: pro.isPro, count: jobs) {
            paywall = PaywallRequest(reason: "You've used today's \(usage.limit) free conversions. Go Pro for unlimited conversions, or come back tomorrow.")
            Haptics.warning()
            return
        }
        progress.begin(jobs)
        working = true
        job = Task { @MainActor in
            // Let the progress overlay appear before heavy work starts.
            try? await Task.sleep(nanoseconds: 50_000_000)
            do {
                let results = try await run(progress)
                guard !Task.isCancelled else { return }
                if kind.countsTowardLimit { usage.record(isPro: pro.isPro, count: results.count) }
                working = false
                Haptics.success()
                let count = results.count == 1 ? "1 file converted" : "\(results.count) files converted"
                if let problem = progress.problem {
                    router.flash("\(count). \(problem)")
                } else if results.count > 1 {
                    router.flash(count)
                }
                if results.count == 1, let only = results.first {
                    router.path.append(.result(only.id))
                } else if !results.isEmpty {
                    router.path.append(.history)
                }
            } catch {
                guard !Task.isCancelled else { return } // the user cancelled; nothing to report
                working = false
                Haptics.error()
                if case ConvertError.alreadyCompact = error { errorTitle = "Already compact" } else { errorTitle = "Conversion failed" }
                errorText = error.localizedDescription
            }
        }
    }
}

/// Small "PRO" capsule shown next to Pro-only options on the free plan.
struct ProBadge: View {
    var body: some View {
        Text("PRO")
            .font(.caption2.weight(.heavy))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Kit.blue, in: Capsule())
            .foregroundStyle(.white)
    }
}

/// A toggle that opens the paywall instead of switching on when the user is not Pro.
struct ProToggle: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    var identifier: String
    @EnvironmentObject var pro: ProStore
    @State private var showPaywall = false

    var body: some View {
        Toggle(isOn: Binding(get: { isOn && pro.isPro }, set: { newValue in
            if newValue && !pro.isPro { showPaywall = true } else { isOn = newValue }
        })) {
            HStack(spacing: 8) {
                Image(systemName: systemImage).foregroundStyle(Kit.blue).frame(width: 26).accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.medium))
                if !pro.isPro { ProBadge() }
            }
        }
        .tint(Kit.blue)
        .frame(minHeight: 44)
        .accessibilityIdentifier(identifier)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}

// MARK: - PDF input

/// Lists the chosen PDFs with Browse Files / Choose from Recent buttons.
struct PDFInputSection: View {
    @Binding var files: [URL]
    let multiple: Bool
    var reorderable = false
    @Binding var showImporter: Bool
    @Binding var showRecent: Bool
    @EnvironmentObject var history: HistoryStore

    var body: some View {
        OptionCard(multiple ? "PDFs (\(files.count))" : "PDF") {
            if files.isEmpty {
                EmptyInput(text: multiple ? "No PDFs selected" : "No PDF selected", systemName: "doc.badge.plus", identifier: "noInput")
            }
            ForEach(Array(files.enumerated()), id: \.offset) { index, url in row(index, url) }
            HStack(spacing: 12) {
                Button { showImporter = true } label: {
                    ActionTile(systemName: "folder", title: "Files")
                }
                .accessibilityLabel(multiple ? "Add from Files" : "Choose from Files")
                .accessibilityIdentifier("browseFilesButton")
                Button { showRecent = true } label: {
                    ActionTile(systemName: "clock.arrow.circlepath", title: "Recent")
                }
                .disabled(history.recentPDFs.isEmpty)
                .opacity(history.recentPDFs.isEmpty ? 0.45 : 1)
                .accessibilityLabel("Choose from Recent")
                .accessibilityIdentifier("chooseRecentButton")
            }
            .buttonStyle(.plain)
        }
    }

    private func row(_ index: Int, _ url: URL) -> some View {
        HStack(spacing: 10) {
            PDFFileLabel(url: url, number: reorderable ? index + 1 : nil)
            Spacer(minLength: 0)
            if reorderable && files.count > 1 {
                rowButton("arrow.up", "Move up") { move(index, by: -1) }
                    .disabled(index == 0)
                    .opacity(index == 0 ? 0.3 : 1)
                rowButton("arrow.down", "Move down") { move(index, by: 1) }
                    .disabled(index == files.count - 1)
                    .opacity(index == files.count - 1 ? 0.3 : 1)
            }
            rowButton("xmark", "Remove") { if files.indices.contains(index) { files.remove(at: index) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inputRow")
    }

    private func rowButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(icon == "xmark" ? Color.secondary : Kit.blue)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func move(_ index: Int, by delta: Int) {
        let target = index + delta
        guard files.indices.contains(index), files.indices.contains(target) else { return }
        files.swapAt(index, target)
        Haptics.tap()
    }
}

/// First page, name and page count of a chosen PDF.
private struct PDFFileLabel: View {
    let url: URL
    let number: Int?
    @State private var pages: Int?

    var body: some View {
        HStack(spacing: 12) {
            PDFThumbnail(url: url)
                .frame(width: 42, height: 56)
                .overlay(alignment: .topLeading) {
                    if let number {
                        Text("\(number)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Kit.blue, in: Circle())
                            .offset(x: -7, y: -7)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(url.deletingPathExtension().lastPathComponent).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let pages {
                    Text("\(pages) page\(pages == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: url) { pages = ConvertEngine.pageCount(url) }
    }
}

extension View {
    /// Presents the Files importer and the recent-PDF picker that feed a `PDFInputSection`.
    func pdfInputPickers(files: Binding<[URL]>, multiple: Bool, showImporter: Binding<Bool>, showRecent: Binding<Bool>) -> some View {
        modifier(PDFInputPickers(files: files, multiple: multiple, showImporter: showImporter, showRecent: showRecent))
    }

    /// Says which picked files couldn't be added.
    func addProblemAlert(_ problem: Binding<String?>) -> some View {
        alert("Couldn't add everything", isPresented: Binding(get: { problem.wrappedValue != nil }, set: { if !$0 { problem.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem.wrappedValue ?? "")
        }
    }
}

private struct PDFInputPickers: ViewModifier {
    @Binding var files: [URL]
    let multiple: Bool
    @Binding var showImporter: Bool
    @Binding var showRecent: Bool
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: multiple) { result in
                guard case .success(let urls) = result else { return }
                let added = InputFiles.importCopies(urls)
                if multiple { files += added.copies } else if let first = added.copies.first { files = [first] }
                guard let text = added.problem else { return }
                // Let the file browser close first, or the alert can't be shown.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { problem = text }
            }
            .sheet(isPresented: $showRecent) {
                RecentPDFPicker(multiple: multiple) { urls in
                    if multiple { files += urls } else if let first = urls.first { files = [first] }
                }
            }
            .addProblemAlert($problem)
    }
}

struct RecentPDFPicker: View {
    let multiple: Bool
    let onPick: ([URL]) -> Void
    @EnvironmentObject var history: HistoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [URL] = []

    var body: some View {
        NavigationStack {
            List(history.recentPDFs) { file in
                Button {
                    if multiple {
                        if let i = picked.firstIndex(of: file.url) { picked.remove(at: i) } else { picked.append(file.url) }
                    } else {
                        onPick([file.url])
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 12) {
                        PDFThumbnail(url: file.url).frame(width: 42, height: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.url.deletingPathExtension().lastPathComponent).font(.body.weight(.semibold)).lineLimit(1)
                            Text(file.date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if let i = picked.firstIndex(of: file.url) {
                            Text("\(i + 1)").font(.headline).foregroundStyle(.white)
                                .frame(width: 28, height: 28).background(Kit.blue, in: Circle())
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("recentPick")
                .cardRow()
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Kit.page.ignoresSafeArea())
            .overlay {
                if history.recentPDFs.isEmpty {
                    KitEmpty(systemName: "doc", title: "No PDFs yet", message: "Converted PDFs appear here.")
                }
            }
            .navigationTitle("Recent PDFs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if multiple {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add (\(picked.count))") { onPick(picked); dismiss() }
                            .disabled(picked.isEmpty)
                            .accessibilityIdentifier("usePickedButton")
                    }
                }
            }
        }
    }
}

struct PDFThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.3)))
        .task(id: url) {
            image = PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 120, height: 160), for: .mediaBox)
        }
    }
}

/// One paywall presentation and why it opened.
struct PaywallRequest: Identifiable {
    let id = UUID()
    let reason: String?
}
