import SwiftUI

enum CVExportFormat: String, CaseIterable, Identifiable {
    case pdf = "PDF"
    case text = "Text"
    var id: String { rawValue }
}

@MainActor
struct ExportView: View {
    let chatID: UUID
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var format: CVExportFormat = .text
    @State private var useRange = false
    @State private var from = Date()
    @State private var to = Date()
    @State private var includePhotos = true
    @State private var working = false
    @State private var loaded = false
    @State private var file: ExportFile?
    @State private var showPaywall = false
    @State private var failed = false
    @State private var messages: [CVMessage] = []
    /// What will be exported, and how many of those are real messages. Kept, so a 10-year chat is not
    /// filtered again on every redraw.
    @State private var selected: [CVMessage] = []
    @State private var selectedCount = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ExportPreview(title: store.meta(chatID)?.title ?? "", meName: store.meta(chatID)?.meName,
                                  range: CVFormat.range(selected.first?.date, selected.last?.date),
                                  messages: previewMessages, format: format)
                    formatCards
                    options
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationTitle("Export Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task { await load() }
            .onChange(of: useRange) { _, _ in refresh() }
            .onChange(of: from) { _, _ in refresh() }
            .onChange(of: to) { _, _ in refresh() }
            .alert("The export couldn't be made", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Check the free space on your iPhone and try again.")
            }
            .sheet(item: $file, onDismiss: { ChatExporter.clearTemp() }) { f in ShareSheet(items: [f.url]) }
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
    }

    private var previewMessages: [CVMessage] {
        Array(selected.lazy.filter { !$0.isSystem }.prefix(4))
    }

    private var formatCards: some View {
        HStack(spacing: 12) {
            formatCard(.pdf, icon: "doc.richtext", note: "Looks like the chat")
            formatCard(.text, icon: "doc.plaintext", note: "Can be imported again")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("formatPicker")
    }

    private func formatCard(_ f: CVExportFormat, icon: String, note: String) -> some View {
        let isOn = format == f
        let needsPro = f == .pdf && !pro.isPro
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button { format = f; Haptics.tap() } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    KitIconBox(systemName: icon, solid: isOn, size: 40)
                    Spacer(minLength: 0)
                    if needsPro { Image(systemName: "crown.fill").font(.footnote).foregroundStyle(CVTheme.accent) }
                }
                Text(f.rawValue).font(.headline).foregroundStyle(Color.primary)
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isOn ? Kit.tint : Kit.card, in: shape)
            .overlay(shape.stroke(isOn ? Kit.blue : Kit.line, lineWidth: isOn ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(needsPro ? "\(f.rawValue) (Pro)" : f.rawValue)
        .accessibilityHint(note)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("format-\(f.rawValue)")
    }

    private var options: some View {
        VStack(spacing: 12) {
            if format == .pdf {
                Toggle("Include photos", isOn: $includePhotos).accessibilityIdentifier("photosToggle")
                Divider()
            }
            Toggle("Only a date range", isOn: $useRange).accessibilityIdentifier("rangeToggle")
            if useRange {
                DatePicker("From", selection: $from, displayedComponents: .date)
                DatePicker("To", selection: $to, in: from..., displayedComponents: .date)
            }
        }
        .tint(Kit.blue)
        .kitCard(padding: 16)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Text("\(selectedCount.formatted()) messages will be exported")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("exportCount")
            Button {
                export()
            } label: {
                if working { ProgressView().tint(.white) } else {
                    Label("Export \(format.rawValue)", systemImage: "square.and.arrow.up")
                }
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .disabled(working || !loaded || selected.isEmpty)
            .accessibilityIdentifier("exportGo")
            Text("Made on your iPhone. You choose where it goes.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Kit.page)
    }

    // MARK: - Actions

    private func load() async {
        guard !loaded else { return }
        messages = await store.loadMessages(for: chatID)
        from = messages.first?.date ?? Date()
        to = messages.last?.date ?? Date()
        loaded = true
        refresh()
    }

    private func refresh() {
        guard loaded else { return }
        selected = useRange ? ChatExporter.filter(messages, from: from, to: to) : messages
        selectedCount = selected.lazy.filter { !$0.isSystem }.count
    }

    private func export() {
        guard let meta = store.meta(chatID) else { return }
        if format == .pdf && !pro.isPro { showPaywall = true; return }
        let chosen = selected
        working = true
        if format == .text {
            let data = Data(ChatExporter.text(chosen).utf8)
            file = ChatExporter.writeTemp(data, name: meta.title, ext: "txt").map(ExportFile.init(url:))
            failed = file == nil
            working = false
            return
        }
        let title = meta.title
        let me = meta.meName
        let folder = store.folder(chatID).appendingPathComponent("media")
        let photos = includePhotos
        Task {
            // Streamed straight to the file, so a whole 10-year chat never sits in memory as one PDF.
            let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                guard let url = ChatExporter.tempURL(name: title, ext: "pdf") else { return nil }
                do {
                    try ChatExporter.writePDF(chosen, title: title, meName: me, mediaFolder: folder,
                                              includePhotos: photos, to: url)
                    return url
                } catch {
                    return nil
                }
            }.value
            file = url.map(ExportFile.init(url:))
            working = false
            failed = url == nil
            if url != nil { Haptics.success() } else { Haptics.warning() }
        }
    }
}

/// A small sheet of paper with the first real messages of the export, in the chosen format.
struct ExportPreview: View {
    let title: String
    let meName: String?
    let range: String
    let messages: [CVMessage]
    let format: CVExportFormat

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if format == .pdf {
                Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(Color.black)
                Text(range).font(.system(size: 9)).foregroundStyle(Color.black.opacity(0.55)).padding(.bottom, 4)
                ForEach(messages) { m in bubble(m) }
            } else {
                ForEach(messages) { m in
                    Text(line(m)).font(.system(size: 9, design: .monospaced)).foregroundStyle(Color.black.opacity(0.8))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(16)
        .frame(width: 216, height: 210, alignment: .topLeading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 14, y: 7)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityHidden(true)
    }

    private func bubble(_ m: CVMessage) -> some View {
        let isMe = m.sender != nil && m.sender == meName
        return Text(m.preview)
            .font(.system(size: 9))
            .foregroundStyle(isMe ? Color.white : Color.black)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isMe ? Kit.blue : Color.black.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .frame(maxWidth: .infinity, alignment: isMe ? .trailing : .leading)
    }

    private func line(_ m: CVMessage) -> String {
        let date = m.date.formatted(date: .numeric, time: .shortened)
        return "[\(date)] \(m.sender ?? ""): \(m.preview)"
    }
}
