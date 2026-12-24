import SwiftUI

@MainActor
struct HistoryView: View {
    @EnvironmentObject var store: ChatStore
    @State private var query = ""
    @State private var renaming: ChatThread?
    @State private var newTitle = ""
    @State private var deleting: ChatThread?

    init() {}

    private var results: [ChatThread] { ChatStore.filter(store.threads, query: query) }

    var body: some View {
        List {
            if store.threads.isEmpty {
                KitEmpty(systemName: "bubble.left.and.bubble.right", title: "No chats yet",
                         message: "Your conversations are saved privately on this iPhone.")
                    .kitClearRow()
            } else if results.isEmpty {
                KitEmpty(systemName: "magnifyingglass", title: "No results", message: "No chat contains “\(query)”.")
                    .kitClearRow()
            }
            ForEach(results) { thread in
                NavigationLink(value: AppRoute.chat(thread.id)) {
                    ThreadRow(thread: thread)
                }
                .accessibilityIdentifier("threadRow")
                .listRowInsets(EdgeInsets(top: 18, leading: 30, bottom: 18, trailing: 30))
                .listRowBackground(rowCard)
                .listRowSeparator(.hidden)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button { deleting = thread } label: { Label("Delete", systemImage: "trash") }
                        .tint(.red)
                    Button { startRename(thread) } label: { Label("Rename", systemImage: "pencil") }
                        .tint(Kit.blue)
                }
                .contextMenu {
                    Button("Rename", systemImage: "pencil") { startRename(thread) }
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = thread }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Kit.page.ignoresSafeArea())
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search chats")
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Rename Chat", isPresented: renameShown) {
            TextField("Title", text: $newTitle)
                .accessibilityIdentifier("renameField")
            Button("Save") {
                if let thread = renaming { store.rename(thread.id, to: newTitle) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Delete this chat?", isPresented: deleteShown, titleVisibility: .visible) {
            Button("Delete Chat", role: .destructive) {
                if let thread = deleting { store.delete(thread.id) }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("This chat will be removed from this iPhone. This can't be undone.")
        }
    }

    private var rowCard: some View {
        RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous)
            .fill(Kit.card)
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
    }

    private var renameShown: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var deleteShown: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private func startRename(_ thread: ChatThread) {
        newTitle = thread.displayTitle
        renaming = thread
    }
}
