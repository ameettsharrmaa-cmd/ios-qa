import SwiftUI

/// One of the six large tool tiles on Home.
private struct ToolSpec: Identifiable {
    let id: String
    let label: String
    let icon: String
    let color: ToolColor
    var pro: Bool = false
}

/// Home under the search field: the seven tools and the "Last scan" card.
@MainActor
struct HomeBody: View {
    let ask: (PageRequest) -> Void
    let showDocuments: () -> Void
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    private let tools = [
        ToolSpec(id: "tool-scan", label: "Scan", icon: "viewfinder", color: ToolColor.blue),
        ToolSpec(id: "tool-import", label: "Import", icon: "photo.fill", color: ToolColor.green),
        ToolSpec(id: "tool-ocr", label: "Text (OCR)", icon: "text.viewfinder", color: ToolColor.orange),
        ToolSpec(id: "tool-qr", label: "QR code", icon: "qrcode", color: ToolColor.purple),
        ToolSpec(id: "tool-signature", label: "Sign", icon: "signature", color: ToolColor.pink, pro: true),
        ToolSpec(id: "tool-watermark", label: "Protect", icon: "lock.fill", color: ToolColor.teal, pro: true),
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
                        ToolTile(id: tool.id, label: tool.label, icon: tool.icon, color: tool.color, pro: tool.pro) {
                            open(tool.id)
                        }
                    }
                }
                compressTile
                    .padding(.top, 12)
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

    /// The seventh tool, as wide as the page: make a PDF smaller.
    private var compressTile: some View {
        Button {
            router.push(.compress)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 52, height: 52)
                    .background(ToolColor.indigo.gradient, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                    .shadow(color: ToolColor.indigo.bottom.opacity(0.30), radius: 8, y: 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compress PDF")
                        .font(Typo.tileLabel)
                        .foregroundStyle(Palette.ink)
                    Text("Make a big file smaller")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.ink2)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(ToolColor.indigo.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Compress PDF")
        .accessibilityIdentifier("tool-compress")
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
                .cardSurface(radius: 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Last scan: \(item.doc.name), \(ScanFormat.pagesText(item.pageCount))")
            .accessibilityIdentifier("lastScanCard")
        }
    }

    private func open(_ toolId: String) {
        switch toolId {
        case "tool-scan":
            ask(.camera)
        case "tool-import":
            ask(.chooseImport)
        case "tool-ocr":
            router.push(.ocr)
        case "tool-qr":
            router.push(.qr)
        case "tool-signature":
            // Premium gate: the entitlement is checked before entering the tool.
            router.push(prefs.isPremium ? .signaturePad : .paywall)
        default:
            router.push(prefs.isPremium ? .protect : .paywall)
        }
    }
}

/// A large tool tile: a 76 pt icon square, the name under it and the PRO chip for a Premium tool.
struct ToolTile: View {
    let id: String
    let label: String
    let icon: String
    let color: ToolColor
    var pro: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 62, height: 62)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: color.bottom.opacity(0.30), radius: 8, y: 5)
                Text(label)
                    .font(Typo.tileLabel)
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .padding(.top, 12)
            .padding(.bottom, 10)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .top)
            .background(color.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if pro {
                    ProChip()
                        .padding(8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pro && !LaunchSetup.allFree ? "\(label), Premium feature" : label)
        .accessibilityIdentifier(id)
    }
}
