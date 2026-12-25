import SwiftUI

/// What the + button offers.
@MainActor
struct AddSheet: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var router: AppRouter

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Add to your library").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    tile("PDF", "From Files", "doc.richtext.fill", "add-pdf") { router.addFile(.pdf, library, pro) }
                    tile("EPUB", "Without DRM", "book.closed.fill", "add-epub") { router.addFile(.epub, library, pro) }
                    tile("Text", "TXT or RTF", "doc.text.fill", "add-text") { router.addFile(.text, library, pro) }
                    tile("Paste", "Any text", "doc.on.clipboard.fill", "add-paste") { router.addText(library, pro) }
                }
                Label("Files stay on this iPhone", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .background(Kit.page.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func tile(_ title: String, _ subtitle: String, _ icon: String, _ id: String,
                      _ action: @escaping () -> Void) -> some View {
        Button(action: action) { KitTile(systemName: icon, title: title, subtitle: subtitle) }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
    }
}

@MainActor
struct PasteSheet: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var imports: ImportCenter
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var confirmDiscard = false

    private var hasWords: Bool { PDFPageText.hasWords(text) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextField("Title", text: $title)
                    .font(.headline)
                    .padding(14)
                    .background(Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityIdentifier("pasteTitle")
                editor
                Button("Add to library", action: save)
                    .buttonStyle(KitPrimaryButtonStyle())
                    .disabled(!hasWords)
                    .accessibilityIdentifier("pasteSave")
            }
            .padding(16)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Paste text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasWords { confirmDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .primaryAction) {
                    PasteButton(payloadType: String.self) { strings in
                        let pasted = strings.joined(separator: "\n\n")
                        Task { @MainActor in text += text.isEmpty ? pasted : "\n\n" + pasted }
                    }
                }
            }
            .confirmationDialog("Discard this text?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(hasWords)
    }

    private var editor: some View {
        TextEditor(text: $text)
            .scrollContentBackground(.hidden)
            .padding(10)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Paste or type here").foregroundStyle(.secondary).padding(.horizontal, 15).padding(.vertical, 18)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Text to listen to")
            .accessibilityIdentifier("pasteText")
    }

    private func save() {
        let firstLine = text.split(whereSeparator: { $0.isNewline }).first { PDFPageText.hasWords(String($0)) } ?? ""
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        imports.importText(text, title: typed.isEmpty ? String(firstLine.prefix(40)) : typed, into: library)
        dismiss()
    }
}

/// Offers text recognition for a PDF made of pictures.
@MainActor
struct ScanSheet: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @StateObject private var scanner = ScanReader()
    let bookID: UUID

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let book = library.book(bookID) { content(book) }
            }
            .padding(24)
        }
        .background(Kit.page.ignoresSafeArea())
        .presentationDetents([.large])
        .interactiveDismissDisabled(scanner.isRunning)
        .onChange(of: scanner.phase) { _, phase in if phase == .finished { finished() } }
        .onDisappear { scanner.cancel() }
    }

    @ViewBuilder
    private func content(_ book: EPBook) -> some View {
        BookCover(book: book)
            .frame(width: 150)
            .overlay { if scanner.isRunning { ScanLine() } }
            .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
            .padding(.top, 20)
        Text(book.title).font(.title3.bold()).multilineTextAlignment(.center)
        switch scanner.phase {
        case .running(let done, let total):
            running(done, total)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.secondary)
            startButton(book, "Try again")
            closeButton("Close")
        case .idle, .finished:
            offer(book)
        }
    }

    @ViewBuilder
    private func offer(_ book: EPBook) -> some View {
        let ready = min(ScanReader.pagesReady(in: library.folder(book.id)), book.scanPages)
        Text(book.scanPages == 1 ? "1 page is a picture. EarPages can recognize its words so a voice can read them."
             : "\(book.scanPages) pages are pictures. EarPages can recognize their words so a voice can read them.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        Label("Done on this iPhone", systemImage: "lock.fill").font(.footnote).foregroundStyle(.secondary)
        startButton(book, ready > 0 ? "Continue at page \(ready + 1)" : "Recognize text")
        closeButton("Not now")
    }

    private func startButton(_ book: EPBook, _ title: String) -> some View {
        Button {
            guard pro.isPro else { return router.show(.paywall) }
            if player.bookID == book.id { player.pause(); player.close() }
            scanner.start(book, library: library)
        } label: {
            Label(title, systemImage: pro.isPro ? "text.viewfinder" : "lock.fill")
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .accessibilityIdentifier("scanStart")
    }

    private func closeButton(_ title: String) -> some View {
        Button(title) { dismiss() }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("scanClose")
    }

    @ViewBuilder
    private func running(_ done: Int, _ total: Int) -> some View {
        ProgressView(value: Double(done), total: Double(max(total, 1))).tint(Kit.blue)
        Text("Page \(min(done + 1, total)) of \(total)")
            .font(.headline.monospacedDigit())
            .accessibilityIdentifier("scanProgress")
        Button("Cancel") { scanner.cancel() }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("scanCancel")
    }

    private func finished() {
        Haptics.success()
        guard let book = library.book(bookID) else { return dismiss() }
        router.open(book, player)
    }
}

/// A light bar moving over the page while it is being recognized.
private struct ScanLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var down = false

    var body: some View {
        GeometryReader { geo in
            Rectangle()
                .fill(LinearGradient(colors: [Kit.sky.opacity(0), Kit.sky.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                .frame(height: 40)
                .offset(y: down ? geo.size.height - 40 : 0)
        }
        .clipped()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { down = true }
        }
        .accessibilityHidden(true)
    }
}
