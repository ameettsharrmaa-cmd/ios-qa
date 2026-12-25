import SwiftUI
import QuickLook

/// Legacy binary .xls files are shown with Quick Look. They can't be edited or saved in that format.
@MainActor
struct LegacyPreviewView: View {
    let url: URL
    let onConvert: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                KitIconBox(systemName: "lock.fill", solid: false, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Read-only .xls file").font(.subheadline.weight(.semibold))
                    Text("The old Excel format can be viewed, not edited. Convert to XLSX starts an empty editable spreadsheet with this name; re-enter or paste the data there.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Kit.card)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("readOnlyBanner")

            QuickLookPreview(url: url)
                .accessibilityIdentifier("xlsPreview")

            Button(action: onConvert) {
                Label("Convert to XLSX", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .padding()
            .accessibilityIdentifier("convertButton")
        }
        .navigationTitle(url.deletingPathExtension().lastPathComponent)
        .blueNavigationBar()
        .background(Kit.page.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up").foregroundStyle(Color.white) }
                    .accessibilityLabel("Share")
            }
        }
    }
}

struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            controller.reloadData()
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
