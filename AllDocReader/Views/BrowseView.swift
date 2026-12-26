import SwiftUI

/// "My Files": search, category tiles, the recent list and the documents in the app's folder.
@MainActor
struct BrowseView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: FilesViewModel

    @State private var filter: DocFormat?
    @State private var renameTarget: DeviceFile?
    @State private var renameText = ""
    @State private var deleteTarget: DeviceFile?

    private let categories: [DocFormat] = [.pdf, .docx, .xlsx, .pptx, .txt]

    private var counts: [DocFormat: Int] {
        var out: [DocFormat: Int] = [:]
        for file in vm.recents { out[file.format, default: 0] += 1 }
        for file in vm.deviceFiles { out[file.format, default: 0] += 1 }
        return out
    }

    private var visible: [DeviceFile] {
        let list = vm.visibleFiles()
        guard let filter else { return list }
        return list.filter { $0.format == filter }
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: L10n.t("files_title"), titleWeight: .medium, onBack: { app.home() }, actions: {
                sortMenu
                BarIcon(symbol: "arrow.clockwise", label: "Rescan", id: "filesRescan") {
                    vm.refreshRecents()
                    vm.scan()
                }
            })
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    OutlinedField(placeholder: L10n.t("files_search_hint"), text: $vm.query, symbol: "magnifyingglass", id: "filesSearch")
                        .overlay(alignment: .trailing) { clearButton }
                        .padding(.bottom, 8)
                    dashboard
                    recentSection
                    deviceSection
                }
                .padding(12)
            }
            .scrollDismissesKeyboard(.immediately)
            .frame(maxHeight: .infinity)
            BottomNav(selected: "Files")
        }
        .background(Pal.surfaceWhite)
        .onAppear {
            // The folder is read again on every visit, so new files show without "Rescan".
            vm.refreshRecents()
            vm.scan()
        }
        .alert(L10n.t("action_rename"), isPresented: renameShown) {
            TextField(L10n.t("action_rename"), text: $renameText)
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("renameField")
            Button(L10n.t("action_rename")) {
                if let target = renameTarget { vm.rename(target.url, to: renameText.trimmingCharacters(in: .whitespaces)) }
                renameTarget = nil
            }
            Button(L10n.t("action_cancel"), role: .cancel) { renameTarget = nil }
        }
        .alert("Delete file?", isPresented: deleteShown) {
            Button(L10n.t("action_delete"), role: .destructive) {
                if let target = deleteTarget { vm.delete(target.url) }
                deleteTarget = nil
            }
            Button(L10n.t("action_cancel"), role: .cancel) { deleteTarget = nil }
        } message: {
            Text("\"\(deleteTarget?.name ?? "")\" will be deleted.")
        }
    }

    private var renameShown: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var deleteShown: Binding<Bool> {
        Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })
    }

    @ViewBuilder private var clearButton: some View {
        if !vm.query.isEmpty {
            Button { vm.query = "" } label: {
                Image(systemName: "xmark").foregroundStyle(Pal.textSecondary).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear")
            .accessibilityIdentifier("filesSearchClear")
        }
    }

    private var sortMenu: some View {
        Menu {
            sortItem("Name", .name)
            sortItem("Date", .date)
            sortItem("Size", .size)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.white)
                .frame(width: 44, height: 48)
                .contentShape(Rectangle())
                .accessibilityLabel("Sort")
        }
        .accessibilityIdentifier("filesSort")
    }

    private func sortItem(_ label: String, _ value: SortBy) -> some View {
        Button { vm.sort = value } label: {
            if vm.sort == value {
                Label(label, systemImage: "checkmark")
            } else {
                Text(label)
            }
        }
    }

    private var dashboard: some View {
        HStack(spacing: 8) {
            ForEach(categories, id: \.self) { format in
                categoryTile(format)
            }
        }
        .padding(.vertical, 8)
    }

    private static func categoryKey(_ format: DocFormat) -> String {
        switch format {
        case .pdf: return "cat_pdf"
        case .docx: return "cat_word"
        case .xlsx: return "cat_excel"
        case .pptx: return "cat_slides"
        case .txt, .unknown: return "cat_text"
        }
    }

    private func categoryTile(_ format: DocFormat) -> some View {
        let color = Pal.color(for: format)
        let selected = filter == format
        let label = L10n.t(BrowseView.categoryKey(format))
        return Button { filter = selected ? nil : format } label: {
            VStack(spacing: 4) {
                Image(systemName: Pal.icon(for: format)).font(.system(size: 18)).foregroundStyle(color)
                Text("\(counts[format] ?? 0)").font(.system(size: 14, weight: .bold)).foregroundStyle(Pal.textPrimary)
                Text(label).font(.system(size: 9)).foregroundStyle(Pal.textSecondary).lineLimit(1)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? color.opacity(0.15) : Pal.surfaceGray))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(counts[format] ?? 0)")
        .accessibilityIdentifier("category-\(format.rawValue)")
        .accessibilityAddTraits(.isButton)
    }

    private func sectionHeader(_ text: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Pal.textSecondary)
            Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(Pal.textSecondary)
        }
        .padding(.vertical, 8)
    }

    private func emptyHint(_ text: String, id: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Pal.textHint)
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .accessibilityIdentifier(id)
    }

    @ViewBuilder private var recentSection: some View {
        sectionHeader(L10n.t("files_recent"), symbol: "clock.arrow.circlepath")
        if vm.recents.isEmpty { emptyHint(L10n.t("files_recent_empty"), id: "recentEmpty") }
        ForEach(vm.recents) { recent in
            recentRow(recent)
        }
    }

    private func recentRow(_ recent: RecentFile) -> some View {
        HStack(spacing: 0) {
            Button { app.openDocument(recent.url) } label: {
                FileRowLabel(format: recent.format, name: recent.name, subtitle: FileStore.relativeTime(recent.lastOpened))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("recentRow-\(recent.name)")
            Button { vm.removeRecent(recent) } label: {
                Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(Pal.textHint).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove")
            .accessibilityIdentifier("recentRemove-\(recent.name)")
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var deviceSection: some View {
        sectionHeader(L10n.t("files_on_device"), symbol: "iphone")
            .padding(.top, 12)
        if vm.deviceFiles.isEmpty && vm.scanned {
            permissionCard
        } else if vm.scanning {
            HStack(spacing: 10) {
                ProgressView().tint(Pal.docxBlue)
                Text("Scanning…").font(.system(size: 13)).foregroundStyle(Pal.textSecondary)
            }
            .padding(16)
        } else if vm.scanned && visible.isEmpty {
            emptyHint(vm.query.trimmingCharacters(in: .whitespaces).isEmpty ? L10n.t("files_none") : "No files match “\(vm.query)”",
                      id: "deviceEmpty")
        }
        ForEach(visible) { file in
            deviceRow(file)
        }
    }

    /// On Android this card asks for the storage permission. Here it opens the Files picker.
    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.t("files_find_title")).font(.system(size: 14, weight: .medium)).foregroundStyle(Pal.docxBlueDark)
            Text(L10n.t("files_find_sub")).font(.system(size: 12)).foregroundStyle(Pal.textSecondary).padding(.top, 4)
            Button { app.pickFilesToImport() } label: {
                Text(L10n.t("action_allow_access"))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Pal.docxBlue))
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
            .accessibilityIdentifier("allowAccess")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Pal.fillBlue))
        .padding(.vertical, 8)
    }

    private func deviceRow(_ file: DeviceFile) -> some View {
        let subtitle = "\(FileStore.humanSize(file.size)) · \(FileStore.relativeTime(file.modified))"
        return HStack(spacing: 0) {
            Button { app.openDocument(file.url) } label: {
                FileRowLabel(format: file.format, name: file.name, subtitle: subtitle)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("deviceRow-\(file.name)")
            deviceMenu(file)
        }
        .padding(.vertical, 4)
    }

    private func deviceMenu(_ file: DeviceFile) -> some View {
        // Edit and Convert to PDF only for the office formats that can be edited and converted.
        let editable = file.format.isEditable
        return Menu {
            Button { app.openDocument(file.url) } label: { Label(L10n.t("action_open"), systemImage: "arrow.up.forward.square") }
            if editable {
                Button { app.openInEditor(url: file.url, name: file.name, format: file.format) } label: {
                    Label(L10n.t("action_edit"), systemImage: "pencil")
                }
                Button {
                    app.convert(url: file.url, name: file.name, target: .pdf, label: AppModel.convertLabel(for: file.format))
                } label: {
                    Label(L10n.t("action_convert_pdf"), systemImage: "doc.richtext")
                }
            }
            Button { app.share(file.url) } label: { Label(L10n.t("action_share"), systemImage: "square.and.arrow.up") }
            Button {
                renameText = file.name
                renameTarget = file
            } label: {
                Label(L10n.t("action_rename"), systemImage: "pencil.line")
            }
            Button(role: .destructive) { deleteTarget = file } label: { Label(L10n.t("action_delete"), systemImage: "trash") }
        } label: {
            MoreLabel(tint: Pal.textHint)
        }
        .accessibilityIdentifier("deviceMenu-\(file.name)")
    }
}

/// Icon, name and one line of detail of a file row.
@MainActor
struct FileRowLabel: View {
    let format: DocFormat
    let name: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: Pal.icon(for: format))
                .font(.system(size: 24))
                .foregroundStyle(Pal.color(for: format))
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14)).foregroundStyle(Pal.textPrimary).lineLimit(1)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(Pal.textHint).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .contentShape(Rectangle())
    }
}
