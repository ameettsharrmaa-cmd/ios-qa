import SwiftUI

/// One of the six large tool tiles on Home.
private struct ToolSpec: Identifiable {
    let id: String
    let label: String
    let icon: String
    let color: ToolColor
}

/// Home under the search field: the six tools and the "Last scan" card.
@MainActor
struct HomeBody: View {
    let ask: (PageRequest) -> Void
    let showDocuments: () -> Void
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    private let tools = [
        ToolSpec(id: "tool-import", label: "Import", icon: "photo.fill", color: ToolColor.green),
        ToolSpec(id: "tool-ocr", label: "Text (OCR)", icon: "text.viewfinder", color: ToolColor.orange),
        ToolSpec(id: "tool-qr", label: "QR code", icon: "qrcode", color: ToolColor.purple),
        ToolSpec(id: "tool-signature", label: "Sign", icon: "signature", color: ToolColor.pink),
        ToolSpec(id: "tool-watermark", label: "Protect", icon: "lock.fill", color: ToolColor.teal),
        ToolSpec(id: "tool-compress", label: "Compress", icon: "arrow.down.right.and.arrow.up.left", color: ToolColor.indigo),
    ]

    private let columns = [
        GridItem(.flexible(), spacing: 12, alignment: .top),
        GridItem(.flexible(), spacing: 12, alignment: .top),
        GridItem(.flexible(), spacing: 12, alignment: .top),
    ]

    var body: some View {
        let last = repo.lastUpdated()
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ScanHero(action: { ask(.choose) })
                    .padding(.top, 16)
                Text("Tools")
                    .font(Typo.heading)
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 16)
                    .padding(.bottom, 10)
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(tools) { tool in
                        ToolTile(id: tool.id, label: tool.label, icon: tool.icon, color: tool.color) {
                            open(tool.id)
                        }
                    }
                }
                if let last {
                    lastScan(last)
                } else {
                    VStack(spacing: 6) {
                        EmptyArt(width: 190)
                        Text("No scans yet")
                            .font(Typo.rowTitle)
                            .foregroundStyle(Palette.ink)
                        Text("Your documents will show up here.")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.ink2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 22)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("homeEmpty")
                }
            }
            .padding(.horizontal, Metrics.side)
            .padding(.bottom, Metrics.barClearance)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func lastScan(_ item: DocWithMeta) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last scan")
                    .font(Typo.heading)
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("lastScanTitle")
                Spacer(minLength: 8)
                Button(action: showDocuments) {
                    Text("All documents")
                        .font(Typo.metaStrong)
                        .foregroundStyle(Palette.blueDark)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("All documents")
                .accessibilityIdentifier("allDocuments")
            }
            .padding(.top, 10)
            Button {
                router.push(.doc(item.doc.id))
            } label: {
                HStack(spacing: 12) {
                    DocThumb(url: item.previewPath.map { repo.store.url(for: $0) }, stamp: Int64(repo.revision))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.doc.name)
                            .font(Typo.rowTitle)
                            .foregroundStyle(Palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(ScanFormat.rowMeta(pageCount: item.pageCount, createdAt: item.doc.createdAt))
                            .font(Typo.meta)
                            .foregroundStyle(Palette.ink2)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    TagChip(text: "PDF")
                }
                .padding(10)
                .frame(maxWidth: .infinity)
                .cardSurface()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Last scan: \(item.doc.name), \(ScanFormat.pagesText(item.pageCount))")
            .accessibilityIdentifier("lastScanCard")
        }
    }

    private func open(_ toolId: String) {
        switch toolId {
        case "tool-import":
            ask(.chooseImport)
        case "tool-ocr":
            router.push(.ocr)
        case "tool-qr":
            router.push(.qr)
        case "tool-compress":
            router.push(.compress)
        case "tool-signature":
            router.push(.signaturePad)
        default:
            router.push(.protect)
        }
    }
}

/// A tool tile: exactly as high as it is wide, with straight corners. Inside, in the middle: a 62 pt icon square
/// and the name on one line, so that every tile of the grid looks the same.
struct ToolTile: View {
    let id: String
    let label: String
    let icon: String
    let color: ToolColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 62, height: 62)
                    .background(color.gradient, in: Rectangle())
                    .shadow(color: color.bottom.opacity(0.30), radius: 8, y: 5)
                Text(label)
                    .font(Typo.tileLabel)
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .background(color.card, in: Rectangle())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}
