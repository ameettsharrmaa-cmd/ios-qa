import SwiftUI

enum ExportKind: String, CaseIterable, Identifiable {
    case xlsx, csv, pdf
    var id: String { rawValue }

    var title: String {
        switch self {
        case .xlsx: return "Excel workbook"
        case .csv: return "CSV"
        case .pdf: return "PDF"
        }
    }

    var icon: String {
        switch self {
        case .xlsx: return "tablecells.fill"
        case .csv: return "text.alignleft"
        case .pdf: return "doc.richtext.fill"
        }
    }

    var isPro: Bool { self == .pdf }
}

/// The current sheet on blue, the three file types, and Share.
@MainActor
struct ExportSheet: View {
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    let title: String
    let sheetName: String
    let sheetCount: Int
    let grid: GridPreview
    /// Nil when the file couldn't be written.
    let makeFile: (ExportKind) -> URL?

    @State private var kind: ExportKind = .xlsx
    @State private var working = false
    @State private var failed = false
    @State private var file: ExportFile?
    @State private var saving: ExportFile?
    @State private var saved = false
    @State private var showPaywall = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                KitSheet {
                    KitSectionTitle("Export as")
                    ForEach(ExportKind.allCases) { option in row(option) }
                    if saved {
                        Label("Saved", systemImage: "checkmark.circle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Kit.blue)
                            .accessibilityIdentifier("exportSaved")
                    }
                    if failed {
                        Text("Couldn't create the file").font(.footnote.weight(.semibold)).foregroundStyle(.red)
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { shareBar }
        .sheet(item: $file) { file in ShareSheet(items: [file.url]) }
        .sheet(item: $saving) { file in
            SaveToPicker(files: [file.url]) { _ in
                saving = nil
                saved = true
                Haptics.success()
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    private var header: some View {
        VStack(spacing: 14) {
            Text(title).font(.headline).lineLimit(1).padding(.horizontal, 52).frame(minHeight: 44)
            MiniGrid(grid: grid, rows: 6, columns: 4, rowHeight: 22, fontSize: 11)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                .padding(.horizontal, 36)
        }
        .foregroundStyle(.white)
        .padding(.top, 14)
        .padding(.bottom, 52)
        .frame(maxWidth: .infinity)
        .background(Kit.gradient.padding(.top, -600))
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: { KitHeroIcon(systemName: "xmark") }
                .buttonStyle(.plain)
                .padding(14)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("exportClose")
        }
    }

    private func subtitle(_ option: ExportKind) -> String {
        switch option {
        case .xlsx: return sheetCount == 1 ? ".xlsx" : ".xlsx · all \(sheetCount) sheets"
        case .csv, .pdf: return ".\(option.rawValue) · \(sheetName)"
        }
    }

    private func row(_ option: ExportKind) -> some View {
        let selected = kind == option
        let locked = option.isPro && !pro.isPro
        return Button { choose(option) } label: {
            HStack(spacing: 13) {
                KitIconBox(systemName: option.icon, solid: selected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                    Text(subtitle(option)).font(.caption).foregroundStyle(Color.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if locked {
                    Image(systemName: "lock.fill").foregroundStyle(Kit.blue)
                } else {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Kit.blue : Color.secondary)
                }
            }
            .kitCard(padding: 12)
            .overlay(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous)
                .stroke(selected ? Kit.blue : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityLabel("\(option.title), \(subtitle(option))\(locked ? ", Pro" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("export-\(option.rawValue)")
    }

    private var shareBar: some View {
        HStack(spacing: 12) {
            Button { export(saving: true) } label: {
                Label("Save to\u{2026}", systemImage: "folder")
            }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("exportSaveButton")
            Button { export(saving: false) } label: {
                if working {
                    ProgressView().tint(.white)
                } else {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .accessibilityIdentifier("exportShareButton")
        }
        .disabled(working)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Kit.page)
    }

    private func choose(_ option: ExportKind) {
        failed = false
        saved = false
        if option.isPro && !pro.isPro {
            showPaywall = true
        } else {
            kind = option
        }
    }

    private func export(saving toPlace: Bool) {
        failed = false
        saved = false
        working = true
        Task { @MainActor in
            // Let the spinner appear first: a big workbook takes a moment to write.
            try? await Task.sleep(nanoseconds: 60_000_000)
            let url = makeFile(kind)
            working = false
            if let url {
                Haptics.success()
                if toPlace { saving = ExportFile(url: url) } else { file = ExportFile(url: url) }
            } else {
                failed = true
            }
        }
    }
}
