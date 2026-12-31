import PhotosUI
import SwiftUI
import UIKit

/// "Add file": the ways to bring a document in or to start a new one. It is drawn over Home by the app itself,
/// like the menus and dialogs: the Files picker or the photo library can then open at once, without waiting
/// for a system sheet to go away.
@MainActor
struct AddFileSheet: View {
    @EnvironmentObject private var app: AppModel

    private static let rowHeight: CGFloat = 60

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .onTapGesture { app.addSheetOpen = false }
            VStack(spacing: 0) {
                header
                // Scrolls when the phone lies on its side.
                ScrollView {
                    VStack(spacing: 0) {
                        rows
                    }
                }
                .frame(maxHeight: AddFileSheet.rowHeight * 6)
            }
            .padding(.bottom, 8)
            .background(RoundedRectangle(cornerRadius: 20).fill(Pal.surfaceWhite).ignoresSafeArea(edges: .bottom))
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Add file")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Pal.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("addSheetTitle")
            Spacer(minLength: 0)
            BarIcon(symbol: "xmark", label: "Close", id: "addSheetClose", tint: Pal.textSecondary) { app.addSheetOpen = false }
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 8)
    }

    @ViewBuilder private var rows: some View {
        row("Browse Files", detail: "Open a document from your iPhone or iCloud Drive", symbol: "folder.fill",
            tint: Pal.docxBlue, id: "addBrowse") { app.pickFileToOpen() }
        row("From Gallery", detail: "Turn photos into a PDF", symbol: "photo.on.rectangle",
            tint: Pal.xlsxGreen, id: "addGallery") { app.pickFromGallery() }
        row("Scan with camera", detail: "Scan paper pages to PDF or Word", symbol: "doc.viewfinder",
            tint: Pal.docxBlue, id: "addScan") { app.startScan() }
        row("New Word", detail: "Start a blank document", symbol: Pal.icon(for: .docx),
            tint: Pal.color(for: .docx), id: "addNewWord") { app.newDocument(.word) }
        row("New Excel", detail: "Start a blank spreadsheet", symbol: Pal.icon(for: .xlsx),
            tint: Pal.color(for: .xlsx), id: "addNewExcel") { app.newDocument(.excel) }
        row("New Slides", detail: "Start a blank presentation", symbol: Pal.icon(for: .pptx),
            tint: Pal.color(for: .pptx), id: "addNewSlides") { app.deckTemplatesOpen = true }
    }

    private func row(_ title: String, detail: String, symbol: String, tint: Color, id: String,
                     action: @escaping () -> Void) -> some View {
        Button {
            app.addSheetOpen = false
            action()
        } label: {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(tint)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(Pal.textPrimary).lineLimit(1)
                    Text(detail).font(.system(size: 12)).foregroundStyle(Pal.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: AddFileSheet.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityIdentifier(id)
    }
}

/// The photo library behind "From Gallery". It belongs to the root view, because the sheet is gone by then.
@MainActor
struct GalleryPicker: ViewModifier {
    @EnvironmentObject private var app: AppModel
    @State private var items: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $app.showGalleryPicker, selection: $items, maxSelectionCount: 20, matching: .images)
            .onChange(of: items) { _, picked in load(picked) }
    }

    private func load(_ picked: [PhotosPickerItem]) {
        guard !picked.isEmpty else { return }
        items = []
        app.showToast("Adding pictures…")
        Task {
            var files: [URL] = []
            for item in picked {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
                   let file = ScanEngine.saveJPEG(image, prefix: "gallery") {
                    files.append(file)
                }
            }
            // The user has gone on to something else in the meantime: leave that screen alone.
            if app.screen != .home { return }
            if files.isEmpty {
                app.showToast("This picture could not be opened")
            } else {
                app.openGalleryPictures(files)
            }
        }
    }
}
