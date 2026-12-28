import SwiftUI

/// "Share or export": one list for the viewers and the Word editor, with what makes sense for the file. Drawn by
/// the app over the screen, so that the system screen behind a row can open at once.
@MainActor
struct ExportSheet: View {
    @EnvironmentObject private var app: AppModel
    let file: ExportFile

    private static let rowHeight: CGFloat = 60

    var body: some View {
        let rows: [ExportRow] = ExportRow.rows(for: file.format)
        let mail: Bool = MailSender.isSetUp || LaunchSetup.mockPicker
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .onTapGesture { app.exportFile = nil }
            VStack(spacing: 0) {
                header
                // Scrolls when the phone lies on its side.
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows) { item in
                            row(item, detail: item.detail(mailIsSetUp: mail))
                        }
                    }
                }
                .frame(maxHeight: ExportSheet.rowHeight * CGFloat(rows.count))
            }
            .padding(.bottom, 8)
            .background(RoundedRectangle(cornerRadius: 20).fill(Pal.surfaceWhite).ignoresSafeArea(edges: .bottom))
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Share or export")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Pal.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("exportSheetTitle")
                Text(file.name)
                    .font(.system(size: 12))
                    .foregroundStyle(Pal.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("exportFileName")
            }
            Spacer(minLength: 0)
            BarIcon(symbol: "xmark", label: "Close", id: "exportClose", tint: Pal.textSecondary) { app.exportFile = nil }
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 10)
    }

    private func row(_ item: ExportRow, detail: String) -> some View {
        Button { app.runExport(item, file) } label: {
            HStack(spacing: 16) {
                Image(systemName: item.symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(Pal.docxBlue)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: 16, weight: .medium)).foregroundStyle(Pal.textPrimary).lineLimit(1)
                    Text(detail).font(.system(size: 12)).foregroundStyle(Pal.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: ExportSheet.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityHint(detail)
        .accessibilityIdentifier("export-\(item.rawValue)")
    }
}

/// Shown while a file is converted for an export or for the printer.
@MainActor
struct ExportWorkingView: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            HStack(spacing: 14) {
                ProgressView().tint(Pal.docxBlue)
                Text("Preparing the file…").foregroundStyle(Pal.textPrimary).accessibilityIdentifier("exportWorking")
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 12).fill(Pal.surfaceWhite))
        }
    }
}

/// UI tests only (`-mockPicker`): says which system screen would open now, and for which file.
@MainActor
struct MockExportView: View {
    let text: String
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(spacing: 12) {
                Text(text).font(.system(size: 15)).foregroundStyle(Pal.textPrimary).accessibilityIdentifier("mockExport")
                Button(action: onClose) {
                    Text("Close").frame(minWidth: 80, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("mockExportClose")
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 12).fill(Pal.surfaceWhite))
            .padding(.horizontal, 32)
        }
    }
}
