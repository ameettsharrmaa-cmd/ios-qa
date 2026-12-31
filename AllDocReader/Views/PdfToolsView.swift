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
