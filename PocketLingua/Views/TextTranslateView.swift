import SwiftUI

@MainActor
struct TextTranslateView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var speech: SpeechOutput
    @State private var text = ""
    @State private var busy = false
    @State private var result: TranslationEntry?
    @State private var errorText: String?
    /// Goes up when the text is cleared, so an answer that is still on its way is ignored.
    @State private var request = 0
    @FocusState private var editing: Bool

    private var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                LanguageBar().kitCard()
                PackBanner(source: model.pair.source, target: model.pair.target)
                editor
                translateButton
                if let errorText { ErrorCard(message: errorText) }
                if let result {
                    if model.pair.source == nil { detected(result) }
                    ResultCard(entry: result)
                }
                QuotaLabel(remaining: model.remainingToday, limit: FreePlan.dailyTranslations)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Kit.page)
        .navigationTitle("Text")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editing = false }.accessibilityIdentifier("keyboardDone")
            }
        }
        .onAppear { model.refreshQuota() }
        .onDisappear { speech.stop() }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Type or paste text", text: $text, axis: .vertical)
                .font(.title3)
                .lineLimit(4...12)
                .focused($editing)
                .accessibilityIdentifier("sourceField")
            HStack {
                PasteButton(payloadType: String.self) { strings in
                    let pasted = strings.joined(separator: "\n")
                    Task { @MainActor in text = pasted }
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
                Spacer()
                if !text.isEmpty {
                    Button { clear() } label: { ActionIcon(systemName: "xmark") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear text")
                        .accessibilityIdentifier("clearText")
                }
            }
        }
        .kitCard(padding: 16)
    }

    private var translateButton: some View {
        Button { translate() } label: {
            if busy { ProgressView().tint(.white) } else { Label("Translate", systemImage: "character.bubble.fill") }
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .disabled(isBlank || busy)
        .accessibilityIdentifier("translateButton")
    }

    private func detected(_ entry: TranslationEntry) -> some View {
        Label("Detected \(LanguageNames.name(entry.sourceID))", systemImage: "sparkle.magnifyingglass")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("detectedLabel")
    }

    private func clear() {
        request += 1
        busy = false
        text = ""
        result = nil
        errorText = nil
    }

    private func translate() {
        editing = false
        busy = true
        errorText = nil
        let source = model.pair.source
        let target = model.pair.target
        let current = request
        Task {
            do {
                let entry = try await model.translateAndSave(text, from: source, to: target, kind: .text)
                guard current == request else { return }
                result = entry
            } catch {
                guard current == request else { return }
                result = nil
                errorText = model.message(for: error)
            }
            busy = false
        }
    }
}
