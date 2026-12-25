import SwiftUI

/// Sheets tab: the latest sheet as a big live grid in the hero, the others as mini grids and
/// charts below it, then template grids to start from.
@MainActor
struct HomeView: View {
    @EnvironmentObject var store: WorkbookStore
    @EnvironmentObject var pro: ProStore
    let actions: SheetActions
    let onImport: () -> Void
    let onTemplates: () -> Void
    let onTemplate: (SheetTemplate) -> Void
    let onCrown: () -> Void
    let onOpenLegacy: (LegacyFile) -> Void
    let onDeleteLegacy: (LegacyFile) -> Void

    private let columns = [GridItem(.adaptive(minimum: 145), spacing: 12)]

    private var latest: WorkbookSummary? { store.workbooks.first }
    private var others: [WorkbookSummary] { Array(store.workbooks.dropFirst()) }

    private var countText: String {
        let n = store.workbooks.count
        return n == 0 ? "Numbers, formulas, charts" : "\(n) spreadsheet\(n == 1 ? "" : "s") on this iPhone"
    }

    var body: some View {
        HeroPage {
            KitHero(title: "XLS Sheets", subtitle: countText) {
                heroButtons
            } extra: {
                if let latest {
                    LatestSheetCard(summary: latest, actions: actions)
                }
            }
        } content: {
            if latest == nil && store.legacyFiles.isEmpty {
                KitEmpty(systemName: "tablecells", title: "No spreadsheets yet",
                         message: "Tap + for a blank sheet, or import .xlsx, .xls or .csv.")
            }
            if !others.isEmpty { gallery }
            templateStrip
            if !store.legacyFiles.isEmpty { legacyList }
            if !pro.isPro { meter }
        }
    }

    private var heroButtons: some View {
        HStack(spacing: 10) {
            Button(action: onImport) { KitHeroIcon(systemName: "square.and.arrow.down") }
                .accessibilityLabel("Import")
                .accessibilityIdentifier("importButton")
            Button(action: onCrown) { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
                .accessibilityLabel(pro.isPro ? "XLS Sheets Pro" : "Go Pro")
                .accessibilityIdentifier("goProButton")
        }
        .buttonStyle(.plain)
    }

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 12) {
            KitSectionTitle("More sheets")
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(others) { wb in SheetCard(summary: wb, actions: actions) }
            }
        }
        .padding(.bottom, 6)
    }

    private var templateStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                KitSectionTitle("Start from")
                Button(action: onTemplates) {
                    Text("See all")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Kit.blue)
                        .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Templates, see all")
                .accessibilityIdentifier("templatesButton")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Templates.all) { t in
                        TemplateTile(template: t, locked: !pro.isPro, rows: 4, columns: 2) { onTemplate(t) }
                            .accessibilityIdentifier("start-\(t.id)")
                            .frame(width: 150)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
        }
    }

    private var legacyList: some View {
        VStack(alignment: .leading, spacing: 10) {
            KitSectionTitle("Read-only (.xls)")
            ForEach(store.legacyFiles) { file in
                LegacyRow(file: file, open: { onOpenLegacy(file) }, delete: { onDeleteLegacy(file) })
            }
        }
        .padding(.top, 6)
    }

    private var meter: some View {
        let used = min(store.workbooks.count, WorkbookStore.freeLimit)
        return Button(action: onCrown) {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crown.fill", solid: false, size: 40)
                VStack(alignment: .leading, spacing: 7) {
                    Text("\(used) of \(WorkbookStore.freeLimit) free spreadsheets").font(.subheadline.weight(.semibold))
                    ProgressView(value: Double(used), total: Double(WorkbookStore.freeLimit)).tint(Kit.blue)
                }
                Text("Unlimited").font(.footnote.weight(.bold)).foregroundStyle(Kit.blue)
            }
            .foregroundStyle(Color.primary)
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
        .accessibilityLabel("\(used) of \(WorkbookStore.freeLimit) free spreadsheets. Get unlimited")
        .accessibilityIdentifier("usageMeter")
    }
}

extension WorkbookSummary {
    /// "2 sheets · yesterday"
    var detail: String {
        "\(sheetCount) sheet\(sheetCount == 1 ? "" : "s") · \(modified.formatted(.relative(presentation: .named)))"
    }
}

// MARK: Cards

/// Rename / Duplicate / Delete, shared by the "..." button and the long-press menu.
@MainActor
struct SheetMenuItems: View {
    let summary: WorkbookSummary
    let actions: SheetActions

    var body: some View {
        Button("Rename", systemImage: "pencil") { actions.rename(summary) }
        Button("Duplicate", systemImage: "plus.square.on.square") { actions.duplicate(summary) }
        Button("Delete", systemImage: "trash", role: .destructive) { actions.delete(summary) }
    }
}

@MainActor
struct SheetMenuButton: View {
    let summary: WorkbookSummary
    let actions: SheetActions

    var body: some View {
        Menu {
            SheetMenuItems(summary: summary, actions: actions)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Sheet options")
        .accessibilityValue(summary.name)
        .accessibilityIdentifier("sheetMenu")
    }
}

/// The most recent spreadsheet, wide enough to read.
@MainActor
struct LatestSheetCard: View {
    let summary: WorkbookSummary
    let actions: SheetActions

    var body: some View {
        Button { actions.open(summary) } label: { card }
            .buttonStyle(.plain)
            .accessibilityLabel("\(summary.name), \(summary.detail)")
            .accessibilityIdentifier("sheetCard")
            .contextMenu { SheetMenuItems(summary: summary, actions: actions) }
            .overlay(alignment: .topTrailing) {
                SheetMenuButton(summary: summary, actions: actions).padding(6)
            }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.name).font(.headline).foregroundStyle(Color.primary)
                Text(summary.detail).font(.caption).foregroundStyle(Color.secondary)
            }
            .lineLimit(1)
            .padding(.leading, 14)
            .padding(.trailing, 52)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            MiniGrid(grid: summary.grid, rows: 6, columns: 4, rowHeight: 24, fontSize: 12)
        }
        .background(Kit.card)
        .clipShape(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 6)
        .contentShape(Rectangle())
    }
}

/// Mini grid, with a chart of the sheet's own numbers underneath when it has some.
@MainActor
struct SheetCard: View {
    let summary: WorkbookSummary
    let actions: SheetActions

    private static let rowHeight: CGFloat = 18

    var body: some View {
        Button { actions.open(summary) } label: { card }
            .buttonStyle(.plain)
            .accessibilityLabel("\(summary.name), \(summary.detail)")
            .accessibilityIdentifier("sheetCard")
            .contextMenu { SheetMenuItems(summary: summary, actions: actions) }
            .overlay(alignment: .bottomTrailing) {
                SheetMenuButton(summary: summary, actions: actions).padding(.bottom, 4)
            }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(summary.detail).font(.caption).foregroundStyle(Color.secondary)
            }
            .lineLimit(1)
            .padding(.leading, 12)
            .padding(.trailing, 42)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        }
        .background(Kit.card)
        .clipShape(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
        .contentShape(Rectangle())
    }

    /// Both versions are seven rows tall so cards line up.
    @ViewBuilder private var picture: some View {
        if let chart = summary.chart {
            VStack(spacing: 0) {
                MiniGrid(grid: summary.grid, rows: 3, columns: 3, rowHeight: Self.rowHeight)
                MiniBars(values: chart.values)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .frame(height: Self.rowHeight * 3)
            }
        } else {
            MiniGrid(grid: summary.grid, rows: 6, columns: 3, rowHeight: Self.rowHeight)
        }
    }
}

/// A template drawn from its real cells. Used on the home strip and in the gallery.
@MainActor
struct TemplateTile: View {
    let template: SheetTemplate
    let locked: Bool
    let rows: Int
    let columns: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                MiniGrid(grid: template.preview, rows: rows, columns: columns, rowHeight: 18)
                HStack(spacing: 8) {
                    Image(systemName: template.icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Kit.blue)
                    Text(template.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if locked {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(Kit.blue)
                    }
                }
                .padding(.horizontal, 11)
                .frame(minHeight: 44)
            }
            .background(Kit.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 7, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locked ? "\(template.title) template, Pro" : "\(template.title) template")
        .accessibilityHint(template.subtitle)
    }
}

@MainActor
struct LegacyRow: View {
    let file: LegacyFile
    let open: () -> Void
    let delete: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                KitIconBox(systemName: "lock.doc.fill", solid: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.name).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                    Text("Read-only · \(ByteCountFormatter.string(fromByteCount: file.bytes, countStyle: .file))")
                        .font(.caption).foregroundStyle(Color.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 40)
            }
            .kitCard(padding: 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("legacyRow")
        .contextMenu { deleteItem }
        .overlay(alignment: .trailing) {
            Menu { deleteItem } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("File options")
            .accessibilityValue(file.name)
            .padding(.trailing, 4)
        }
    }

    private var deleteItem: some View {
        Button("Delete", systemImage: "trash", role: .destructive, action: delete)
    }
}
