import SwiftUI

/// The match: photo first, then the name with an honest score, warnings, and what else it could be.
@MainActor
struct ResultsView: View {
    let matches: [PlantMatch]
    let photo: UIImage?
    /// Scientific names already saved from this result.
    let added: Set<String>
    let onAdd: (PlantMatch) -> Void
    let onOpenGarden: () -> Void

    @EnvironmentObject var pro: ProStore
    @State private var selectedIndex = 0
    @State private var showPaywall = false

    private var top: PlantMatch? { matches.indices.contains(selectedIndex) ? matches[selectedIndex] : matches.first }

    var body: some View {
        ScrollView {
            if let top {
                VStack(spacing: 0) {
                    PlantPhoto(image: photo)
                        .frame(maxWidth: .infinity)
                        .frame(height: 320)
                    KitSheet { details(top, care: CareLibrary.shared.lookup(top.scientificName)) }
                }
                .padding(.bottom, 24)
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .sheet(isPresented: $showPaywall) { PaywallView(reason: "Care guides are part of Plant ID Pro.") }
    }

    @ViewBuilder private func details(_ m: PlantMatch, care: CareInfo?) -> some View {
        header(m)
        warnings(m, care: care)
        actions(m)
        if !m.images.isEmpty { ReferenceStrip(photo: photo, images: m.images) }
        if matches.count > 1 { alternates }
        taxonomy(m)
        if let care { careSection(care) }
        credit
    }

    private func header(_ m: PlantMatch) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(m.displayName).font(.title2.bold())
                    .accessibilityIdentifier("topMatchName")
                Text(m.scientificName).font(.subheadline).italic().foregroundStyle(.secondary)
                    .accessibilityIdentifier("topMatchScientific")
                Text(MatchConfidence(score: m.score).title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(MatchConfidence(score: m.score).color)
                    .accessibilityIdentifier("confidenceWord")
            }
            Spacer(minLength: 0)
            ConfidenceRing(match: m)
        }
    }

    @ViewBuilder private func warnings(_ m: PlantMatch, care: CareInfo?) -> some View {
        if let advice = MatchConfidence(score: m.score).advice {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(MatchConfidence(score: m.score).color)
                    .accessibilityHidden(true)
                Text(advice).font(.footnote)
            }
            .kitCard()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lowConfidence")
        }
        if let care {
            if care.isToxicToPets { ToxicBadge(care: care) }
        } else {
            note("pawprint", "No pet-safety data for this plant. Keep it away from pets until you have checked.")
                .accessibilityIdentifier("petUnknown")
        }
        note("fork.knife", "Never eat or use a plant because of a photo match.")
            .accessibilityIdentifier("safetyNote")
    }

    private func note(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Kit.blue).frame(width: 24)
            Text(text).font(.footnote)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Kit.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func actions(_ m: PlantMatch) -> some View {
        if added.contains(m.scientificName) {
            Button(action: onOpenGarden) { Label("See it in My Garden", systemImage: "leaf.fill") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("openGardenButton")
        } else {
            Button { onAdd(m) } label: { Label("Add to My Garden", systemImage: "plus") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("addToGardenButton")
        }
        ShareLink(item: shareText(m)) { Label("Share Result", systemImage: "square.and.arrow.up") }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("shareResultButton")
    }

    private var alternates: some View {
        VStack(alignment: .leading, spacing: 10) {
            KitSectionTitle("Other possibilities")
            ForEach(Array(matches.enumerated()), id: \.offset) { index, m in
                if index != selectedIndex {
                    Button { withAnimation { selectedIndex = index } } label: { AlternateRow(match: m) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("alternateRow")
                }
            }
        }
    }

    private func taxonomy(_ m: PlantMatch) -> some View {
        HStack(spacing: 12) {
            infoTile("Family", m.family.isEmpty ? "Unknown" : m.family)
            infoTile("Genus", m.genus.isEmpty ? "Unknown" : m.genus)
        }
    }

    private func infoTile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold)).italic().lineLimit(1).minimumScaleFactor(0.7)
        }
        .kitCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func careSection(_ care: CareInfo) -> some View {
        if pro.isPro {
            CareCardView(care: care)
        } else {
            Button { showPaywall = true } label: {
                ProCard(systemName: "lock.fill", title: "Care guide available",
                        subtitle: "Light, watering and humidity for \(care.commonName).")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lockedCareCard")
        }
    }

    private var credit: some View {
        HStack(spacing: 4) {
            Text("Identification by").foregroundStyle(.secondary)
            Link("Pl@ntNet", destination: AppLinks.plantnet).frame(minHeight: 44)
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
    }

    private func shareText(_ m: PlantMatch) -> String {
        "I identified \(m.displayName) (\(m.scientificName)), \(m.percent)% match, with Plant ID."
    }
}

extension MatchConfidence {
    var color: Color {
        switch self {
        case .strong, .likely: return Kit.blue
        case .uncertain: return .orange
        case .low: return Theme.danger
        }
    }
}

/// Score as a ring; blue only from 50% up.
struct ConfidenceRing: View {
    let match: PlantMatch

    var body: some View {
        let level = MatchConfidence(score: match.score)
        ZStack {
            Circle().stroke(level.color.opacity(0.16), lineWidth: 8)
            Circle().trim(from: 0, to: CGFloat(match.score))
                .stroke(level.color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(match.percent)%").font(.system(size: 19, weight: .bold)).monospacedDigit()
        }
        .frame(width: 78, height: 78)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(match.percent)% match, \(level.title)")
        .accessibilityIdentifier("topMatchConfidence")
    }
}

/// The user's photo next to photos of the suggested species.
struct ReferenceStrip: View {
    let photo: UIImage?
    let images: [URL]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            KitSectionTitle("Reference photos")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    if photo != nil { mine }
                    ForEach(images, id: \.self) { url in RemotePlantPhoto(url: url, size: 130) }
                }
            }
        }
    }

    private var mine: some View {
        PlantPhoto(image: photo)
            .frame(width: 130, height: 130)
            .overlay(alignment: .bottomLeading) {
                Text("Yours")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Kit.blue, in: Capsule())
                    .padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct RemotePlantPhoto: View {
    let url: URL
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFill()
            case .failure: Image(systemName: "photo").foregroundStyle(.secondary)
            case .empty: ProgressView()
            @unknown default: Color.clear
            }
        }
        .frame(width: size, height: size)
        .background(Kit.tint)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct AlternateRow: View {
    let match: PlantMatch

    var body: some View {
        HStack(spacing: 12) {
            if let url = match.images.first { RemotePlantPhoto(url: url, size: 52) }
            VStack(alignment: .leading, spacing: 4) {
                Text(match.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(match.scientificName).font(.caption).italic().foregroundStyle(Color.secondary)
                ProgressView(value: match.score).tint(MatchConfidence(score: match.score).color).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            Text("\(match.percent)%").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Color.secondary)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .kitCard()
        .contentShape(Rectangle())
    }
}

struct ToxicBadge: View {
    let care: CareInfo
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "pawprint.fill").font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("Toxic to pets").font(.headline)
                Text("\(care.toxicityText). Keep out of reach of cats and dogs.").font(.footnote)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(Theme.danger, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("toxicBadge")
    }
}

struct CareCardView: View {
    let care: CareInfo
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Care guide").font(.headline)
                Spacer()
                Text(care.commonName).font(.caption).foregroundStyle(.secondary)
            }
            row("sun.max.fill", "Light", care.light, Kit.blue)
            row("drop.fill", "Water", care.water, Kit.blue)
            row("humidity.fill", "Humidity", care.humidity, Kit.blue)
            row("pawprint.fill", "Pets", care.toxicityText, care.isToxicToPets ? Theme.danger : Kit.blue)
            if !care.note.isEmpty {
                Text(care.note).font(.footnote).foregroundStyle(.secondary)
            }
            Text("General guidance; adjust for your home and season.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .kitCard()
        .accessibilityIdentifier("careCard")
    }

    private func row(_ icon: String, _ title: String, _ text: String, _ tint: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                Text(text).font(.subheadline)
            }
        }
    }
}
