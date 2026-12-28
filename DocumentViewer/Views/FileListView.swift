import SwiftUI

/// `FileListScreen.kt`: the list of documents, the start screen after login.
@MainActor
struct FileListView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var files: FileListModel
    @EnvironmentObject private var store: DocumentStore

    @State private var showImportSheet = false
    @State private var sheetTarget: DocItem?
    @State private var importRequest: ImportRequest?
    @State private var shareFile: ShareFile?
    @State private var detailsTarget: DocItem?
    @State private var shownMessage: String?
    @State private var messageNumber = 0
    /// Where the "+" button is on screen.
    @State private var addButtonFrame = CGRect.zero

    var body: some View {
        VStack(spacing: 0) {
            topBar
            searchRow
            countRow
            listArea
        }
        .overlay(alignment: .bottomTrailing) { addButton }
        .overlay(alignment: .bottom) { snackbar }
        .overlay { detailsDialog }
        .screenFrame()
        .onAppear {
            files.loadFiles()
            // A message that was set while another screen was in front.
            showMessage(files.message)
        }
        .onChange(of: files.message) { _, message in showMessage(message) }
        .sheet(isPresented: $showImportSheet) {
            ImportOptionsSheet(onChoice: { choice in handleImportChoice(choice) })
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $sheetTarget) { document in
            FileOptionsSheet(document: document, onAction: { action in handleFileAction(action, document) })
                .presentationDetents([.fraction(0.7), .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $shareFile) { file in
            ShareSheet(items: [file.url]).presentationDetents([.medium, .large])
        }
        .modifier(ImportHandlers(files: files, request: $importRequest))
    }

    // MARK: Top

    private var topBar: some View {
        TopBar(title: "Documents") {
            BarIconButton(symbol: "gearshape.fill", label: "Settings", id: "settingsButton") {
                router.push(.settings)
            }
            overflowMenu
        }
    }

    private var overflowMenu: some View {
        Menu {
            if files.isGuest {
                Button {
                    router.push(.login)
                } label: {
                    Label("Login", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } else {
                Button {
                    Task { await files.syncWithServer() }
                } label: {
                    Label("Sync with server", systemImage: "arrow.triangle.2.circlepath")
                }
                Button {
                    files.logout()
                    router.showLogin()
                } label: {
                    Label("Logout", systemImage: "rectangle.portrait.and.arrow.forward")
                }
            }
        } label: {
            NamedMenuLabel(name: "More") {
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("moreMenu")
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            searchField
            modeBadge
        }
        .padding(16)
    }

    private var searchField: some View {
        let query = Binding<String>(
            get: { files.searchQuery },
            set: { files.onSearchQueryChanged($0) }
        )
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Palette.onSurfaceVariant)
                .accessibilityHidden(true)
            TextField("Search files...", text: query)
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.onSurface)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .accessibilityIdentifier("searchField")
            if !files.searchQuery.isEmpty {
                Button {
                    files.onSearchQueryChanged("")
                } label: {
                    Text("✕")
                        .font(Typo.bodySmall)
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The button is 44 points for the finger; in the row it takes the 24 points it always had.
                .padding(-10)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("clearSearch")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Palette.surfaceVariant, in: RoundedRectangle(cornerRadius: 8))
    }

    private var modeBadge: some View {
        HStack(spacing: 4) {
            if files.isRefreshing {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: files.isGuest ? "icloud.slash.fill" : "checkmark.icloud.fill")
                    .font(.system(size: 12))
            }
            Text(files.isGuest ? "Offline" : "Synced")
                .font(Typo.labelSmall)
        }
        .foregroundStyle(files.isGuest ? Palette.onTertiaryContainer : Palette.onPrimaryContainer)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(files.isGuest ? Palette.tertiaryContainer : Palette.primaryContainer, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(files.isGuest ? "Offline" : "Synced")
        .accessibilityIdentifier("modeBadge")
    }

    private var countRow: some View {
        HStack {
            Text("\(files.files.count) files")
                .font(Typo.labelMedium)
                .foregroundStyle(Palette.onSurfaceVariant)
                .accessibilityIdentifier("fileCount")
            Spacer()
            notepadButton
            Menu {
                ForEach(SortOption.allCases, id: \.self) { option in
                    Button(option.name) { files.onSortChanged(option) }
                }
            } label: {
                NamedMenuLabel(name: "Sort: \(files.sortBy.name)") {
                    Text("Sort: \(files.sortBy.name)")
                        .font(Typo.labelSmall)
                        .foregroundStyle(Palette.onPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Palette.primary, in: Capsule())
                }
            }
            .accessibilityLabel("Sort: \(files.sortBy.name)")
            .accessibilityIdentifier("sortMenu")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var notepadButton: some View {
        Button {
            router.push(.notepad)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12, weight: .medium))
                Text("Notepad")
                    .font(Typo.labelSmall)
            }
            .foregroundStyle(Palette.onPrimaryContainer)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Palette.primaryContainer, in: Capsule())
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 44 points for the finger, 32 points in the row like the sort button.
        .padding(.vertical, -6)
        .accessibilityLabel("Notepad")
        .accessibilityIdentifier("notepadButton")
    }

    // MARK: List

    @ViewBuilder
    private var listArea: some View {
        switch files.uiState {
        case .loading:
            Spinner().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .success(let documents):
            if documents.isEmpty {
                EmptyStateView(onAdd: { showImportSheet = true })
            } else {
                documentList(documents)
            }
        case .error(let message):
            ErrorStateView(message: message, onRetry: { files.refreshFiles() })
        }
    }

    private func documentList(_ documents: [DocItem]) -> some View {
        let screenSpace: GlobalCoordinateSpace = .global
        return ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(documents) { document in
                    FileListRow(document: document)
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: screenSpace) { location in
                            // On the test iPhone a tap on the "+" button reached the row that lies under it.
                            // Such a tap belongs to the button.
                            if addButtonFrame.contains(location) {
                                showImportSheet = true
                            } else {
                                router.open(document)
                            }
                        }
                        .onLongPressGesture(minimumDuration: 0.5) { sheetTarget = document }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("fileRow-\(document.fileName)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 88)
        }
    }

    private var addButton: some View {
        Button {
            showImportSheet = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Palette.onPrimaryContainer)
                .frame(width: 56, height: 56)
                .background(Palette.primaryContainer, in: RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { addButtonFrame = proxy.frame(in: .global) }
                    .onChange(of: proxy.frame(in: .global)) { _, frame in addButtonFrame = frame }
            }
        )
        .padding(16)
        .accessibilityLabel("Import file")
        .accessibilityIdentifier("addButton")
    }

    // MARK: Messages

    @ViewBuilder
    private var snackbar: some View {
        if let shownMessage {
            SnackbarView(message: shownMessage)
                .padding(.bottom, 16)
                .transition(.opacity)
        }
    }

    /// A message stays for four seconds; a new one takes its place.
    private func showMessage(_ message: String?) {
        guard let message else { return }
        files.consumeMessage()
        messageNumber += 1
        let number = messageNumber
        shownMessage = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if messageNumber == number { shownMessage = nil }
        }
    }

    @ViewBuilder
    private var detailsDialog: some View {
        if let detailsTarget {
            FileDetailsDialog(document: detailsTarget, path: store.url(for: detailsTarget).path) {
                self.detailsTarget = nil
            }
        }
    }

    // MARK: Actions

    private func handleImportChoice(_ choice: ImportChoice) {
        showImportSheet = false
        switch choice {
        case .browseFiles, .cloudStorage:
            importRequest = .single
        case .selectMultiple:
            importRequest = .multiple
        case .fromGallery:
            importRequest = .gallery
        case .scanDocument:
            importRequest = .camera
        case .createNew:
            router.push(.createDocument)
        }
    }

    private func handleFileAction(_ action: FileAction, _ document: DocItem) {
        sheetTarget = nil
        switch action {
        case .open:
            router.open(document)
        case .edit:
            router.push(.editor(document.id))
        case .rename(let newName):
            files.renameDocument(document.id, newName: newName)
        case .share:
            let url = store.url(for: document)
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            // The menu sheet has to close before the share sheet can open.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                shareFile = ShareFile(url: url)
            }
        case .convert:
            router.push(.conversion(document.id))
        case .details:
            if LaunchSetup.richViewers {
                detailsTarget = document
            } else {
                // As on Android: "Details" opens the viewer.
                router.open(document)
            }
        case .delete:
            files.deleteDocument(document.id)
        case .dismiss:
            break
        }
    }
}

/// One row: coloured tile with the kind, the name, size and date.
struct FileListRow: View {
    let document: DocItem

    var body: some View {
        HStack(spacing: 12) {
            Text(String(document.fileType.name.prefix(3)))
                .font(Typo.labelSmall)
                .foregroundStyle(Color.white)
                .frame(width: 40, height: 40)
                .background(Palette.fileType(document.fileType), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(document.fileName)
                    .font(Typo.titleSmall)
                    .foregroundStyle(Palette.onSurface)
                    .lineLimit(1)
                Text(DocFormat.listSubtitle(document))
                    .font(Typo.labelSmall)
                    .foregroundStyle(Palette.onSurfaceVariant)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surfaceVariant, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct EmptyStateView: View {
    let onAdd: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("📁").font(Typo.displaySmall)
            Text("No files yet")
                .font(Typo.titleMedium)
                .foregroundStyle(Palette.onSurface)
                .accessibilityIdentifier("emptyTitle")
            Text("Tap + to import a document")
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.onSurfaceVariant)
            Button("Add File", action: onAdd)
                .buttonStyle(FilledButtonStyle())
                .accessibilityIdentifier("emptyAddButton")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ErrorStateView: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("⚠️").font(Typo.displaySmall)
            Text("Error")
                .font(Typo.titleMedium)
                .foregroundStyle(Palette.onSurface)
            Text(message)
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.onSurfaceVariant)
            Button("Retry", action: onRetry)
                .buttonStyle(FilledButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
