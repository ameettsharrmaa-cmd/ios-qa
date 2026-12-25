import SwiftUI

enum ExportFormat: String, CaseIterable, Identifiable {
    case word, pdf, richText, plainText
    var id: String { rawValue }

    var title: String {
        switch self {
        case .word: return "Word"
        case .pdf: return "PDF"
        case .richText: return "Rich text"
        case .plainText: return "Plain text"
        }
    }

    var subtitle: String { self == .pdf ? "Ready to print" : ".\(ext) file" }

    var ext: String {
        switch self {
        case .word: return "docx"
        case .pdf: return "pdf"
        case .richText: return "rtf"
        case .plainText: return "txt"
        }
    }

    var icon: String {
        switch self {
        case .word: return "doc.fill"
        case .pdf: return "doc.richtext.fill"
        case .richText: return "textformat"
        case .plainText: return "text.alignleft"
        }
    }

    /// File-type colours.
    var color: Color {
        switch self {
        case .word: return Kit.blue
        case .pdf: return .red
        case .richText: return .purple
        case .plainText: return .teal
        }
    }

    var isPro: Bool { self == .pdf }
}

/// Page preview, four format tiles, Save to… and Share.
struct ExportSheet: View {
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    let title: String
    let sketch: [SketchRow]
    let makeFile: (ExportFormat) -> URL?
    /// The user saved the file in a place of their choice.
    let onSaved: (ExportFormat, URL) -> Void

    @State private var format: ExportFormat = .word
    @State private var working = false
    @State private var failed = false
    @State private var file: ExportFile?
    @State private var saving: ExportFile?
    @State private var saved = false
    @State private var showPaywall = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                KitSheet {
                    Text("Export as").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(ExportFormat.allCases) { option in tile(option) }
                    }
                    if saved {
                        Label("Saved", systemImage: "checkmark.circle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Kit.blue)
                            .accessibilityIdentifier("exportSaved")
                    }
                    if failed {
                        Text("Export failed").font(.footnote.weight(.semibold)).foregroundStyle(.red)
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { shareBar }
        .sheet(item: $file) { file in ShareSheet(items: [file.url]) }
        .sheet(item: $saving) { file in
            SaveToPicker(files: [file.url]) { places in
                saving = nil
                saved = true
                Haptics.success()
                if let place = places.first { onSaved(format, place) }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showPaywall) { PaywallView().environmentObject(pro) }
    }

    private var header: some View {
        VStack(spacing: 14) {
            Text(title).font(.headline).lineLimit(1).padding(.horizontal, 48).frame(minHeight: 44)
            PageSketch(rows: sketch)
                .frame(width: 150, height: 186)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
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

    private func tile(_ option: ExportFormat) -> some View {
        let selected = format == option
        let locked = option.isPro && !pro.isPro
        return Button { choose(option) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .top) {
                    Image(systemName: option.icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(option.color, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    Spacer(minLength: 0)
                    if locked {
                        Image(systemName: "lock.fill").foregroundStyle(Kit.blue)
                    } else if selected {
                        Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Kit.blue)
                    }
                }
                .padding(.bottom, 6)
                .accessibilityHidden(true)
                Text(option.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(option.subtitle).font(.caption).foregroundStyle(Color.secondary)
            }
            .lineLimit(1)
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Kit.tint : Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous)
                .stroke(selected ? Kit.blue : Kit.line, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityHint(locked ? "Requires Docx Editor Pro" : "")
        .accessibilityIdentifier("export-\(option.ext)")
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

    private func choose(_ option: ExportFormat) {
        failed = false
        saved = false
        if option.isPro && !pro.isPro {
            showPaywall = true
        } else {
            format = option
        }
    }

    private func export(saving toPlace: Bool) {
        failed = false
        saved = false
        working = true
        Task { @MainActor in
            // Let the spinner appear first: a long document takes a moment to lay out.
            try? await Task.sleep(nanoseconds: 60_000_000)
            let url = makeFile(format)
            working = false
            guard let url else {
                failed = true
                return
            }
            if toPlace { saving = ExportFile(url: url) } else { file = ExportFile(url: url) }
        }
    }
}
