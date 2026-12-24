import SwiftUI
import Photos

/// Month list → swipe through that month's photos: right = keep, left = delete.
struct SwipeMonthsView: View {
    /// Asks iOS to delete the given assets.
    let onDelete: ([PHAsset]) async -> DeleteOutcome
    @State private var assets: [PHAsset] = []
    @State private var buckets: [MonthBuckets.Bucket] = []
    @State private var loading = true
    @State private var denied = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if loading {
                    ProgressView().padding(.top, 60)
                } else if denied {
                    PhotoAccessCard(limited: false)
                } else if buckets.isEmpty {
                    KitEmpty(systemName: "photo", title: "No photos", message: "Photos you take will show up here by month.")
                        .padding(.top, 40)
                }
                ForEach(buckets) { bucket in monthLink(bucket) }
            }
            .padding(16)
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Swipe to Clean")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func monthLink(_ bucket: MonthBuckets.Bucket) -> some View {
        NavigationLink {
            SwipeDeckView(title: Self.title(bucket),
                          assets: bucket.indices.map { assets[$0] },
                          onDelete: onDelete)
        } label: {
            MonthCard(title: Self.title(bucket), count: bucket.indices.count,
                      covers: bucket.indices.prefix(3).map { assets[$0] })
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("month-\(bucket.id)")
    }

    private func load() async {
        guard await AppDI.media.requestAccess() else { denied = true; loading = false; return }
        denied = false
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let fetch = PHAsset.fetchAssets(with: .image, options: opts)
        var out: [PHAsset] = []
        fetch.enumerateObjects { a, _, _ in out.append(a) }
        assets = out
        buckets = MonthBuckets.make(dates: out.map(\.creationDate))
        loading = false
    }

    static func title(_ b: MonthBuckets.Bucket) -> String {
        var c = DateComponents(); c.year = b.year; c.month = b.month; c.day = 1
        let date = Calendar.current.date(from: c) ?? Date()
        return date.formatted(.dateTime.month(.wide).year())
    }
}

/// A month as a small fan of its newest photos.
private struct MonthCard: View {
    let title: String
    let count: Int
    let covers: [PHAsset]

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                ForEach(Array(covers.enumerated()), id: \.element.localIdentifier) { i, asset in
                    AssetThumb(asset: asset, size: 58)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Kit.card, lineWidth: 2))
                        .rotationEffect(.degrees(Double(i) * 9))
                        .offset(x: CGFloat(i) * 10)
                        .zIndex(Double(-i))
                }
            }
            .frame(width: 86, height: 66, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Color.primary)
                Text(count == 1 ? "1 photo" : "\(count) photos").font(.subheadline).foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .kitCard()
        .contentShape(Rectangle())
    }
}

struct SwipeDeckView: View {
    let title: String
    let assets: [PHAsset]
    let onDelete: ([PHAsset]) async -> DeleteOutcome
    private let byID: [String: PHAsset]

    @State private var session: SwipeSession
    @State private var drag: CGSize = .zero
    /// The card is still sliding away. Taps in this moment would count for the next photo.
    @State private var sliding = false
    @State private var working = false
    /// Set once iOS has really deleted the marked photos.
    @State private var deletedText: String?

    init(title: String, assets: [PHAsset], onDelete: @escaping ([PHAsset]) async -> DeleteOutcome) {
        self.title = title
        self.assets = assets
        self.onDelete = onDelete
        byID = Dictionary(assets.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        _session = State(initialValue: SwipeSession(ids: assets.map(\.localIdentifier)))
    }

    private var marked: [PHAsset] { session.toDelete.compactMap { byID[$0] } }

    var body: some View {
        VStack(spacing: 16) {
            if let deletedText {
                Spacer()
                KitEmpty(systemName: "checkmark", title: "All done", message: deletedText)
                Spacer()
            } else if session.isFinished {
                reviewView
            } else if let id = session.current, let asset = byID[id] {
                progressHeader
                card(asset)
                controls
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !session.isFinished {
                    Button("Review (\(session.toDelete.count))") {
                        while !session.isFinished { session.decide(.keep) }
                    }
                    .disabled(session.toDelete.isEmpty || sliding)
                }
            }
        }
    }

    private var progressHeader: some View {
        VStack(spacing: 8) {
            ProgressView(value: Double(session.index), total: Double(max(assets.count, 1)))
                .tint(Kit.blue)
                .accessibilityHidden(true)
            HStack {
                Text("\(session.index + 1) of \(assets.count)")
                Spacer()
                Text("\(session.toDelete.count) marked")
            }
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    private func card(_ asset: PHAsset) -> some View {
        AssetLargeImage(asset: asset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomLeading) {
                PhotoTag(text: asset.dayText).padding(14)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
            .overlay(alignment: .topLeading) {
                if drag.width > 40 { stamp("KEEP", Kit.blue) }
            }
            .overlay(alignment: .topTrailing) {
                if drag.width < -40 { stamp("DELETE", .red) }
            }
            .offset(x: drag.width, y: drag.height * 0.2)
            .rotationEffect(.degrees(Double(drag.width) / 25))
            .gesture(
                DragGesture()
                    .onChanged { if !sliding { drag = $0.translation } }
                    .onEnded { value in
                        guard !sliding else { return }
                        if value.translation.width > 110 { decide(.keep) }
                        else if value.translation.width < -110 { decide(.delete) }
                        else { withAnimation(.spring) { drag = .zero } }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(asset.spokenName)
            .accessibilityIdentifier("swipeCard")
    }

    private func stamp(_ text: String, _ color: Color) -> some View {
        Text(text).font(.title2.weight(.heavy)).foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .rotationEffect(.degrees(text == "KEEP" ? -10 : 10))
            .padding(20)
    }

    private var controls: some View {
        HStack(spacing: 26) {
            roundButton("trash", label: "Mark for delete", id: "swipeDelete", tint: .red, size: 68) { decide(.delete) }
            roundButton("arrow.uturn.backward", label: "Undo", id: "swipeUndo", tint: .secondary, size: 52) { if !sliding { session.undo() } }
                .disabled(session.index == 0)
                .opacity(session.index == 0 ? 0.4 : 1)
            roundButton("heart.fill", label: "Keep", id: "swipeKeep", tint: Kit.blue, size: 68) { decide(.keep) }
        }
        .padding(.bottom, 4)
    }

    private func roundButton(_ icon: String, label: String, id: String, tint: Color, size: CGFloat,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Kit.card, in: Circle())
                .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func decide(_ d: SwipeSession.Decision) {
        guard !sliding else { return }
        sliding = true
        withAnimation(.easeOut(duration: 0.2)) {
            drag = CGSize(width: d == .keep ? 600 : -600, height: 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            session.decide(d)
            drag = .zero
            sliding = false
        }
    }

    @ViewBuilder private var reviewView: some View {
        let items = marked
        if items.isEmpty {
            Spacer()
            KitEmpty(systemName: "heart.fill", title: "Nothing marked", message: "Every photo in this month stays.")
            Spacer()
        } else {
            reviewGrid(items)
            deleteButton(items)
        }
    }

    private func reviewGrid(_ items: [PHAsset]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(items.count == 1 ? "Review 1 photo" : "Review \(items.count) photos").font(.title3.bold())
                Text("Tap a photo to keep it. \(session.keptCount) kept.").font(.subheadline).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                    ForEach(items, id: \.localIdentifier) { asset in rescueTile(asset) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rescueTile(_ asset: PHAsset) -> some View {
        Button { session.rescue(asset.localIdentifier) } label: {
            AssetFill(asset: asset, points: 125)
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.red, in: Circle())
                        .padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityLabel("\(asset.spokenName), marked for delete")
        .accessibilityHint("Keeps this photo")
    }

    private func deleteButton(_ items: [PHAsset]) -> some View {
        let bytes = items.reduce(Int64(0)) { $0 + $1.fileSizeEstimate }
        return Button(role: .destructive) {
            Task {
                working = true
                if await onDelete(items) == .deleted {
                    deletedText = ScanText.moved(count: items.count, bytes: bytes) + "."
                }
                working = false
            }
        } label: {
            Text("Delete \(items.count) · \(ScanText.size(bytes: bytes, count: items.count))")
        }
        .buttonStyle(DeleteButtonStyle())
        .disabled(working)
        .accessibilityIdentifier("swipeConfirmDelete")
    }
}
