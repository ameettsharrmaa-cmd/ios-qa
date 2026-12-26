import SwiftUI

enum CreateChoice: String, CaseIterable {
    case voice, written, dictate, dump

    var title: String {
        switch self {
        case .voice: return "Record voice"
        case .written: return "Write text"
        case .dictate: return "Dictate"
        case .dump: return "Dump"
        }
    }

    var subtitle: String {
        switch self {
        case .voice: return "Speak an affirmation aloud"
        case .written: return "Type an affirmation or goal"
        case .dictate: return "Speak and turn it into text"
        case .dump: return "Empty your mind, freely"
        }
    }

    var symbol: String {
        switch self {
        case .voice: return "mic.fill"
        case .written: return "pencil"
        case .dictate: return "mic"
        case .dump: return "book"
        }
    }

    var route: Route {
        switch self {
        case .voice: return .record
        case .written: return .write(kind: .written, existingID: nil, initialText: nil)
        case .dictate: return .dictate
        case .dump: return .write(kind: .dump, existingID: nil, initialText: nil)
        }
    }
}

@MainActor
struct HomeView: View {
    @EnvironmentObject private var store: EntryStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    @EnvironmentObject private var pro: ProStore
    /// nil means "All".
    @Binding var filter: EntryType?
    @State private var showCreate = false
    @State private var pending: CreateChoice?

    private var shown: [Entry] { store.entries(of: filter) }

    var body: some View {
        VStack(spacing: 0) {
            header
            filterChips
            if shown.isEmpty {
                EmptyStateView(filter: filter)
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
        .overlay(alignment: .bottomTrailing) { addButton }
        .sheet(isPresented: $showCreate, onDismiss: openPending) {
            CreateSheet(locked: { isLocked($0) }) { choice in
                pending = choice
                showCreate = false
            }
            .presentationDetents([.height(340)])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color.white)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Manifest Aloud")
                .font(Typo.font(20, .semibold))
            Text("Create your own affirmation — manifest faster")
                .font(Typo.font(12))
        }
        .foregroundStyle(Palette.ink)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("homeHeader")
        .frame(maxWidth: .infinity)
        .frame(height: 56)
        .background(Color.white)
        .overlay(alignment: .trailing) {
            if !pro.isPro {
                IconButton(symbol: "crown", label: "Manifest Aloud Pro", id: "proButton", size: 20, color: Palette.primary) {
                    router.showPaywall = true
                }
                .padding(.trailing, 4)
            }
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", nil)
                chip("Voice", .voice)
                chip("Written", .written)
                chip("Dump", .dump)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func chip(_ label: String, _ value: EntryType?) -> some View {
        let selected = filter == value
        return Button {
            filter = value
        } label: {
            Text(label)
                .font(Typo.label)
                .foregroundStyle(Palette.onSurface)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(selected ? Palette.primaryContainer : Color.white, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Palette.outlineVariant, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("filter-\(label)")
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                    EntryRow(
                        entry: entry,
                        highlighted: router.flashTop && index == 0,
                        onTap: { open(entry) },
                        onEdit: entry.isEditableText ? { edit(entry) } : nil,
                        onDelete: { askDelete(entry) }
                    )
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 96)
        }
    }

    private var addButton: some View {
        Button {
            showCreate = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Palette.onPrimaryContainer)
                .frame(width: 56, height: 56)
                .background(Palette.primaryContainer, in: RoundedRectangle(cornerRadius: 18))
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
        .padding(16)
        .accessibilityLabel("Create")
        .accessibilityIdentifier("addButton")
    }

    // MARK: Actions

    /// Runs once the sheet has closed, so the push is not lost under it.
    private func openPending() {
        guard let choice = pending else { return }
        pending = nil
        if isLocked(choice) {
            router.showPaywall = true
        } else {
            router.push(choice.route)
        }
    }

    /// Dictate is a Pro feature. Recording is free up to a few voice entries.
    private func isLocked(_ choice: CreateChoice) -> Bool {
        switch choice {
        case .dictate: return !pro.isPro
        case .voice: return !ProStore.canRecord(isPro: pro.isPro, voiceCount: store.entries(of: .voice).count)
        case .written, .dump: return false
        }
    }

    private func open(_ entry: Entry) {
        router.push(entry.isVoice ? .voiceDetail(entry.id) : .writtenDetail(entry.id))
    }

    private func edit(_ entry: Entry) {
        router.push(.write(kind: entry.type, existingID: entry.id, initialText: nil))
    }

    private func askDelete(_ entry: Entry) {
        overlays.confirmDelete(entry) {
            if store.delete(entry) {
                overlays.showSnack("Deleted \"\(entry.name)\"")
            } else {
                overlays.showSnack("Could not delete \"\(entry.name)\"")
            }
        }
    }
}

/// One row of the Home list: the entry, its date, and Edit (text entries) and Delete.
struct EntryRow: View {
    let entry: Entry
    let highlighted: Bool
    let onTap: () -> Void
    let onEdit: (() -> Void)?
    let onDelete: () -> Void

    private var symbol: String {
        switch entry.type {
        case .voice: return "play.fill"
        case .written: return "text.alignleft"
        case .dump: return "book"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onTap) {
                HStack(spacing: 16) {
                    IconAvatar(symbol: symbol)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                            .font(Typo.titleMedium)
                            .foregroundStyle(Palette.onSurface)
                            .lineLimit(1)
                        Text(entry.subtitle)
                            .font(Typo.bodyMedium)
                            .foregroundStyle(Palette.onSurfaceVariant)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 20)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(entry.name), \(entry.subtitle)")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("entryRow")
            if let onEdit {
                IconButton(symbol: "pencil", label: "Edit", id: "entryEdit", size: 18, frame: 40, action: onEdit)
            }
            IconButton(symbol: "trash", label: "Delete", id: "entryDelete", size: 18, frame: 40, action: onDelete)
                .padding(.trailing, 12)
        }
        .background(highlighted ? Palette.primaryContainer.opacity(0.6) : Color.clear, in: RoundedRectangle(cornerRadius: 16))
        .animation(.easeInOut(duration: 0.4), value: highlighted)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }
}

struct EmptyStateView: View {
    let filter: EntryType?

    private var symbol: String {
        switch filter {
        case .none: return "figure.mind.and.body"
        case .some(.voice): return "mic"
        case .some(.written): return "text.alignleft"
        case .some(.dump): return "book"
        }
    }

    private var title: String {
        switch filter {
        case .none: return "A quiet space for your affirmations"
        case .some(.voice): return "No voice notes yet"
        case .some(.written): return "Nothing written yet"
        case .some(.dump): return "A blank page"
        }
    }

    private var hint: String {
        switch filter {
        case .none: return "Tap + to record or write your first affirmation."
        case .some(.voice): return "Tap + to record an affirmation in your own voice."
        case .some(.written): return "Tap + to write an affirmation to return to."
        case .some(.dump): return "Write whatever's on your mind."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 56))
                .foregroundStyle(Palette.primary.opacity(0.7))
                .accessibilityHidden(true)
            Text(title)
                .font(Typo.titleMedium)
                .foregroundStyle(Palette.onSurface)
                .multilineTextAlignment(.center)
                .padding(.top, 20)
                .accessibilityIdentifier("emptyTitle")
            Text(hint)
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
                .accessibilityIdentifier("emptyHint")
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Bottom sheet with the four ways to create an entry.
struct CreateSheet: View {
    let locked: (CreateChoice) -> Bool
    let onChoose: (CreateChoice) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(CreateChoice.allCases, id: \.self) { choice in
                Button {
                    onChoose(choice)
                } label: {
                    HStack(spacing: 16) {
                        IconAvatar(symbol: choice.symbol)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(choice.title)
                                    .font(Typo.bodyLarge)
                                    .foregroundStyle(Palette.onSurface)
                                if locked(choice) { ProTag() }
                            }
                            Text(choice.subtitle)
                                .font(Typo.bodyMedium)
                                .foregroundStyle(Palette.onSurfaceVariant)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 72)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("create-\(choice.rawValue)")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
