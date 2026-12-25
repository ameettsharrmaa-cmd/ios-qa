import SwiftUI
import PDFKit

struct BookmarksView: View {
    let itemID: UUID
    let current: ReadingPosition?
    /// "Page" or "Paragraph".
    let unit: String
    let onJump: (ReadingPosition) -> Void

    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var askLabel = false
    @State private var label = ""

    private var item: DocItem? { library.item(itemID) }

    private var bookmarks: [Bookmark] {
        (item?.bookmarks ?? []).sorted { a, b in
            a.position.index == b.position.index ? a.created < b.created : a.position.index < b.position.index
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        label = current.map { "\(unit) \($0.index + 1)" } ?? "Bookmark"
                        askLabel = true
                    } label: {
                        Label(current.map { "Bookmark \(unit.lowercased()) \($0.index + 1)" } ?? "Bookmark this spot",
                              systemImage: "bookmark.fill")
                    }
                    .disabled(current == nil)
                    .accessibilityIdentifier("addBookmark")
                }

                Section("Bookmarks") {
                    if bookmarks.isEmpty {
                        Text("No bookmarks yet. Add one to come back to this spot later.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(bookmarks) { mark in
                            Button {
                                onJump(mark.position)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "bookmark.fill").foregroundStyle(Theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(mark.label).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                        Text("\(unit) \(mark.position.index + 1) · \(mark.created.formatted(date: .abbreviated, time: .omitted))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityIdentifier("bookmarkRow")
                        }
                        .onDelete { offsets in
                            let ids = Set(offsets.map { bookmarks[$0].id })
                            library.removeBookmarks(itemID, ids: ids)
                        }
                    }
                }

                if let last = item?.position, last.total > 0 {
                    Section("Last Read") {
                        Button {
                            onJump(last)
                            dismiss()
                        } label: {
                            Label("\(unit) \(last.index + 1) of \(last.total)", systemImage: "clock.arrow.circlepath")
                        }
                        .accessibilityIdentifier("lastReadRow")
                    }
                }
            }
            .kitListBackground()
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("bookmarksDone")
                }
            }
            .alert("Add Bookmark", isPresented: $askLabel) {
                TextField("Name", text: $label)
                Button("Add") {
                    if let current {
                        library.addBookmark(itemID, label: label, at: current)
                        Haptics.success()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Give this spot a name you'll recognize.")
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Converts a document to PDF, then offers Save to Library and Share.
struct ConvertView: View {
    let sourceURL: URL
    let kind: DocKind
    let title: String

    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .working
    @State private var saved = false
    @State private var showPaywall = false

    enum Phase {
        case working
        case done(url: URL, pages: Int, bytes: Int64)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                phaseContent.padding(.horizontal, 20).padding(.vertical, 24)
            }
            .frame(maxWidth: .infinity)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Convert to PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task { await run() }
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
    }

    @ViewBuilder private var phaseContent: some View {
        switch phase {
        case .working:
            VStack(spacing: 28) {
                flow
                ProgressView("Creating PDF…")
                    .tint(Kit.blue)
                    .accessibilityIdentifier("convertProgress")
            }
            .padding(.top, 60)
            .frame(maxWidth: .infinity)
        case .done(let url, let pages, let bytes):
            result(url: url, pages: pages, bytes: bytes)
        case .failed(let message):
            KitEmpty(systemName: "exclamationmark.triangle", title: "Couldn't convert this file", message: message)
        }
    }

    /// Source type → PDF.
    private var flow: some View {
        HStack(spacing: 18) {
            KindBadge(kind: kind, ext: sourceURL.pathExtension, size: 84)
            Image(systemName: "arrow.right").font(.title2.weight(.bold)).foregroundStyle(Kit.blue).accessibilityHidden(true)
            KindBadge(kind: .pdf, ext: "pdf", size: 84)
        }
    }

    private func result(url: URL, pages: Int, bytes: Int64) -> some View {
        VStack(spacing: 20) {
            DocCover(kind: .pdf, ext: "pdf", url: url, cornerRadius: 14)
                .frame(width: 170, height: 226)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Kit.line))
                .shadow(color: .black.opacity(0.14), radius: 12, y: 6)
            VStack(spacing: 4) {
                Text("\(title).pdf").font(.headline).multilineTextAlignment(.center)
                Text("\(pages) page\(pages == 1 ? "" : "s") · \(Bytes.string(bytes))")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("convertResult")
            VStack(spacing: 12) {
                Button { save(url) } label: {
                    Label(saved ? "Saved to Library" : "Save to Library",
                          systemImage: saved ? "checkmark.circle.fill" : "tray.and.arrow.down")
                }
                .buttonStyle(KitPrimaryButtonStyle())
                .disabled(saved)
                .accessibilityIdentifier("saveConvertedButton")

                ShareLink(item: url) { Label("Share PDF", systemImage: "square.and.arrow.up") }
                    .buttonStyle(KitSecondaryButtonStyle())
                    .accessibilityIdentifier("shareConvertedButton")
            }
            if saved {
                Text("Saved to your library").font(.footnote).foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("savedLabel")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func run() async {
        guard case .working = phase else { return }
        do {
            let data = try await PDFConverter.convert(url: sourceURL, kind: kind)
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let out = dir.appendingPathComponent(LibraryStore.safeFileName("\(title).pdf"))
            try data.write(to: out, options: .atomic)
            phase = .done(url: out, pages: PDFDocument(data: data)?.pageCount ?? 0, bytes: Int64(data.count))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func save(_ url: URL) {
        guard LibraryLogic.canAdd(currentCount: library.items.count, isPro: pro.isPro) else {
            showPaywall = true
            return
        }
        guard let data = try? Data(contentsOf: url),
              library.add(data: data, fileName: url.lastPathComponent) != nil else { return }
        saved = true
        Haptics.success()
    }
}
