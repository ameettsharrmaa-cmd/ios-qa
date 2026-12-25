import AVFoundation
import SwiftUI
import UIKit

@MainActor
struct ChatView: View {
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var usage: UsageMeter
    @StateObject private var model: ChatViewModel
    @StateObject private var voice = VoiceInput()
    @StateObject private var speaker = Speaker()
    @State private var draft: String
    @State private var paywall: PaywallRequest?
    @State private var attach: AttachKind?
    @State private var showPhotoChoice = false
    @State private var toast: String?
    @State private var pendingQuestion: Bool
    /// The message field when dictation began, and what dictation last wrote into it.
    @State private var typedBefore = ""
    @State private var dictated = ""
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var composerFocused: Bool

    private static let interruptions = NotificationCenter.default
        .publisher(for: AVAudioSession.interruptionNotification)
        .receive(on: DispatchQueue.main)

    private static let documentQuestion = "What are the key points of this document?"

    /// `question` was typed on the home screen: it is sent as soon as the chat opens.
    init(thread: ChatThread, store: ChatStore, question: String? = nil) {
        _model = StateObject(wrappedValue: ChatViewModel(thread: thread, store: store, engine: EngineFactory.make()))
        let template = AssistantTemplate.find(thread.templateID)
        let initial: String
        if !thread.messages.isEmpty {
            initial = ""
        } else if let question {
            initial = question
        } else if thread.hasDocument {
            initial = Self.documentQuestion
        } else {
            initial = template.starterPrompt
        }
        _draft = State(initialValue: initial)
        _pendingQuestion = State(initialValue: question != nil && thread.messages.isEmpty)
    }

    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            if model.availability.isAvailable {
                messagesList
                composer
            } else {
                AvailabilityView(availability: model.availability) { model.refreshAvailability() }
                Spacer(minLength: 0)
            }
            Text("AI can make mistakes. Check important info.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
                .accessibilityIdentifier("disclaimer")
        }
        .frame(maxWidth: .infinity)
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(model.thread.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                CrownButton(isPro: pro.isPro) { paywall = PaywallRequest(reason: nil) }
            }
        }
        .sheet(item: $paywall) { request in PaywallView(reason: request.reason) }
        .modifier(AttachmentPickers(kind: $attach, onResult: handleAttachment))
        .confirmationDialog("Ask about a photo", isPresented: $showPhotoChoice, titleVisibility: .visible) {
            Button("Take Photo") { attach = AttachKind.cameraOrLibrary }
            Button("Choose from Library") { attach = .library }
            Button("Cancel", role: .cancel) {}
        }
        .toast($toast)
        .onChange(of: voice.transcript) { _, text in
            // Once the text was changed by hand, late words must not overwrite it.
            guard !text.isEmpty, draft == dictated else { return }
            dictated = DictationText.join(typedBefore, text)
            draft = dictated
        }
        .onChange(of: draft) { _, text in
            if voice.isRecording && text != dictated { voice.discard() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { voice.stop() }
        }
        .onReceive(Self.interruptions) { _ in
            voice.stop() // a call or Siri took the microphone
        }
        .onAppear {
            // Only an answer that arrived counts as a free message.
            model.onReply = { [usage, pro] in usage.record(isPro: pro.isPro) }
            sendPendingQuestion()
        }
        .onDisappear {
            speaker.stop()
            voice.discard()
            model.leave()
        }
        .sensoryFeedback(.success, trigger: model.completedReplies)
    }

    // MARK: Messages

    private var messagesList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if model.thread.hasDocument { documentBanner }
                    if model.thread.messages.isEmpty { emptyState }
                    ForEach(model.thread.messages) { message in
                        MessageBubble(
                            message: message,
                            isStreaming: model.isStreaming && message.id == model.thread.messages.last?.id,
                            isLast: message.id == model.thread.messages.last?.id,
                            isSpeaking: speaker.speakingID == message.id,
                            onCopy: { copy(message) },
                            onSpeak: { speak(message) },
                            onRegenerate: { regenerate() }
                        )
                        .id(message.id)
                    }
                    if let error = model.errorMessage {
                        retryRow(error, icon: "exclamationmark.bubble.fill", id: "errorMessage")
                    } else if model.needsAnswer {
                        retryRow("There is no answer to this yet.", icon: "ellipsis.bubble.fill", id: "noAnswerRow")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.thread.messages.last?.text) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: model.thread.messages.count) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private var documentBanner: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: "doc.text.fill", size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("Asking about \(model.thread.documentTitle ?? "your document")")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(model.thread.documentWasTruncated
                     ? "Long text was shortened to fit."
                     : "\((model.thread.documentText ?? "").count) characters")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { model.removeDocument() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove document")
            .disabled(model.isStreaming)
        }
        .padding(12)
        .background(Kit.tint, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("documentBanner")
    }

    private struct Idea: Identifiable {
        let icon: String
        let text: String
        var id: String { text }
    }

    private static let ideas = [
        Idea(icon: "sofa.fill", text: "Plan a relaxing weekend at home"),
        Idea(icon: "percent", text: "Explain compound interest simply"),
        Idea(icon: "gift.fill", text: "Write a birthday message for my sister"),
    ]

    private var emptyState: some View {
        VStack(spacing: 8) {
            KitIconBox(systemName: model.thread.hasDocument ? "doc.text.fill" : model.template.icon, size: 76)
                .padding(.bottom, 6)
            Text(model.template.name).font(.title3.bold())
            Text(model.template.summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if model.template.id == AssistantTemplate.general.id && !model.thread.hasDocument {
                VStack(spacing: 10) {
                    ForEach(Self.ideas) { ideaButton($0) }
                }
                .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private func ideaButton(_ idea: Idea) -> some View {
        Button { draft = idea.text } label: {
            HStack(spacing: 12) {
                KitIconBox(systemName: idea.icon, solid: false, size: 38)
                Text(idea.text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .kitCard(padding: 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func retryRow(_ text: String, icon: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(text).font(.subheadline)
            }
            Button { regenerate() } label: {
                Label("Try Again", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Kit.blue)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .kitCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    // MARK: Composer

    /// Rounded card: the text on top, the tools and the send button below it.
    private var composer: some View {
        VStack(spacing: 2) {
            TextField("Message Chat AI", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .focused($composerFocused)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .accessibilityIdentifier("composerField")
            HStack(spacing: 2) {
                attachButton
                micButton
                if !pro.isPro {
                    Text("\(usage.remaining) free messages left today")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.leading, 4)
                        .accessibilityIdentifier("remainingHint")
                }
                Spacer(minLength: 4)
                sendOrStopButton
            }
        }
        .padding(6)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
            .stroke(composerFocused ? Kit.blue.opacity(0.5) : Kit.line))
        .shadow(color: .black.opacity(0.07), radius: 12, y: 4)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var micButton: some View {
        Button { toggleVoice() } label: {
            Image(systemName: voice.isRecording ? "mic.fill" : "mic")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(voice.isRecording ? Color.white : Kit.blue)
                .frame(width: 44, height: 44)
                .background(voice.isRecording ? Color.red : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(voice.isRecording ? "Stop dictation" : "Dictate")
        .accessibilityIdentifier("micButton")
    }

    @ViewBuilder
    private var sendOrStopButton: some View {
        if model.isStreaming {
            Button { model.stop() } label: { RoundActionIcon(systemName: "stop.fill") }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop")
                .accessibilityIdentifier("stopButton")
        } else {
            Button { submit() } label: { RoundActionIcon(systemName: "arrow.up", active: !trimmedDraft.isEmpty) }
                .buttonStyle(.plain)
                .disabled(trimmedDraft.isEmpty)
                .accessibilityLabel("Send")
                .accessibilityIdentifier("sendButton")
        }
    }

    private var attachLabel: some View {
        Label("Attach", systemImage: "plus")
            .labelStyle(.iconOnly)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(Kit.blue)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }

    @ViewBuilder
    private var attachButton: some View {
        if pro.isPro {
            Menu {
                Button("Import File", systemImage: "doc") { attach = .file }
                Button("Paste Text", systemImage: "doc.on.clipboard") { attach = .paste }
                Button("Photo Text", systemImage: "camera") { showPhotoChoice = true }
            } label: {
                attachLabel
            }
            .accessibilityIdentifier("attachMenu")
        } else {
            Button { paywall = PaywallRequest(reason: PaywallRequest.attachments) } label: { attachLabel }
                .buttonStyle(.plain)
                .accessibilityIdentifier("attachMenu")
        }
    }

    // MARK: Actions

    private var limitReason: String { PaywallRequest.dailyLimit(usage.limit) }

    private func sendPendingQuestion() {
        // With no model the question stays in the composer for when it becomes available.
        guard pendingQuestion, model.availability.isAvailable else { return }
        pendingQuestion = false
        submit()
    }

    private func submit() {
        let text = trimmedDraft
        guard !text.isEmpty, !model.isStreaming else { return }
        guard usage.canSend(isPro: pro.isPro) else {
            paywall = PaywallRequest(reason: limitReason)
            return
        }
        voice.discard()
        if model.fitPrompt(text).wasTruncated { toast = "Long text was shortened to fit." }
        draft = ""
        composerFocused = false
        model.send(text)
    }

    private func regenerate() {
        guard !model.isStreaming else { return }
        guard usage.canSend(isPro: pro.isPro) else {
            paywall = PaywallRequest(reason: limitReason)
            return
        }
        model.regenerate()
    }

    private func copy(_ message: ChatMessage) {
        UIPasteboard.general.string = message.text
        toast = "Copied"
    }

    private func speak(_ message: ChatMessage) {
        guard pro.isPro else {
            paywall = PaywallRequest(reason: PaywallRequest.voice)
            return
        }
        speaker.toggle(id: message.id, text: message.text)
    }

    private func toggleVoice() {
        guard pro.isPro else {
            paywall = PaywallRequest(reason: PaywallRequest.voice)
            return
        }
        if voice.isRecording {
            voice.stop()
            return
        }
        speaker.stop()
        Task {
            if let problem = await voice.start() { toast = problem }
            typedBefore = draft
            dictated = draft
        }
    }

    private func handleAttachment(_ result: AttachmentResult) {
        switch result {
        case .text(let title, let text):
            let fitted = model.attachDocument(title: title, text: text)
            toast = fitted.wasTruncated ? "Attached. Long text was shortened to fit." : "Attached \(title)"
            if trimmedDraft.isEmpty { draft = Self.documentQuestion }
        case .failure(let message):
            toast = message
        }
    }
}

/// Filled round button face for send and stop. Use as a Button label.
struct RoundActionIcon: View {
    let systemName: String
    var active = true

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(active ? Color.white : Color.secondary)
            .frame(width: 44, height: 44)
            .background(active ? AnyShapeStyle(Kit.blue) : AnyShapeStyle(Kit.tint), in: Circle())
            .contentShape(Circle())
    }
}

/// Reply text on its own, so SwiftUI only parses Markdown again when this text changes:
/// older bubbles stay untouched while a long answer streams in below them.
private struct ReplyText: View {
    let text: String
    var body: some View { Text(MarkdownRenderer.attributed(text)) }
}

/// Three dots that take turns, shown until the first words arrive. Still when Reduce Motion is on.
private struct ThinkingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let step = 0.5

    var body: some View {
        HStack(spacing: 10) {
            if reduceMotion {
                dots(active: 1)
            } else {
                TimelineView(.periodic(from: .now, by: Self.step)) { context in
                    let tick = Int(context.date.timeIntervalSinceReferenceDate / Self.step)
                    dots(active: tick % 3).animation(.easeInOut(duration: Self.step), value: tick)
                }
            }
            Text("Thinking").font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Thinking")
    }

    private func dots(active: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Kit.blue)
                    .frame(width: 8, height: 8)
                    .opacity(index == active ? 1 : 0.3)
            }
        }
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    let isStreaming: Bool
    let isLast: Bool
    let isSpeaking: Bool
    let onCopy: () -> Void
    let onSpeak: () -> Void
    let onRegenerate: () -> Void

    private static let userShape = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20,
                                                          bottomTrailingRadius: 6, topTrailingRadius: 20)
    private static let replyShape = UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 20,
                                                           bottomTrailingRadius: 20, topTrailingRadius: 20)

    var body: some View {
        if message.role == .user {
            userBubble
        } else {
            VStack(alignment: .leading, spacing: 0) {
                reply
                if !isStreaming && !message.text.isEmpty { actions }
            }
        }
    }

    private var userBubble: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 48)
            Text(message.text)
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .foregroundStyle(.white)
                .background(Kit.blue, in: Self.userShape)
                .accessibilityIdentifier("userBubble")
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc", action: onCopy)
                }
        }
    }

    // No shadow here: it would be redrawn for every streamed word.
    private var reply: some View {
        HStack(spacing: 0) {
            Group {
                if message.text.isEmpty {
                    ThinkingView()
                } else {
                    ReplyText(text: message.text)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .background(Kit.card, in: Self.replyShape)
            .overlay(Self.replyShape.stroke(Kit.line))
            .accessibilityIdentifier("assistantBubble")
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc", action: onCopy)
                ShareLink(item: message.text)
            }
            Spacer(minLength: 24)
        }
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button(action: onCopy) { actionIcon("doc.on.doc") }
                .accessibilityLabel("Copy")
                .accessibilityIdentifier("copyButton")
            ShareLink(item: message.text) { actionIcon("square.and.arrow.up") }
                .accessibilityLabel("Share")
                .accessibilityIdentifier("shareButton")
            Button(action: onSpeak) { actionIcon(isSpeaking ? "stop.circle" : "speaker.wave.2") }
                .accessibilityLabel(isSpeaking ? "Stop reading" : "Read aloud")
                .accessibilityIdentifier("speakButton")
            if isLast {
                Button(action: onRegenerate) { actionIcon("arrow.clockwise") }
                    .accessibilityLabel("Regenerate")
                    .accessibilityIdentifier("regenerateButton")
            }
        }
        .buttonStyle(.plain)
    }

    private func actionIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Kit.blue)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
