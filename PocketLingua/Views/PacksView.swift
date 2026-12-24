import SwiftUI

/// Which languages work offline with the user's own language.
@MainActor
struct PacksView: View {
    @EnvironmentObject var model: AppModel
    @State private var statuses: [String: PackStatus] = [:]
    @State private var busyID: String?
    @State private var checked = false
    @State private var base = "en"

    private var others: [Lang] {
        model.languages.filter { statuses[$0.id] == .installed || statuses[$0.id] == .downloadable }
    }
    private var unsupported: [Lang] { model.languages.filter { statuses[$0.id] == .unsupported } }
    private var readyCount: Int { others.filter { statuses[$0.id] == .installed }.count }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                summary
                if model.languagesLoaded && model.languages.isEmpty {
                    ErrorCard(message: TranslateFailure.unavailable.localizedDescription)
                } else if !checked {
                    ProgressView().padding(30)
                }
                ForEach(others) { row($0) }
                if !unsupported.isEmpty {
                    KitSectionTitle("Not available with \(LanguageNames.name(base))")
                    ForEach(unsupported) { row($0) }
                }
                Text("iOS downloads the packs and asks you first. After that, translation works without internet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
            .padding(16)
        }
        .background(Kit.page)
        .navigationTitle("Offline packs")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.languagesLoaded) {
            base = model.pair.source ?? model.pair.target
            await refresh()
        }
    }

    private var summary: some View {
        HStack(spacing: 14) {
            LangBadge(id: base, onBlue: true, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text("With \(LanguageNames.name(base))").font(.headline)
                if checked {
                    Text("\(readyCount) of \(others.count) ready offline").font(.subheadline)
                        .accessibilityIdentifier("packCount")
                    ProgressView(value: Double(readyCount), total: Double(max(others.count, 1))).tint(.white)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func row(_ lang: Lang) -> some View {
        HStack(spacing: 12) {
            LangBadge(id: lang.id)
            VStack(alignment: .leading, spacing: 2) {
                Text(lang.name).font(.subheadline.weight(.semibold))
                Text(lang.nativeName).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            trailing(lang, statuses[lang.id] ?? .unsupported)
        }
        .kitCard(padding: 12)
    }

    @ViewBuilder private func trailing(_ lang: Lang, _ status: PackStatus) -> some View {
        switch status {
        case .installed:
            Label("Ready", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Kit.blue)
                .frame(minHeight: 44)
                .accessibilityIdentifier("ready-\(lang.id)")
        case .downloadable:
            Button { download(lang) } label: { GetLabel(busy: busyID == lang.id) }
                .buttonStyle(.plain)
                .disabled(busyID != nil)
                .accessibilityLabel("Get \(lang.name)")
                .accessibilityIdentifier("get-\(lang.id)")
        case .unsupported:
            Image(systemName: "minus.circle").foregroundStyle(.secondary).frame(width: 44, height: 44)
                .accessibilityLabel("Not available")
        }
    }

    private func refresh() async {
        guard !model.languages.isEmpty else { return }
        for lang in model.languages where lang.id != base {
            let status = await model.status(from: base, to: lang.id)
            if Task.isCancelled { return }
            statuses[lang.id] = status
        }
        checked = true
    }

    private func download(_ lang: Lang) {
        busyID = lang.id
        Task {
            if await model.preparePack(from: base, to: lang.id) { model.show("\(lang.name) is ready offline") }
            statuses[lang.id] = await model.status(from: base, to: lang.id)
            busyID = nil
        }
    }
}
