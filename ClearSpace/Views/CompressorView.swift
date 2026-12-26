import SwiftUI
import Photos

struct CompressorView: View {
    @StateObject private var vm = CompressorViewModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if vm.accessDenied {
                    PhotoAccessCard(limited: false)
                } else {
                    KitSectionTitle("Quality")
                    qualityPicker
                    KitSectionTitle("Pick a video").padding(.top, 6)
                    videoList
                }
            }
            .padding(16)
        }
        .background(Kit.page.ignoresSafeArea())
        // Sticky action bar: the button stays visible however long the video list is.
        .safeAreaInset(edge: .bottom) { actionBar }
        .navigationTitle("Video Compressor")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.loadVideos() }
    }

    private var qualityPicker: some View {
        HStack(spacing: 12) {
            ForEach(CompressPreset.allCases) { preset in
                Button { vm.preset = preset } label: {
                    PresetCard(preset: preset, selected: vm.preset == preset)
                }
                .buttonStyle(.plain)
                .disabled(vm.running)
                .accessibilityIdentifier("preset-\(preset.shortName)")
            }
        }
    }

    @ViewBuilder private var videoList: some View {
        if !vm.loaded {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if vm.videos.isEmpty {
            KitEmpty(systemName: "video", title: "No videos found", message: "Videos in your library will be listed here, largest first.")
        } else {
            LazyVStack(spacing: 10) {
                ForEach(vm.videos.prefix(100), id: \.localIdentifier) { asset in videoRow(asset) }
            }
        }
    }

    private func videoRow(_ asset: PHAsset) -> some View {
        let isSelected = vm.selected == asset
        return Button { vm.selected = asset } label: {
            HStack(spacing: 14) {
                AssetThumb(asset: asset, size: 68)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ScanText.size(bytes: asset.fileSizeEstimate, count: 1)).font(.headline).foregroundStyle(Color.primary)
                    Text(asset.dayText).font(.footnote).foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Kit.blue : Color.secondary)
            }
            .kitCard(padding: 10)
            .overlay(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous)
                .stroke(isSelected ? Kit.blue : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(vm.running)
        .accessibilityLabel(asset.spokenName)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("compressVideo")
    }

    private var actionBar: some View {
        VStack(spacing: 10) {
            if let result = vm.result { CompressResultView(result: result) }
            Button { vm.run() } label: {
                if vm.running {
                    HStack(spacing: 8) { ProgressView().tint(.white); Text("Compressing…") }
                } else {
                    Text(vm.selected == nil ? "Select a video" : "Compress")
                }
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .disabled(vm.selected == nil || vm.running)
            .accessibilityIdentifier("compressButton")
            Text(vm.running ? "Keep ClearSpace open until it is done." : "The original is kept. The smaller copy is added to your library.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }
}

private struct PresetCard: View {
    let preset: CompressPreset
    let selected: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(preset.shortName).font(.title3.bold()).foregroundStyle(selected ? Kit.blue : Color.primary)
            Text(preset.detail).font(.footnote).foregroundStyle(Color.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(selected ? Kit.tint : Kit.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(selected ? Kit.blue : Kit.line, lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// Before and after, drawn to scale from the two real file sizes.
private struct CompressResultView: View {
    let result: CompressResult

    private var smaller: Bool { result.error == nil && result.compressedBytes < result.originalBytes }

    private var message: String {
        if let error = result.error { return "Failed: \(error)" }
        if !result.worthSaving { return "This video is already well compressed. No copy was made, because it would not be smaller." }
        if !smaller { return "Saved a \(ByteFormat.string(result.compressedBytes)) copy." } // size of the original unknown
        return "Saved a \(ByteFormat.string(result.compressedBytes)) copy (was \(ByteFormat.string(result.originalBytes))). You can now delete the original from Large Videos."
    }

    var body: some View {
        VStack(spacing: 8) {
            if smaller {
                bar(1, Color.secondary.opacity(0.35))
                bar(Double(result.compressedBytes) / Double(max(result.originalBytes, 1)), Kit.blue)
            }
            Text(message).font(.footnote).multilineTextAlignment(.center)
        }
    }

    private func bar(_ fraction: Double, _ color: Color) -> some View {
        GeometryReader { geo in
            Capsule().fill(color).frame(width: max(8, geo.size.width * CGFloat(min(max(fraction, 0), 1))))
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
