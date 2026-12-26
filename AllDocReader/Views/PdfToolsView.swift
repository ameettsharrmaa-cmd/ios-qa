import StoreKit
import SwiftUI

/// Which on-device PDF tool the screen is running.
enum PdfToolMode { case merge, split, compress }

/// Merge, split and compress. Everything runs on the device; the result can be opened or shared.
@MainActor
struct PdfToolsView: View {
    @EnvironmentObject private var app: AppModel
    let mode: PdfToolMode

    @State private var busy = false
    @State private var error: String?
    @State private var result: URL?
    @State private var resultNote: String?
    // Merge: a growing list of picked PDFs.
    @State private var mergeFiles: [URL] = []
    // Split / Compress: one source.
    @State private var source: URL?
    @State private var pageCount: Int?
    @State private var ranges = ""

    private var title: String {
        switch mode {
        case .merge: return "Merge PDFs"
        case .split: return "Split PDF"
        case .compress: return "Compress PDF"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: title, titleWeight: .medium, onBack: { app.screen = .tools })
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch mode {
                    case .merge: merge
                    case .split: split
                    case .compress: compress
                    }
                    if busy { working }
                    if let error { errorBox(error) }
                    if let result { resultBox(result) }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .screenBackground()
        }
        .background(Pal.surfaceWhite)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Pal.textSecondary)
    }

    // MARK: Merge

    @ViewBuilder private var merge: some View {
        note("Combine two or more PDFs into one, in the order shown.")
        OutlineButton(title: "Add PDFs", enabled: !busy, id: "toolAddPdfs") {
            app.pick(title: "Add PDFs", extensions: ["pdf"], multiple: true) { urls in
                mergeFiles.append(contentsOf: urls)
                result = nil
                error = nil
            }
        }
        if mergeFiles.isEmpty {
            Text("No files yet.").font(.system(size: 13)).foregroundStyle(Pal.textHint).accessibilityIdentifier("toolNoFiles")
        } else {
            ForEach(Array(mergeFiles.enumerated()), id: \.offset) { index, url in
                mergeRow(index, url)
            }
        }
        FilledButton(title: "Merge \(mergeFiles.count) files", enabled: !busy && mergeFiles.count >= 2, fullWidth: true, id: "toolMerge") {
            let files = mergeFiles
            run(note: "Merged \(files.count) files.", fallback: "Merge failed") { try PDFTools.merge(files, outName: "merged.pdf") }
        }
    }

    private func mergeRow(_ index: Int, _ url: URL) -> some View {
        HStack {
            Text("\(index + 1). \(url.lastPathComponent)")
                .font(.system(size: 13))
                .foregroundStyle(Pal.textPrimary)
                .accessibilityIdentifier("toolMergeFile-\(index + 1)")
            Spacer(minLength: 0)
            Button {
                if index < mergeFiles.count { mergeFiles.remove(at: index) }
                result = nil
            } label: {
                Text("Remove").font(.system(size: 14)).foregroundStyle(Pal.pdfRed).frame(minHeight: 40)
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityIdentifier("toolMergeRemove-\(index + 1)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Pal.surfaceGray))
    }

    // MARK: Split and compress

    private func pickSource() {
        app.pick(title: "Pick PDF", extensions: ["pdf"]) { urls in
            guard let url = urls.first else { return }
            source = url
            result = nil
            error = nil
            ranges = ""
            pageCount = try? PDFTools.pageCount(url)
        }
    }

    private var pickButton: some View {
        OutlineButton(title: source == nil ? "Pick PDF" : "Change PDF", enabled: !busy, id: "toolPickPdf") { pickSource() }
    }

    @ViewBuilder private var split: some View {
        note("Pick a PDF, then enter the pages to extract (e.g. 1-3, 5, 8).")
        pickButton
        if let source {
            let pages: String = pageCount.map { "  (\($0) pages)" } ?? ""
            Text(source.lastPathComponent + pages)
                .font(.system(size: 13))
                .foregroundStyle(Pal.textPrimary)
                .accessibilityIdentifier("toolSourceName")
            OutlinedField(placeholder: "Pages, e.g. 1-3, 5", text: $ranges, id: "toolRanges")
            FilledButton(title: "Extract pages", enabled: !busy && !ranges.trimmingCharacters(in: .whitespaces).isEmpty,
                         fullWidth: true, id: "toolExtract") {
                let total: Int = pageCount ?? 0
                let indices = PDFTools.parseRanges(ranges, total: total)
                if indices.isEmpty {
                    error = "Enter valid pages (1-\(total))"
                    return
                }
                run(note: "Extracted \(indices.count) pages.", fallback: "Split failed") {
                    try PDFTools.split(source, pageIndices: indices, outName: "extracted.pdf")
                }
            }
        }
    }

    @ViewBuilder private var compress: some View {
        note("Shrinks scanned / image-heavy PDFs by re-encoding pages as images. Note: text becomes a picture (not selectable). If it can't shrink the file, the original is kept.")
        pickButton
        if let source {
            Text(source.lastPathComponent)
                .font(.system(size: 13))
                .foregroundStyle(Pal.textPrimary)
                .accessibilityIdentifier("toolSourceName")
            FilledButton(title: "Compress", enabled: !busy, fullWidth: true, id: "toolCompress") {
                busy = true
                error = nil
                result = nil
                Task {
                    do {
                        let done = try await Background.run { try PDFTools.compress(source, outName: "compressed.pdf") }
                        result = done.file
                        resultNote = PDFTools.compressNote(before: done.beforeBytes, after: done.afterBytes)
                    } catch {
                        self.error = error.localizedDescription.isEmpty ? "Compress failed" : error.localizedDescription
                    }
                    busy = false
                }
            }
        }
    }

    /// Runs a tool off the main thread and shows its result or its error.
    private func run(note: String, fallback: String, _ work: @escaping () throws -> URL) {
        busy = true
        error = nil
        result = nil
        Task {
            do {
                let file = try await Background.run(work)
                result = file
                resultNote = note
            } catch {
                self.error = error.localizedDescription.isEmpty ? fallback : error.localizedDescription
            }
            busy = false
        }
    }

    // MARK: State boxes

    private var working: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("Working…").font(.system(size: 13)).foregroundStyle(Pal.textSecondary)
        }
        .accessibilityIdentifier("toolWorking")
    }

    private func errorBox(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Pal.pdfRed)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Pal.fillPink))
            .accessibilityIdentifier("toolError")
    }

    private func resultBox(_ file: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Done — \(file.lastPathComponent)")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Pal.xlsxGreen)
                .accessibilityIdentifier("toolDone")
            if let resultNote {
                Text(resultNote).font(.system(size: 12)).foregroundStyle(Pal.textSecondary).accessibilityIdentifier("toolNote")
            }
            HStack(spacing: 8) {
                FilledButton(title: "Open", id: "toolOpen") { app.openDocument(file) }
                OutlineButton(title: "Share", id: "toolShare") { app.share(file) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Pal.fillTeal))
    }
}

/// The paywall. Not reachable while `Subscription.PAYWALL_ENABLED` is false.
@MainActor
struct PaywallView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var store: ProStore

    private let features: [String] = ["paywall_feat_edits", "paywall_feat_convert", "paywall_feat_ads", "paywall_feat_cloud"]

    private var cta: String {
        if store.billingAvailable, let price = store.priceText { return "\(L10n.t("paywall_subscribe")) · \(price)" }
        if store.billingAvailable { return L10n.t("paywall_subscribe") }
        return L10n.t("action_continue")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            closeRow
            header
            featureList
            Spacer(minLength: 12)
            planCard("₹160 / month", "Billed monthly", border: false)
            planCard("Try Now For Free", "3 days free, then ₹990 / year", border: true)
                .overlay(alignment: .topTrailing) { badge }
                .padding(.top, 10)
            ctaButton.padding(.top, 14)
            Text(L10n.t("paywall_cancel_anytime"))
                .font(.system(size: 11))
                .foregroundStyle(Color(hex: 0x555555))
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            if store.billingAvailable { testAccess }
            legal
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0xDBE5FB).ignoresSafeArea())
        .accessibilityIdentifier("paywall")
        .alert("Purchases", isPresented: messageShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }

    private var messageShown: Binding<Bool> {
        Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })
    }

    private var closeRow: some View {
        HStack {
            Spacer()
            Button { app.home() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color(hex: 0x333333))
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.2)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("paywallClose")
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Text("WORD").font(.system(size: 30, weight: .bold)).foregroundStyle(Color(hex: 0x1A3A8F)).accessibilityIdentifier("paywallTitle")
            Text(L10n.t("paywall_tagline")).font(.system(size: 14)).foregroundStyle(Color(hex: 0x3A4A7A))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(features, id: \.self) { key in
                HStack(spacing: 10) {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Pal.xlsxGreen)
                    Text(L10n.t(key)).font(.system(size: 14)).foregroundStyle(Color(hex: 0x222222))
                }
            }
        }
    }

    private func planCard(_ title: String, _ subtitle: String, border: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(border ? Pal.docxBlue : Pal.textPrimary)
            Text(subtitle).font(.system(size: 11)).foregroundStyle(border ? Pal.docxBlue : Pal.textHint)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(border ? Color(hex: 0xEEF3FF) : Color.white))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(border ? Pal.docxBlue : Color.clear, lineWidth: 1))
    }

    private var badge: some View {
        Text("56% OFF")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 10).fill(Pal.xlsxGreen))
            .offset(x: -10, y: -8)
    }

    private var ctaButton: some View {
        Button {
            if store.product != nil {
                Task { if await store.purchase() { app.home() } }
            } else {
                // No store product (as on Android without Play Billing): the developer fallback unlocks the app.
                Subscription.shared.setSubscribed(true)
                app.home()
            }
        } label: {
            Text(cta)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0xA4161A)))
        }
        .buttonStyle(.plain)
        .disabled(store.purchasing)
        .accessibilityIdentifier("paywallCTA")
    }

    private var testAccess: some View {
        Button {
            Subscription.shared.setSubscribed(true)
            app.home()
        } label: {
            Text(L10n.t("paywall_test_access"))
                .font(.system(size: 11))
                .foregroundStyle(Color(hex: 0x777777))
                .frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityIdentifier("paywallTestAccess")
    }

    /// Required by the App Store on a subscription screen (not on the Android screen).
    private var legal: some View {
        VStack(spacing: 2) {
            Text("The subscription renews automatically unless cancelled at least 24 hours before the end of the current period. Payment is charged to your Apple ID. Manage or cancel anytime in Settings › Apple ID › Subscriptions.")
                .font(.system(size: 10))
                .foregroundStyle(Color(hex: 0x555555))
                .multilineTextAlignment(.center)
            HStack(spacing: 16) {
                Button("Restore") { Task { await store.restore(); if Subscription.shared.isSubscribed { app.home() } } }
                    .frame(minHeight: 36)
                    .accessibilityIdentifier("paywallRestore")
                Link("Terms of Use", destination: AppLinks.terms).frame(minHeight: 36)
                Link("Privacy Policy", destination: AppLinks.privacy).frame(minHeight: 36)
            }
            .font(.system(size: 12))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}
