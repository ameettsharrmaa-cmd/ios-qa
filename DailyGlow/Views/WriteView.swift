import SwiftUI
import PhotosUI

/// Writing screen for today's entry.
struct WriteView: View {
    @ObservedObject var draft: TodayDraft
    let done: () -> Void
    @EnvironmentObject var store: JournalStore
    @EnvironmentObject var pro: ProStore
    @State private var showPaywall = false
    @State private var picked: PhotosPickerItem?
    @State private var loadingPhoto = false
    @State private var photoFailed = false
    @FocusState private var focused: Int?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                promptBanner
                gratitudeCard
                moodCard
                noteCard
                photoCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Kit.page.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { saveBar }
        .navigationTitle(draft.entry.day.formatted(.dateTime.weekday(.wide).month().day()))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .onChange(of: picked) { _, item in attachPhoto(item) }
        .alert("The photo couldn't be added", isPresented: $photoFailed) {
            Button("OK", role: .cancel) {}
        } message: { Text("Check your connection and your free storage, then choose it again.") }
    }

    private var promptBanner: some View {
        Text(draft.entry.prompt)
            .font(.title3.bold())
            .foregroundStyle(Sky.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 58)
            .background { SkyScene(ground: 60) }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityIdentifier("writePrompt")
    }

    private var gratitudeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("I'm grateful for…").font(.headline).padding(.bottom, 2)
            ForEach(0..<3, id: \.self) { i in
                HStack(spacing: 12) {
                    NumberDot(number: i + 1)
                    TextField(placeholder(i), text: $draft.entry.gratitudes[i], axis: .vertical)
                        .focused($focused, equals: i)
                        .submitLabel(.next)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("gratitude\(i + 1)")
                }
                if i < 2 { Divider().padding(.leading, 40) }
            }
        }
        .kitCard(padding: 16)
    }

    private func placeholder(_ i: Int) -> String {
        ["Something that made me smile", "Someone I appreciate", "A small comfort today"][i]
    }

    private var moodCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How are you feeling?").font(.headline)
            HStack(spacing: 4) {
                ForEach(Mood.allCases) { mood in moodButton(mood) }
            }
        }
        .kitCard(padding: 16)
    }

    private func moodButton(_ mood: Mood) -> some View {
        let selected = draft.entry.mood == mood
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            draft.entry.mood = selected ? nil : mood
        } label: {
            VStack(spacing: 4) {
                Text(mood.emoji).font(.system(size: 30))
                Text(mood.label).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(selected ? mood.tint.opacity(0.22) : Color.clear, in: shape)
            .overlay(shape.stroke(selected ? mood.tint : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mood.label)
        .accessibilityIdentifier("mood-\(mood.label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Anything else on your mind?").font(.headline)
            TextField("Write freely…", text: $draft.entry.note, axis: .vertical)
                .lineLimit(3...8)
                .accessibilityIdentifier("noteField")
        }
        .kitCard(padding: 16)
    }

    private var photoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let file = draft.entry.photoFile {
                JournalPhoto(url: store.photoURL(file), maxSide: 1000)
                    .frame(height: 190)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if pro.isPro {
                PhotosPicker(selection: $picked, matching: .images) { photoLabel }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("addPhoto")
            } else {
                Button { showPaywall = true } label: { photoLabel }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("addPhotoLocked")
            }
        }
        .kitCard()
    }

    private var photoLabel: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: "photo", solid: false)
            Text(draft.entry.photoFile == nil ? "Add a photo" : "Change photo")
                .font(.headline).foregroundStyle(Color.primary)
            Spacer(minLength: 0)
            if loadingPhoto { ProgressView() }
            if !pro.isPro {
                Text("PRO").font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Kit.blue, in: Capsule())
            }
        }
        .contentShape(Rectangle())
    }

    private var saveBar: some View {
        Button {
            focused = nil
            if draft.save(to: store) { done() }
        } label: {
            Label("Save today's entry", systemImage: "checkmark")
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .disabled(!draft.canSave || loadingPhoto)
        .accessibilityIdentifier("saveEntryButton")
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Kit.page)
    }

    private func attachPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        let page = draft.entry.id
        loadingPhoto = true
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            // Not onto another day's page, if that was opened meanwhile.
            if draft.entry.id == page {
                if let data, let file = store.savePhoto(data) { draft.setPhoto(file, in: store) } else { photoFailed = true }
            }
            loadingPhoto = false
            picked = nil
        }
    }
}
