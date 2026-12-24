import SwiftUI
import Photos

struct SimilarPhotosView: View {
    /// Observed (not copied) so the list updates as soon as a group is deleted.
    @ObservedObject var vm: DashboardViewModel
    /// Asks iOS to delete everything but the best photo of the group.
    let onClean: (SimilarGroup) async -> DeleteOutcome
    /// Keeps the best photo in every group and deletes the rest in one go.
    let onCleanAll: () async -> DeleteOutcome
    @State private var working = false
    @State private var preview: PreviewRequest?

    private var groups: [SimilarGroup] { vm.similarGroups }
    private var totalBytes: Int64 { groups.reduce(0) { $0 + $1.reclaimableBytes } }

    var body: some View {
        ScrollView {
            if groups.isEmpty {
                KitEmpty(systemName: "checkmark", title: "No similar photos", message: "Your library looks tidy.")
                    .padding(.top, 60)
            } else {
                LazyVStack(spacing: 14) {
                    ForEach(groups) { group in
                        SimilarGroupCard(group: group, working: working) { index in
                            open(group, at: index)
                        } clean: {
                            Task { working = true; _ = await onClean(group); working = false }
                        }
                    }
                }
                .padding(16)
            }
        }
        .accessibilityIdentifier("similarList")
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Similar Photos")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if working { ProgressView().controlSize(.large) } }
        .safeAreaInset(edge: .bottom) {
            if groups.count > 1 { cleanAllBar }
        }
        .sheet(item: $preview) { request in AssetPreview(request: request, selected: .constant([])) }
    }

    private var cleanAllBar: some View {
        Button {
            Task { working = true; _ = await onCleanAll(); working = false }
        } label: {
            Text("Keep best in all \(groups.count) groups, delete the rest · \(ScanText.size(bytes: totalBytes, count: groups.count))")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(DeleteButtonStyle())
        .disabled(working)
        .accessibilityIdentifier("cleanAllSimilar")
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func open(_ group: SimilarGroup, at index: Int) {
        preview = PreviewRequest(assets: group.assets, start: index, bestID: group.assets[group.bestIndex].localIdentifier)
    }
}

/// The photo that stays on the left, the extra copies beside it.
private struct SimilarGroupCard: View {
    let group: SimilarGroup
    let working: Bool
    let open: (Int) -> Void
    let clean: () -> Void

    private var extraIndices: [Int] { group.assets.indices.filter { $0 != group.bestIndex } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(group.assets.count) similar").font(.headline)
                Spacer()
                Text(ScanText.size(bytes: group.reclaimableBytes, count: 1))
                    .font(.headline)
                    .foregroundStyle(Kit.blue)
            }
            HStack(spacing: 8) {
                photo(group.bestIndex, size: 132)
                    .overlay(alignment: .topLeading) {
                        BestTag().padding(8).allowsHitTesting(false).accessibilityHidden(true)
                    }
                extras
            }
            Button(action: clean) { Text("Keep best, delete \(group.extras.count)") }
                .buttonStyle(DeleteButtonStyle(solid: false))
                .disabled(working)
        }
        .kitCard()
    }

    private var extras: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: [GridItem(.fixed(62), spacing: 8), GridItem(.fixed(62), spacing: 8)], spacing: 8) {
                ForEach(extraIndices, id: \.self) { index in photo(index, size: 62) }
            }
        }
        .frame(height: 132)
    }

    private func photo(_ index: Int, size: CGFloat) -> some View {
        let asset = group.assets[index]
        let isBest = index == group.bestIndex
        let role = isBest ? "Best, stays" : asset.isFavorite ? "Favorite, stays" : "Extra"
        return Button { open(index) } label: {
            AssetThumb(asset: asset, size: size)
                .overlay(alignment: .bottomTrailing) {
                    if asset.isFavorite && !isBest {
                        Image(systemName: "heart.fill").font(.caption).foregroundStyle(.white).shadow(radius: 2).padding(5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(asset.localIdentifier)
        .accessibilityLabel("\(role). \(asset.spokenName)")
        .accessibilityIdentifier("groupPhoto")
    }
}
