import SwiftUI

/// Hero with search, three shortcuts, and the latest documents.
struct HomeView: View {
    @EnvironmentObject var library: DocumentLibrary
    @EnvironmentObject var pro: ProStore
    let searching: FocusState<Bool>.Binding
    let actions: DocActions
    let onBlank: () -> Void
    let onOpenFile: () -> Void
    let onTemplates: () -> Void
    let onSeeAll: () -> Void
    let onCrown: () -> Void

    @State private var search = ""

    private static let recentCount = 5

    private var isSearch: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                KitSheet {
                    if isSearch {
                        results
                    } else {
                        tiles
                        if !pro.isPro { usageBanner }
                        recent
                    }
                }
                .padding(.bottom, 16)
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var hero: some View {
        KitHero(eyebrow: "Docx Editor", title: "What will you write?", subtitle: "Create, edit and share Word files") {
            Button(action: onCrown) { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
                .buttonStyle(.plain)
                .accessibilityLabel(pro.isPro ? "Pro is active" : "Upgrade to Pro")
                .accessibilityIdentifier("goProButton")
        } extra: {
            DocSearchField(text: $search, focused: searching, id: "homeSearch")
        }
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            Button(action: onBlank) { KitTile(systemName: "plus", title: "Blank", subtitle: "New page") }
                .accessibilityIdentifier("blankTile")
            Button(action: onOpenFile) { KitTile(systemName: "folder", title: "Open", subtitle: "From Files") }
                .accessibilityIdentifier("openFileButton")
            Button(action: onTemplates) {
                KitTile(systemName: "square.grid.2x2", title: "Templates", subtitle: "\(DocTemplate.designCount) designs")
            }
            .accessibilityIdentifier("templatesTile")
        }
        .buttonStyle(.plain)
    }

    private var usageBanner: some View {
        let used = min(library.docs.count, DocumentLibrary.freeLimit)
        return Button(action: onCrown) {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crown.fill", solid: false, size: 40)
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(used) of \(DocumentLibrary.freeLimit) free documents used")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                    ProgressView(value: Double(used), total: Double(DocumentLibrary.freeLimit)).tint(Kit.blue)
                }
                Text("Go Pro").font(.subheadline.weight(.semibold)).foregroundStyle(Kit.blue)
            }
            .kitCard(padding: 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("proBanner")
    }

    @ViewBuilder private var recent: some View {
        if library.docs.isEmpty {
            KitEmpty(systemName: "doc.text", title: "No documents yet",
                     message: "Start a blank page or open a Word file.")
        } else {
            HStack {
                KitSectionTitle("Recent")
                Button("See all", action: onSeeAll)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Kit.blue)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("seeAllButton")
            }
            ForEach(LibrarySort.modified.apply(to: library.docs).prefix(Self.recentCount)) { doc in
                DocCard(doc: doc, actions: actions)
            }
        }
    }

    @ViewBuilder private var results: some View {
        let found = LibrarySort.modified.apply(to: library.docs, search: search)
        if found.isEmpty {
            KitEmpty(systemName: "magnifyingglass", title: "No results", message: "Nothing is named “\(search)”.")
        } else {
            LazyVStack(spacing: 14) {
                ForEach(found) { doc in DocCard(doc: doc, actions: actions) }
            }
        }
    }
}

/// Every document, with search, sort and swipe actions.
struct FilesView: View {
    @EnvironmentObject var library: DocumentLibrary
    @AppStorage("librarySort") private var sortRaw = LibrarySort.modified.rawValue
    let searching: FocusState<Bool>.Binding
    let actions: DocActions

    @State private var search = ""

    private var visible: [DocItem] {
        (LibrarySort(rawValue: sortRaw) ?? .modified).apply(to: library.docs, search: search)
    }

    private var countLine: String {
        library.docs.count == 1 ? "1 document" : "\(library.docs.count) documents"
    }

    var body: some View {
        VStack(spacing: 0) {
            KitHero(title: "Files", subtitle: countLine) {
                sortMenu
            } extra: {
                DocSearchField(text: $search, focused: searching, id: "filesSearch")
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Kit.page)
                .clipShape(TopRoundedShape())
                .padding(.top, -28)
        }
    }

    @ViewBuilder private var content: some View {
        let docs = visible
        if library.docs.isEmpty {
            ScrollView {
                KitEmpty(systemName: "folder", title: "No documents yet",
                         message: "Documents you create or open appear here.")
            }
        } else if docs.isEmpty {
            ScrollView {
                KitEmpty(systemName: "magnifyingglass", title: "No results", message: "Nothing is named “\(search)”.")
            }
            .scrollDismissesKeyboard(.immediately)
        } else {
            list(docs)
        }
    }

    private func list(_ docs: [DocItem]) -> some View {
        List {
            ForEach(docs) { doc in
                DocCard(doc: doc, detailed: true, actions: actions)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button { actions.delete(doc) } label: { Label("Delete", systemImage: "trash") }
                            .tint(.red)
                        Button { actions.rename(doc) } label: { Label("Rename", systemImage: "pencil") }
                            .tint(Kit.blue)
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 14, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $sortRaw) {
                ForEach(LibrarySort.allCases) { s in Text(s.title).tag(s.rawValue) }
            }
        } label: {
            KitHeroIcon(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort")
        .accessibilityIdentifier("sortMenu")
    }
}

/// Rounds the top corners only and leaves the bottom open, so rows still scroll behind the bottom bar.
private struct TopRoundedShape: Shape {
    func path(in rect: CGRect) -> Path {
        let tall = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 400)
        return UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).path(in: tall)
    }
}

/// White search field for the blue headers.
struct DocSearchField: View {
    @Binding var text: String
    let focused: FocusState<Bool>.Binding
    let id: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)
            TextField("Search documents", text: $text,
                      prompt: Text("Search documents").foregroundColor(Color(uiColor: .placeholderText)))
                .foregroundStyle(Color.primary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused(focused)
                .frame(minHeight: 48)
                .accessibilityIdentifier(id)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused.wrappedValue = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// One document: tap to open, "…" (or a long press) for the rest.
struct DocCard: View {
    @EnvironmentObject var library: DocumentLibrary
    let doc: DocItem
    /// Adds the first words of the document and the file size.
    var detailed = false
    let actions: DocActions
    @State private var summary: DocSummary?

    var body: some View {
        HStack(spacing: 4) {
            Button { actions.open(doc) } label: { label }
                .buttonStyle(.plain)
                .accessibilityIdentifier("docRow")
            Menu { menuItems } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(doc.name)")
            .accessibilityIdentifier("docMenu")
        }
        .kitCard(padding: 12)
        .contextMenu { menuItems }
        .task(id: doc.modified) { summary = await library.summary(for: doc) }
    }

    private var label: some View {
        HStack(spacing: 12) {
            Text("W")
                .font(.system(size: 19, weight: .heavy))
                .foregroundStyle(Kit.blue)
                .frame(width: 46, height: 46)
                .background(Kit.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(doc.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
                if detailed, let snippet = summary?.snippet, !snippet.isEmpty {
                    Text(snippet).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                }
                Text(meta).font(.caption).foregroundStyle(Color.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var menuItems: some View {
        Button { actions.rename(doc) } label: { Label("Rename", systemImage: "pencil") }
        Button { actions.duplicate(doc) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Button(role: .destructive) { actions.delete(doc) } label: { Label("Delete", systemImage: "trash") }
    }

    private var meta: String {
        var parts: [String] = []
        if let s = summary { parts.append(s.words == 1 ? "1 word" : "\(s.words) words") }
        parts.append(doc.modified.formatted(.relative(presentation: .named)))
        if detailed { parts.append(Bytes.string(doc.bytes)) }
        return parts.joined(separator: " · ")
    }
}
