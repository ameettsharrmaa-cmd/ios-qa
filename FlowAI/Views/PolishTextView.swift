import SwiftUI
import UniformTypeIdentifiers

/// Paste, type or import (.txt from Files) existing text and polish it like a dictation.
@MainActor
struct PolishTextView: View {
    let initialStyle: FlowStyle
    let onPolish: (String, FlowStyle) -> Void

    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var style: FlowStyle = .clean
    @State private var showImporter = false
    @State private var showPaywall = false
    @State private var importError: String?
    @State private var importNote: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    editor
                    KitSectionTitle("Write it as")
                    StyleTiles(selected: style, isPro: pro.isPro) { chosen in
                        if chosen.isPro && !pro.isPro { showPaywall = true } else { style = chosen }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Polish Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Polish") {
                        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        dismiss()
                        onPolish(input, style)
                    }
                    .fontWeight(.semibold)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("polishButton")
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text]) { result in
                load(result)
            }
            .alert("Couldn't Import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .onAppear { style = (initialStyle.isPro && !pro.isPro) ? .clean : initialStyle }
            .onChange(of: text) { _, new in DictationLaunch.shared.isTyping = !new.isEmpty }
            .onDisappear { DictationLaunch.shared.isTyping = false }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .frame(height: 190)
                .accessibilityLabel("Text to polish")
                .accessibilityIdentifier("polishInput")
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Paste notes, a rough draft or a transcript")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            if let importNote {
                Text(importNote).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("importNote")
            }
            Button { showImporter = true } label: { Label("Import Text File", systemImage: "folder") }
                .buttonStyle(KitSecondaryButtonStyle())
                .accessibilityIdentifier("importTextButton")
        }
        .kitCard()
    }

    static let maxCharacters = 20_000

    /// UTF-16 files start with a mark. Other files with zero bytes aren't text.
    static func readText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        return data.contains(0) ? nil : String(data: data, encoding: .isoLatin1)
    }

    private func load(_ result: Result<URL, Error>) {
        importNote = nil
        guard case .success(let url) = result else {
            importError = "That file couldn't be opened."
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url), let s = Self.readText(data) {
            text = String(s.prefix(Self.maxCharacters))
            if s.count > Self.maxCharacters {
                importNote = "This file is long. Only the first \(Self.maxCharacters.formatted()) characters were added."
            }
        } else {
            importError = "That file doesn't contain readable text."
        }
    }
}
