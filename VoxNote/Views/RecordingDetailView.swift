import SwiftUI

enum DetailTab: String, CaseIterable {
    case transcript = "Transcript"
    case summary = "Summary"
    case todos = "To-dos"
}

struct RecordingDetailView: View {
    let id: UUID
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var audio: AudioEngine
    @Environment(\.dismiss) private var dismiss
    @State private var tab: DetailTab = .transcript
    @State private var showPaywall = false
    @State private var share: ShareItems?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var moving = false
    @State private var deleting = false

    private var r: Recording? { store.recording(id) }

    var body: some View {
        ScrollView {
            if let r {
                VStack(alignment: .leading, spacing: 14) {
                    PlayerCard(r: r)
                    tabs
                    tabContent(r)
                }
                .padding(16)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Kit.page.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar { toolbarItems }
        .onDisappear { if audio.playingID == id { audio.stopPlayback() } }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
        .sheet(isPresented: $moving) { MoveSheet(recordingID: id) }
        .alert("Rename", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Save") { rename() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this recording?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The audio, text and to-dos can't be brought back.") }
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text(r?.title ?? "").font(.headline).lineLimit(1).accessibilityIdentifier("detailTitle")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu { menuItems } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Actions")
                .accessibilityIdentifier("moreMenu")
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        if let r {
            Button("Rename", systemImage: "pencil") {
                newTitle = r.title
                renaming = true
            }
            Button("Move to folder", systemImage: "folder") { moving = true }
            Button("Share audio", systemImage: "waveform") { share = ShareItems(items: [store.url(for: r)]) }
            if let t = r.transcript {
                Button("Share transcript", systemImage: "text.quote") { share = ShareItems(items: [t]) }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
        }
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DetailTab.allCases, id: \.self) { t in
                    Button { tab = t } label: { KitChip(title: t.rawValue, selected: tab == t) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(tab == t ? [.isSelected] : [])
                        .accessibilityIdentifier("detailTab-\(t.rawValue)")
                }
            }
            .padding(.vertical, 3)
        }
    }

    @ViewBuilder
    private func tabContent(_ r: Recording) -> some View {
        switch tab {
        case .transcript:
            TranscriptTab(r: r, showPaywall: $showPaywall, share: $share)
        case .summary:
            SummaryTab(r: r, showPaywall: $showPaywall, share: $share, openTranscript: { tab = .transcript })
        case .todos:
            TodosTab(r: r, showPaywall: $showPaywall)
        }
    }

    private func rename() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { store.modify(id) { $0.title = title } }
    }

    private func delete() {
        guard let r else { return }
        if audio.playingID == id { audio.stopPlayback() }
        dismiss()
        store.delete(r)
    }
}

// MARK: Player

private struct PlayerCard: View {
    let r: Recording
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var audio: AudioEngine

    private var active: Bool { audio.playingID == r.id }
    private var playing: Bool { active && audio.isPlaying }
    private var total: TimeInterval { active && audio.playDuration > 0 ? audio.playDuration : r.duration }
    private var time: TimeInterval { active ? audio.playTime : 0 }

    var body: some View {
        VStack(spacing: 10) {
            Text(r.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).opacity(0.9)
                .frame(maxWidth: .infinity, alignment: .leading)
            KitWaveform(levels: Format.bars(r.levels ?? [], count: 44), progress: active ? time / max(total, 0.1) : 1)
                .frame(height: 54)
            Slider(value: Binding(get: { min(time, max(total, 0.1)) }, set: { audio.seek(to: $0) }), in: 0...max(total, 0.1))
                .tint(.white)
                .disabled(!active)
                .accessibilityLabel("Position")
                .accessibilityValue(Format.duration(time))
                .accessibilityIdentifier("scrubber")
            HStack {
                Text(Format.duration(time))
                Spacer()
                Text(Format.duration(total))
            }
            .font(.caption).monospacedDigit()
            buttons
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            speedMenu.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                skip("gobackward.15", label: "Back 15 seconds", by: -15)
                playButton
                skip("goforward.15", label: "Forward 15 seconds", by: 15)
            }
            Color.clear.frame(height: 1).frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private var playButton: some View {
        Button { audio.play(r.id, url: store.url(for: r)) } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .frame(width: 60, height: 60)
                .background(.white, in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel(playing ? "Pause" : "Play")
        .accessibilityIdentifier("playButton")
    }

    private func skip(_ icon: String, label: String, by seconds: TimeInterval) -> some View {
        Button { audio.seek(to: audio.playTime + seconds) } label: {
            Image(systemName: icon).font(.title2).frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .disabled(!active)
        .opacity(active ? 1 : 0.5)
        .accessibilityLabel(label)
    }

    private var speedMenu: some View {
        Menu {
            Picker("Speed", selection: $audio.rate) {
                Text("1×").tag(Float(1))
                Text("1.5×").tag(Float(1.5))
                Text("2×").tag(Float(2))
            }
        } label: {
            Text(speedText)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(minWidth: 48, minHeight: 44)
                .background(.white.opacity(0.18), in: Capsule())
        }
        .accessibilityLabel("Speed \(speedText)")
        .accessibilityIdentifier("speedPicker")
    }

    private var speedText: String { audio.rate == 1.5 ? "1.5×" : audio.rate == 2 ? "2×" : "1×" }
}

// MARK: Transcript

private struct TranscriptTab: View {
    let r: Recording
    @Binding var showPaywall: Bool
    @Binding var share: ShareItems?
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var audio: AudioEngine
    @EnvironmentObject var work: WorkCenter
    @State private var copied = false
    @State private var confirmReplace = false

    private var busy: Bool { work.transcribing.contains(r.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let text = r.transcript {
                if let lines = r.lines, !lines.isEmpty { timedLines(lines) } else { plain(text) }
                actions(text)
                again
            } else {
                missing
            }
            if let error = work.errors[r.id] { Text(error).font(.footnote).foregroundStyle(.red) }
        }
    }

    private func timedLines(_ lines: [TranscriptLine]) -> some View {
        let current = audio.playingID == r.id ? TimedText.index(at: audio.playTime, in: lines) : nil
        return LazyVStack(spacing: 10) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                Button { audio.play(r.id, url: store.url(for: r), from: line.start) } label: {
                    LineCard(line: line, highlighted: i == current)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Plays from here")
                .accessibilityAddTraits(i == current ? [.isSelected] : [])
                .accessibilityIdentifier("transcriptLine")
            }
        }
    }

    private func plain(_ text: String) -> some View {
        Text(text)
            .textSelection(.enabled)
            .accessibilityIdentifier("transcriptText")
            .kitCard(padding: 16)
    }

    private func actions(_ text: String) -> some View {
        HStack(spacing: 12) {
            Button {
                UIPasteboard.general.string = text
                copied = true
            } label: {
                KitTile(systemName: copied ? "checkmark" : "doc.on.doc", title: copied ? "Copied" : "Copy",
                        subtitle: Format.count(Format.wordCount(text), "word"))
            }
            .accessibilityIdentifier("copyTranscript")
            Button { share = ShareItems(items: [text]) } label: {
                KitTile(systemName: "square.and.arrow.up", title: "Share", subtitle: "Any app")
            }
        }
        .buttonStyle(.plain)
    }

    private var missing: some View {
        VStack(spacing: 10) {
            KitEmpty(systemName: "text.quote", title: "No text yet", message: "Transcription runs on your iPhone.")
            Button(action: transcribe) {
                if busy { ProgressView().tint(.white) } else { Label("Transcribe", systemImage: "text.quote") }
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .disabled(busy)
            .accessibilityIdentifier("transcribeButton")
            language
            quota
        }
        .frame(maxWidth: .infinity)
    }

    /// For a transcript made in the wrong language.
    private var again: some View {
        VStack(spacing: 10) {
            Text("Wrong words? Choose the language that is spoken, then transcribe again.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            language
            Button {
                if work.canTranscribe(isPro: pro.isPro) { confirmReplace = true } else { showPaywall = true }
            } label: {
                if busy { ProgressView().tint(Kit.blue) } else { Text("Transcribe again") }
            }
            .buttonStyle(KitSecondaryButtonStyle())
            .disabled(busy)
            .accessibilityIdentifier("transcribeAgainButton")
            quota
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .confirmationDialog("Replace this text?", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("Replace", role: .destructive) { transcribe() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The summary and to-dos stay as they are.") }
    }

    private var language: some View {
        LanguageMenu { name in
            Label("Language: \(name)", systemImage: "globe")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Kit.blue)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(busy)
    }

    @ViewBuilder
    private var quota: some View {
        if !pro.isPro {
            Text("\(TranscriptQuota().remaining) of \(TranscriptQuota.freeLimit) free transcripts left")
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("quotaLabel")
        }
    }

    private func transcribe() {
        guard work.canTranscribe(isPro: pro.isPro) else {
            showPaywall = true
            return
        }
        work.transcribe(r, store: store, isPro: pro.isPro)
    }
}

private struct LineCard: View {
    let line: TranscriptLine
    let highlighted: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Format.duration(line.start)).font(.caption.weight(.bold)).foregroundStyle(Kit.blue)
            Text(line.text).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlighted ? Kit.tint : Kit.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(highlighted ? Kit.blue : Kit.line, lineWidth: highlighted ? 2 : 1))
        .contentShape(Rectangle())
    }
}

// MARK: Making notes (shared by Summary and To-dos)

private struct MakeNotesButton: View {
    let r: Recording
    @Binding var showPaywall: Bool
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var work: WorkCenter
    @State private var confirmReplace = false

    private var isModel: Bool { NoteMaker.source == .appleIntelligence }
    private var made: Bool { r.summary != nil }
    private var hasNotes: Bool { made || !(r.todos ?? []).isEmpty }

    var body: some View {
        VStack(spacing: 10) {
            if let progress = work.noting[r.id] {
                ProgressView(value: progress) { Text("Reading the transcript…").font(.footnote) }
                    .tint(Kit.blue)
                    .kitCard(padding: 16)
            } else if made {
                Button("Make again") { tap() }.buttonStyle(KitSecondaryButtonStyle()).accessibilityIdentifier("remakeNotes")
            } else {
                Button { tap() } label: { Label(isModel ? "Summarize" : "Find key points", systemImage: "sparkles") }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("makeNotes")
            }
            if !pro.isPro {
                Text("\(NotesQuota().remaining) of \(NotesQuota.freeLimit) free summaries left")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("notesQuotaLabel")
            }
        }
        .frame(maxWidth: .infinity)
        .confirmationDialog("Replace the summary and to-dos?", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("Replace", role: .destructive) { work.makeNotes(r, store: store, isPro: pro.isPro) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your changes to them will be lost.") }
    }

    private func tap() {
        guard work.canMakeNotes(isPro: pro.isPro) else {
            showPaywall = true
            return
        }
        if hasNotes { confirmReplace = true } else { work.makeNotes(r, store: store, isPro: pro.isPro) }
    }
}

// MARK: Summary

private struct SummaryTab: View {
    let r: Recording
    @Binding var showPaywall: Bool
    @Binding var share: ShareItems?
    let openTranscript: () -> Void
    @EnvironmentObject var store: RecordingStore
    @State private var editing = false
    @State private var copied = false

    private var byModel: Bool { r.notesSource == .appleIntelligence }

    var body: some View {
        VStack(spacing: 14) {
            if let summary = r.summary {
                card(summary)
                Text(byModel ? "Written by Apple Intelligence on your iPhone. Check it against the transcript."
                             : "Picked word for word from the transcript.")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("notesSource")
                tiles
                if r.spokenText != nil { MakeNotesButton(r: r, showPaywall: $showPaywall) }
            } else if r.spokenText != nil {
                KitEmpty(systemName: "sparkles", title: "Get the short version", message: "Key points and to-dos, made on your iPhone.")
                MakeNotesButton(r: r, showPaywall: $showPaywall)
            } else {
                KitEmpty(systemName: "text.quote", title: "Text first", message: "A summary needs a transcript with speech in it.")
                if r.transcript == nil {
                    Button("Go to transcript", action: openTranscript).buttonStyle(KitPrimaryButtonStyle())
                }
            }
        }
        .sheet(isPresented: $editing) {
            SummaryEditor(text: r.summary ?? "") { text in store.modify(r.id) { $0.summary = text } }
        }
    }

    private func card(_ summary: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(byModel ? "In short" : "Key sentences", systemImage: byModel ? "sparkles" : "text.quote")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Button { editing = true } label: { KitHeroIcon(systemName: "pencil") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit summary")
                    .accessibilityIdentifier("editSummary")
            }
            Text(summary)
                .font(.body.weight(.medium))
                .textSelection(.enabled)
                .accessibilityIdentifier("summaryText")
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var tiles: some View {
        HStack(spacing: 12) {
            Button {
                UIPasteboard.general.string = Format.notesText(r)
                copied = true
            } label: { KitTile(systemName: copied ? "checkmark" : "doc.on.doc", title: copied ? "Copied" : "Copy", subtitle: "With to-dos") }
                .accessibilityIdentifier("copyNotes")
            Button { share = ShareItems(items: [Format.notesText(r)]) } label: {
                KitTile(systemName: "square.and.arrow.up", title: "Share", subtitle: "Any app")
            }
        }
        .buttonStyle(.plain)
    }
}

private struct SummaryEditor: View {
    @State var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .padding(12)
                .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                .padding(16)
                .background(Kit.page.ignoresSafeArea())
                .accessibilityIdentifier("summaryEditor")
                .navigationTitle("Edit summary")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            onSave(trimmed)
                            dismiss()
                        }
                        .disabled(trimmed.isEmpty)
                    }
                }
        }
    }
}

// MARK: To-dos

private struct TodosTab: View {
    let r: Recording
    @Binding var showPaywall: Bool
    @EnvironmentObject var store: RecordingStore
    @State private var newText = ""
    @State private var editing: TodoItem?
    @State private var editText = ""

    private var todos: [TodoItem] { r.todos ?? [] }
    private var canAdd: Bool { !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 12) {
            if !todos.isEmpty {
                header
                ForEach(todos) { row($0) }
            } else if r.summary != nil {
                KitEmpty(systemName: "checklist", title: "No to-dos found", message: "Add your own below.")
            }
            addRow
            if r.summary == nil && r.spokenText != nil { MakeNotesButton(r: r, showPaywall: $showPaywall) }
        }
        .alert("Edit to-do", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { item in
            TextField("To-do", text: $editText)
            Button("Save") { saveEdit(item) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack {
            KitSectionTitle(r.notesSource == .keySentences ? "Possible to-dos" : "To-dos")
            Text("\(todos.filter(\.done).count) of \(todos.count) done")
                .font(.caption.weight(.semibold)).foregroundStyle(Kit.blue)
                .fixedSize()
                .accessibilityIdentifier("todoCount")
        }
    }

    private func row(_ item: TodoItem) -> some View {
        HStack(spacing: 4) {
            Button { toggle(item) } label: { rowLabel(item) }
                .buttonStyle(.plain)
                .accessibilityLabel(item.text)
                .accessibilityValue(item.done ? "Done" : "Not done")
                .accessibilityIdentifier("todoRow")
            Menu {
                Button("Edit", systemImage: "pencil") {
                    editText = item.text
                    editing = item
                }
                Button("Delete", systemImage: "trash", role: .destructive) { change { $0.removeAll { $0.id == item.id } } }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Color.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Actions for \(item.text)")
            .accessibilityIdentifier("todoMenu")
        }
        .padding(.leading, 14)
        .padding(.vertical, 6)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }

    private func rowLabel(_ item: TodoItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.done ? "checkmark.square.fill" : "square")
                .font(.title2)
                .foregroundStyle(item.done ? Kit.blue : Color.secondary)
            Text(item.text)
                .font(.subheadline.weight(.medium))
                .strikethrough(item.done)
                .foregroundStyle(item.done ? Color.secondary : Color.primary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var addRow: some View {
        HStack(spacing: 10) {
            TextField("Add a to-do", text: $newText)
                .submitLabel(.done)
                .onSubmit { add() }
                .accessibilityIdentifier("newTodoField")
            Button { add() } label: {
                Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Kit.blue).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(!canAdd)
            .opacity(canAdd ? 1 : 0.4)
            .accessibilityLabel("Add to-do")
            .accessibilityIdentifier("addTodo")
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func change(_ edit: (inout [TodoItem]) -> Void) {
        store.modify(r.id) { recording in
            var list = recording.todos ?? []
            edit(&list)
            recording.todos = list
        }
    }

    private func toggle(_ item: TodoItem) {
        change { list in
            guard let i = list.firstIndex(where: { $0.id == item.id }) else { return }
            list[i].done.toggle()
        }
    }

    private func saveEdit(_ item: TodoItem) {
        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        change { list in
            guard let i = list.firstIndex(where: { $0.id == item.id }) else { return }
            list[i].text = text
        }
    }

    private func add() {
        guard canAdd else { return }
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        change { $0.append(TodoItem(text: text)) }
        newText = ""
    }
}
