import SwiftUI

// MARK: Splash

/// Shown on launch for 1.8 seconds.
@MainActor
struct SplashView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 18)
                .fill(Color.white)
                .frame(width: 72, height: 72)
                .overlay(Image(systemName: "doc.text.fill").font(.system(size: 36)).foregroundStyle(Pal.docxBlue))
                .accessibilityLabel("Logo")
            Text("OFC")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.white)
                .padding(.top, 18)
                .accessibilityIdentifier("splashTitle")
            Text("DOCX · PDF · XLSX · PPTX")
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: 0xCDD9F7))
                .padding(.top, 6)
            ProgressView()
                .tint(Color.white)
                .scaleEffect(1.3)
                .padding(.top, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Pal.docxBlue.ignoresSafeArea())
        .task {
            try? await Task.sleep(nanoseconds: UInt64(LaunchSetup.splashSeconds * 1_000_000_000))
            if app.screen == .splash { app.finishSplash() }
        }
    }
}

// MARK: Home

/// Home: the user's documents (recently opened, saved or edited), newest first. Each row has a menu.
@MainActor
struct HomeView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var files: FilesViewModel
    @State private var filter = "All"

    private let filters: [String] = ["All", "Word", "PDF", "Excel", "Slides"]

    private var visible: [RecentFile] {
        switch filter {
        case "Word": return files.recents.filter { $0.format == .docx }
        case "PDF": return files.recents.filter { $0.format == .pdf }
        case "Excel": return files.recents.filter { $0.format == .xlsx }
        case "Slides": return files.recents.filter { $0.format == .pptx }
        default: return files.recents
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: L10n.t("home_title"), titleWeight: .medium, onBack: nil, actions: {
                BarIcon(symbol: "doc.viewfinder", label: "Scan document", id: "homeScan") { app.startScan() }
                BarIcon(symbol: "pencil", label: "Edit a Word doc", id: "homeEdit") { app.pickDocxToEdit() }
                BarIcon(symbol: "magnifyingglass", label: "Search files", id: "homeSearch") { app.openFiles() }
            })
            chips
            if visible.isEmpty {
                emptyHome
            } else {
                list
            }
            BottomNav(selected: "Home")
        }
        .background(Pal.surfaceWhite)
        .overlay(alignment: .bottomTrailing) { fab }
        .onAppear { files.refreshRecents() }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(filters, id: \.self) { name in
                    chip(name)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func chip(_ name: String) -> some View {
        let selected = name == filter
        return Button { filter = name } label: {
            Text(name)
                .font(.system(size: 13, weight: selected ? .medium : .regular))
                .foregroundStyle(selected ? Pal.docxBlueDark : Pal.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(selected ? Pal.fillBlue : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chip-\(name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var emptyHome: some View {
        VStack(spacing: 0) {
            Image(systemName: "folder")
                .font(.system(size: 56))
                .foregroundStyle(Pal.docxBlue.opacity(0.5))
            if files.recents.isEmpty {
                Text(L10n.t("home_banner_title"))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Pal.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 16)
                    .accessibilityIdentifier("homeEmptyTitle")
                Text(L10n.t("home_empty_sub"))
                    .font(.system(size: 13))
                    .foregroundStyle(Pal.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
            } else {
                Text("No \(filter) documents yet")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Pal.textPrimary)
                    .padding(.top, 16)
                    .accessibilityIdentifier("homeEmptyFilter")
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(visible) { doc in
                    HomeDocRow(doc: doc)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .padding(.bottom, 72)
        }
        .frame(maxHeight: .infinity)
    }

    private var fab: some View {
        Button { app.addSheetOpen = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .semibold))
                Text("Add file")
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 20)
            .frame(minHeight: 56)
            .background(RoundedRectangle(cornerRadius: 16).fill(Pal.docxBlue))
            .shadow(color: Color.black.opacity(0.25), radius: 4, x: 0, y: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 16)
        .padding(.bottom, 84)
        .accessibilityLabel("Add file")
        .accessibilityIdentifier("fabOpen")
    }
}

@MainActor
struct HomeDocRow: View {
    @EnvironmentObject private var app: AppModel
    let doc: RecentFile

    var body: some View {
        HStack(spacing: 12) {
            Button { app.openDocument(doc.url) } label: {
                HStack(spacing: 12) {
                    Image(systemName: Pal.icon(for: doc.format))
                        .font(.system(size: 26))
                        .foregroundStyle(Pal.color(for: doc.format))
                        .frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(doc.name).font(.system(size: 14)).foregroundStyle(Pal.textPrimary).lineLimit(1)
                        Text(FileStore.relativeTime(doc.lastOpened)).font(.system(size: 11)).foregroundStyle(Pal.textHint)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("docRow-\(doc.name)")
            menu
        }
        .padding(.leading, 12)
        .padding(.vertical, 6)
    }

    private var menu: some View {
        PopupMenuButton(name: "More", id: "docMenu-\(doc.name)", items: { menuItems }) {
            MoreLabel(tint: Pal.textHint)
        }
    }

    private var menuItems: [PopupItem] {
        var items: [PopupItem] = []
        // Open (view) is always there; Edit only for the office formats that have an editor.
        items.append(PopupItem(L10n.t("action_open"), symbol: "arrow.up.forward.square") { app.openDocument(doc.url) })
        if doc.format.isEditable {
            items.append(PopupItem(L10n.t("action_edit"), symbol: "pencil") {
                app.openInEditor(url: doc.url, name: doc.name, format: doc.format)
            })
        }
        items.append(PopupItem(L10n.t("action_share"), symbol: "square.and.arrow.up") { app.share(doc.url) })
        items.append(PopupItem(L10n.t("action_download"), symbol: "arrow.down.to.line") {
            app.filesVM.downloadCopy(doc.url, name: doc.name)
        })
        items.append(PopupItem(L10n.t("action_delete"), symbol: "trash", destructive: true) { app.filesVM.deleteRecent(doc) })
        return items
    }
}

// MARK: Tools

@MainActor
struct ToolsView: View {
    @EnvironmentObject private var app: AppModel

    private let columns: [GridItem] = [
        GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: L10n.t("tools_title"), titleWeight: .medium, onBack: { app.home() })
            Text(L10n.t("tools_subtitle"))
                .font(.system(size: 13))
                .foregroundStyle(Pal.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(SampleData.sampleTools) { tool in
                        ToolCell(tool: tool) { app.onTool(tool.label) }
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: .infinity)
            BottomNav(selected: "Tools")
        }
        .background(Pal.surfaceWhite)
    }
}

@MainActor
struct ToolCell: View {
    let tool: ToolItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Circle()
                    .fill(tool.fill)
                    .frame(width: 56, height: 56)
                    .overlay(Image(systemName: SampleData.toolSymbol(tool.icon)).font(.system(size: 22)).foregroundStyle(tool.tint))
                    .overlay(alignment: .topTrailing) { badge }
                Text(L10n.t(SampleData.toolTitleKey(tool.label)))
                    .font(.system(size: 11))
                    .foregroundStyle(Pal.textPrimary)
                    .multilineTextAlignment(.center)
            }
            .padding(4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tool-\(tool.label)")
    }

    @ViewBuilder private var badge: some View {
        if tool.isNew {
            Text("NEW")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(Pal.pdfRed))
        }
    }
}

// MARK: Settings

/// App settings: Premium, and the in-app language picker.
@MainActor
struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var locale: LocaleStore
    @EnvironmentObject private var subscription: Subscription
    @State private var managing = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: L10n.t("settings_title"), titleWeight: .medium, onBack: { app.home() })
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    premiumRow
                    Rectangle().fill(Pal.borderGray).frame(height: 1)
                    header
                    Rectangle().fill(Pal.borderGray).frame(height: 1)
                    ForEach(L10n.languages) { lang in
                        row(lang)
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: .infinity)
            BottomNav(selected: "Settings")
        }
        .background(Pal.surfaceWhite)
        .manageSubscriptionsSheet(isPresented: $managing)
    }

    /// Without a plan: the plans. With one: Apple's own page to change or cancel it.
    private var premiumRow: some View {
        Button {
            if subscription.isSubscribed { managing = true } else { app.showPaywall() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "star.fill").font(.system(size: 20)).foregroundStyle(Pal.docxBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("OFC Premium").font(.system(size: 15, weight: .medium)).foregroundStyle(Pal.textPrimary)
                    Text(L10n.t(subscription.isSubscribed ? "settings_manage_plan" : "settings_see_plans"))
                        .font(.system(size: 12))
                        .foregroundStyle(Pal.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.system(size: 14)).foregroundStyle(Pal.textSecondary)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settingsPremium")
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "globe").font(.system(size: 20)).foregroundStyle(Pal.docxBlue)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("settings_language"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Pal.textPrimary)
                    .accessibilityIdentifier("settingsLanguageTitle")
                Text(L10n.t("settings_language_sub")).font(.system(size: 12)).foregroundStyle(Pal.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
    }

    private func row(_ lang: L10n.Lang) -> some View {
        let selected = lang.tag == locale.tag
        let label: String = lang.tag.isEmpty ? L10n.t("language_system") : lang.nativeName
        return Button { locale.setLanguage(lang.tag) } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? Pal.docxBlue : Pal.textSecondary)
                    .frame(width: 44, height: 44)
                Text(label).font(.system(size: 15)).foregroundStyle(Pal.textPrimary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lang-\(lang.tag.isEmpty ? "system" : lang.tag)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
