import SwiftUI

enum ImportChoice: String, CaseIterable {
    case browseFiles
    case selectMultiple
    case cloudStorage
    case fromGallery
    case scanDocument
    case createNew

    var icon: String {
        switch self {
        case .browseFiles: return "📁"
        case .selectMultiple: return "📑"
        case .cloudStorage: return "☁️"
        case .fromGallery: return "🖼️"
        case .scanDocument: return "📷"
        case .createNew: return "✏️"
        }
    }

    var title: String {
        switch self {
        case .browseFiles: return "Browse Files"
        case .selectMultiple: return "Select Multiple"
        case .cloudStorage: return "Cloud Storage"
        case .fromGallery: return "From Gallery"
        case .scanDocument: return "Scan Document"
        case .createNew: return "Create New"
        }
    }

    var subtitle: String {
        switch self {
        case .browseFiles: return "Phone, SD Card, Downloads"
        case .selectMultiple: return "Import multiple files at once"
        case .cloudStorage: return "Google Drive, OneDrive, Dropbox (via system picker)"
        case .fromGallery: return "Import images as documents"
        case .scanDocument: return "Use camera to capture a photo"
        case .createNew: return "Start a blank document"
        }
    }
}

/// `ImportOptionsBottomSheet` of `FilePicker.kt`: the six ways to add a document.
struct ImportOptionsSheet: View {
    let onChoice: (ImportChoice) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Import Document")
                    .font(Typo.titleMedium)
                    .foregroundStyle(Palette.onSurface)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("importSheetTitle")
                ForEach(ImportChoice.allCases, id: \.self) { choice in
                    row(choice)
                }
            }
            .padding(16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(Palette.surface)
    }

    private func row(_ choice: ImportChoice) -> some View {
        Button {
            onChoice(choice)
        } label: {
            HStack(spacing: 16) {
                Text(choice.icon).font(Typo.headlineSmall)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title)
                        .font(Typo.titleSmall)
                        .foregroundStyle(Palette.onSurface)
                    Text(choice.subtitle)
                        .font(Typo.bodySmall)
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surfaceVariant, in: RoundedRectangle(cornerRadius: 12))
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("import-\(choice.rawValue)")
    }
}
