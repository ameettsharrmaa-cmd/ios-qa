import SwiftUI
import UIKit

/// `FileDetailsDialog.kt`: name, kind, size, date and path of a file, with a button that copies the path.
/// The Android app has this dialog but never shows it; here it opens from "Details" with `-richViewers`.
struct FileDetailsDialog: View {
    let document: DocItem
    let path: String
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)
                .accessibilityHidden(true)
            card
                .padding(.horizontal, 32)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("File details")
                .font(Typo.font(24, .bold))
                .foregroundStyle(Palette.onSurface)
                .padding(.bottom, 16)
                .accessibilityIdentifier("detailsTitle")
            detail("Name", document.fileName)
            detail("Type", document.fileType.name)
            detail("Size", DocFormat.detailsSize(document.size))
            detail("Modified", DocFormat.detailsDate(document.lastModified))
            Text("Path")
                .font(Typo.font(12, .medium))
                .foregroundStyle(Palette.onSurfaceVariant)
                .padding(.top, 8)
            HStack(spacing: 0) {
                Text(path)
                    .font(Typo.labelSmall)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("detailsPath")
                BarIconButton(symbol: "doc.on.doc", label: "Copy path", id: "copyPath") {
                    UIPasteboard.general.string = path
                }
            }
            HStack {
                Spacer()
                Button("Close", action: onClose)
                    .font(Typo.labelLarge)
                    .foregroundStyle(Palette.primary)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .accessibilityIdentifier("detailsClose")
            }
            .padding(.top, 16)
        }
        .padding(24)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 28))
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(label)
                .font(Typo.font(12, .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value)
                .font(Typo.bodySmall)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
        }
        .foregroundStyle(Palette.onSurfaceVariant)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("detail-\(label)")
    }
}
