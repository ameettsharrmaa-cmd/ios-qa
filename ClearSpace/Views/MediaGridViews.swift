import SwiftUI
import Photos

/// Shared selectable grid for screenshots / blurry photos / large videos.
struct AssetGridView: View {
    let title: String
    /// Observed (not copied) so deleted items disappear right away.
    @ObservedObject var vm: DashboardViewModel
    let source: KeyPath<DashboardViewModel, [PHAsset]>
    /// Smallest tile width.
    var tile: CGFloat = 104
    /// Asks iOS to delete the given assets.
    let onDelete: ([PHAsset]) async -> DeleteOutcome
    @State private var selected: Set<String> = []
    @State private var working = false
    @State private var preview: PreviewRequest?

    private var assets: [PHAsset] { vm[keyPath: source] }
    private var selectedAssets: [PHAsset] { assets.filter { selected.contains($0.localIdentifier) } }

    var body: some View {
        ScrollView {
            if assets.isEmpty {
                KitEmpty(systemName: "checkmark", title: "Nothing here", message: "No \(title.lowercased()) to review.")
                    .padding(.top, 60)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    summary
                    grid
                }
                .padding(16)
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !assets.isEmpty {
                    Button(selected.count == assets.count ? "Deselect All" : "Select All") {
                        selected = selected.count == assets.count ? [] : Set(assets.map(\.localIdentifier))
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !selected.isEmpty { deleteBar }
        }
        .sheet(item: $preview) { request in AssetPreview(request: request, selected: $selected) }
    }

    private var summary: some View {
        let bytes = assets.reduce(Int64(0)) { $0 + $1.fileSizeEstimate }
        return HStack(alignment: .firstTextBaseline) {
            Text(Plural.items(assets.count)).font(.headline)
            Spacer()
            Text(ScanText.size(bytes: bytes, count: assets.count)).font(.headline).foregroundStyle(Kit.blue)
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tile), spacing: 6)], spacing: 6) {
            ForEach(assets, id: \.localIdentifier) { asset in
                GridTile(asset: asset, points: tile * 1.3, isSelected: selected.contains(asset.localIdentifier)) {
                    toggle(asset)
                } expand: {
                    let start = assets.firstIndex(of: asset) ?? 0
                    preview = PreviewRequest(assets: assets, start: start, selectable: true)
                }
            }
        }
    }

    private var deleteBar: some View {
        let items = selectedAssets
        let bytes = items.reduce(Int64(0)) { $0 + $1.fileSizeEstimate }
        return Button(role: .destructive) {
            Task {
                working = true
                if await onDelete(items) == .deleted {
                    selected.subtract(items.map(\.localIdentifier))
                }
                working = false
            }
        } label: {
            Text("Delete \(items.count) · \(ScanText.size(bytes: bytes, count: items.count))")
        }
        .buttonStyle(DeleteButtonStyle())
        .disabled(working)
        .accessibilityIdentifier("gridDelete")
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func toggle(_ asset: PHAsset) {
        if selected.contains(asset.localIdentifier) {
            selected.remove(asset.localIdentifier)
        } else {
            selected.insert(asset.localIdentifier)
        }
    }
}

/// Square photo: tap to tick it, corner button to see it large.
private struct GridTile: View {
    let asset: PHAsset
    let points: CGFloat
    let isSelected: Bool
    let toggle: () -> Void
    let expand: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        Button(action: toggle) { photo }
            .buttonStyle(.plain)
            .accessibilityLabel(asset.spokenName)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            .accessibilityIdentifier("gridItem")
            .overlay(alignment: .bottomTrailing) { expandButton }
    }

    private var photo: some View {
        AssetFill(asset: asset, points: points)
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .bottomLeading) { facts.padding(6) }
            .clipShape(shape)
            .overlay(shape.strokeBorder(isSelected ? Kit.blue : Color.clear, lineWidth: 3))
            .overlay(alignment: .topTrailing) { tick.padding(7) }
            .contentShape(Rectangle())
    }

    @ViewBuilder private var facts: some View {
        if asset.mediaType == .video {
            VStack(alignment: .leading, spacing: 4) {
                PhotoTag(text: AssetThumb.duration(asset.duration))
                PhotoTag(text: ScanText.size(bytes: asset.fileSizeEstimate, count: 1))
            }
        } else if asset.fileSizeEstimate > 0 {
            PhotoTag(text: ByteFormat.string(asset.fileSizeEstimate))
        }
    }

    private var tick: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 23, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(Color.white, isSelected ? Kit.blue : Color.white)
            .shadow(color: .black.opacity(0.35), radius: 3)
    }

    private var expandButton: some View {
        Button(action: expand) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color.black.opacity(0.55), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View large")
        .accessibilityIdentifier("gridExpand")
    }
}
