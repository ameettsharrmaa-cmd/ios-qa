import SwiftUI

/// Recording cards with their menu actions. Used by Home, a folder and Search.
struct RecordingList: View {
    let recordings: [Recording]
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var audio: AudioEngine
    @State private var renaming: Recording?
    @State private var newTitle = ""
    @State private var moving: Recording?
    @State private var deleting: Recording?
    @State private var share: ShareItems?

    var body: some View {
        LazyVStack(spacing: 12) {
            ForEach(recordings) { r in
                RecordingCard(r: r) { menu(r) }
            }
        }
        .sheet(item: $moving) { MoveSheet(recordingID: $0.id) }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { r in
            TextField("Title", text: $newTitle)
            Button("Save") { rename(r) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this recording?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { r in
            Button("Delete", role: .destructive) { delete(r) }
            Button("Cancel", role: .cancel) {}
        } message: { r in
            Text("\(r.title): the audio, text and to-dos can't be brought back.")
        }
    }

    @ViewBuilder
    private func menu(_ r: Recording) -> some View {
        Button("Rename", systemImage: "pencil") {
            newTitle = r.title
            renaming = r
        }
        Button("Move to folder", systemImage: "folder") { moving = r }
        Button("Share audio", systemImage: "square.and.arrow.up") { share = ShareItems(items: [store.url(for: r)]) }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = r }
    }

    private func rename(_ r: Recording) {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { store.modify(r.id) { $0.title = title } }
    }

    private func delete(_ r: Recording) {
        if audio.playingID == r.id { audio.stopPlayback() }
        store.delete(r)
    }
}

struct RecordingCard<MenuItems: View>: View {
    let r: Recording
    @ViewBuilder let menu: () -> MenuItems
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var audio: AudioEngine

    private var active: Bool { audio.playingID == r.id }
    private var playing: Bool { active && audio.isPlaying }
    private var progress: Double {
        guard active, audio.playDuration > 0 else { return 0 }
        return audio.playTime / audio.playDuration
    }

    var body: some View {
        HStack(spacing: 12) {
            playButton
            NavigationLink(value: Route.recording(r.id)) { info }
                .buttonStyle(.plain)
                .accessibilityIdentifier("recordingRow")
            Menu { menu() } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 36, height: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Actions for \(r.title)")
            .accessibilityIdentifier("cardMenu")
        }
        .padding(.vertical, 14)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }

    private var playButton: some View {
        Button { audio.play(r.id, url: store.url(for: r)) } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Kit.gradient, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "Pause \(r.title)" : "Play \(r.title)")
        .accessibilityIdentifier("cardPlay")
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(r.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
            Text(Format.details(r)).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
            KitWaveform(levels: Format.bars(r.levels ?? [], count: 32), progress: progress, color: Kit.blue)
                .frame(height: 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
