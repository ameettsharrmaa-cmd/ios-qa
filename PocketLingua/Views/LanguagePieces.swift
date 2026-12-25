import SwiftUI

/// Round language code, such as "ES".
struct LangBadge: View {
    let id: String
    var onBlue = false
    var size: CGFloat = 40

    var body: some View {
        Text(LanguageMatch.parts(id).code.uppercased())
            .font(.system(size: size * 0.36, weight: .heavy, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(onBlue ? Color.white : Kit.blue)
            .frame(width: size, height: size)
            .background(onBlue ? AnyShapeStyle(Color.white.opacity(0.22)) : AnyShapeStyle(Kit.tint), in: Circle())
            .accessibilityHidden(true)
    }
}

/// One side of a language pair. `id == nil` shows "Detect".
struct LanguageSide: View {
    let id: String?
    var caption = ""
    var onBlue = false

    var body: some View {
        VStack(spacing: 5) {
            if !caption.isEmpty { Text(caption).font(.caption.weight(.semibold)).opacity(0.8) }
            if let id {
                LangBadge(id: id, onBlue: onBlue)
            } else {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(onBlue ? Color.white : Kit.blue)
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 4) {
                Text(id.map { LanguageNames.name($0) } ?? "Detect")
                    .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                Image(systemName: "chevron.down").font(.caption2.bold()).opacity(0.7).accessibilityHidden(true)
            }
        }
        .foregroundStyle(onBlue ? Color.white : Color.primary)
        .frame(maxWidth: .infinity, minHeight: 68)
        .contentShape(Rectangle())
    }
}

/// Translator pair: from, swap, to.
@MainActor
struct LanguageBar: View {
    var onBlue = false
    var allowsAuto = true
    @EnvironmentObject var model: AppModel
    @State private var picking: Side?

    private enum Side: String, Identifiable {
        case source, target
        var id: String { rawValue }
    }

    var body: some View {
        HStack(spacing: 8) {
            side(.source)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation { model.swap() }
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(onBlue ? Kit.blue : Color.white)
                    .frame(width: 46, height: 46)
                    .background(onBlue ? AnyShapeStyle(Color.white) : AnyShapeStyle(Kit.gradient), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Swap languages")
            .accessibilityIdentifier("swapButton")
            side(.target)
        }
        .sheet(item: $picking) { side in picker(side) }
    }

    private func side(_ side: Side) -> some View {
        let id: String? = side == .source ? model.pair.source : model.pair.target
        let name = id.map { LanguageNames.name($0) } ?? "Detect"
        return Button { picking = side } label: { LanguageSide(id: id, onBlue: onBlue) }
            .buttonStyle(.plain)
            .accessibilityLabel(side == .source ? "From \(name)" : "To \(name)")
            .accessibilityHint("Changes the language")
            .accessibilityIdentifier(side == .source ? "sourceLanguage" : "targetLanguage")
    }

    private func picker(_ side: Side) -> some View {
        LanguagePicker(title: side == .source ? "Translate from" : "Translate to",
                       groups: [LanguageGroup(title: "\(model.languages.count) languages", languages: model.languages)],
                       selected: side == .source ? model.pair.source : model.pair.target,
                       allowsAuto: side == .source && allowsAuto) { id in
            if side == .source {
                model.setSource(id)
            } else if let id {
                model.setTarget(id)
            }
        }
    }
}

/// Mix & Learn pair: "I speak" and "I'm learning".
@MainActor
struct MixPairBar: View {
    var onBlue = false
    var onChange: () -> Void = {}
    @EnvironmentObject var learn: LearnModel
    @EnvironmentObject var model: AppModel
    @State private var picking: Side?
    @State private var wantsPaywall = false

    private enum Side: String, Identifiable {
        case speak, learn
        var id: String { rawValue }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { picking = .speak } label: { LanguageSide(id: learn.speakID, caption: "I speak", onBlue: onBlue) }
                .buttonStyle(.plain)
                .accessibilityLabel("I speak \(LanguageNames.name(learn.speakID))")
                .accessibilityHint("Changes the language")
                .accessibilityIdentifier("speakLanguage")
            Image(systemName: "arrow.right").font(.headline).opacity(0.8).accessibilityHidden(true)
            Button { picking = .learn } label: { LanguageSide(id: learn.learnID, caption: "I'm learning", onBlue: onBlue) }
                .buttonStyle(.plain)
                .accessibilityLabel("I'm learning \(LanguageNames.name(learn.learnID))")
                .accessibilityHint("Changes the language")
                .accessibilityIdentifier("learnLanguage")
        }
        // The paywall opens after this list has closed; two sheets can't appear at once.
        .sheet(item: $picking, onDismiss: {
            if wantsPaywall {
                wantsPaywall = false
                model.showPaywall = true
            }
        }) { side in picker(side) }
    }

    @ViewBuilder private func picker(_ side: Side) -> some View {
        switch side {
        case .speak:
            LanguagePicker(title: "I speak", groups: [LanguageGroup(title: "", languages: learn.speakLanguages)],
                           selected: learn.speakID, allowsAuto: false) { id in
                if let id {
                    learn.setSpeak(id)
                    onChange()
                }
            }
        case .learn:
            LanguagePicker(title: "I'm learning", groups: [
                LanguageGroup(title: "Built-in word list", languages: learn.speakLanguages),
                LanguageGroup(title: "Nouns only, needs an iOS language pack", languages: learn.extraLanguages),
            ], selected: learn.learnID, allowsAuto: false, isLocked: { !learn.isUnlocked($0) }) { id in
                guard let id else { return }
                if learn.setLearn(id) { onChange() } else { wantsPaywall = true }
            }
        }
    }
}

struct LanguageGroup: Identifiable {
    let title: String
    let languages: [Lang]
    var id: String { title }
}

@MainActor
struct LanguagePicker: View {
    let title: String
    let groups: [LanguageGroup]
    let selected: String?
    let allowsAuto: Bool
    let isLocked: (String) -> Bool
    let onPick: (String?) -> Void
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    init(title: String, groups: [LanguageGroup], selected: String?, allowsAuto: Bool,
         isLocked: @escaping (String) -> Bool = { _ in false }, onPick: @escaping (String?) -> Void) {
        self.title = title
        self.groups = groups
        self.selected = selected
        self.allowsAuto = allowsAuto
        self.isLocked = isLocked
        self.onPick = onPick
    }

    private var isEmpty: Bool { groups.allSatisfy { $0.languages.isEmpty } }

    private func matches(_ group: LanguageGroup) -> [Lang] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return group.languages }
        return group.languages.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.nativeName.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if isEmpty {
                    KitEmpty(systemName: "globe", title: model.languagesLoaded ? "No languages available" : "Loading languages",
                             message: model.languagesLoaded ? "iOS translation isn't available on this device." : "One moment.")
                        .listRowBackground(Color.clear)
                }
                if allowsAuto && query.isEmpty && !isEmpty { autoRow }
                ForEach(groups) { group in section(group) }
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    @ViewBuilder private func section(_ group: LanguageGroup) -> some View {
        let shown = matches(group)
        if !shown.isEmpty {
            Section {
                ForEach(shown) { row($0) }
            } header: {
                if !group.title.isEmpty { Text(group.title).textCase(nil) }
            }
        }
    }

    private var autoRow: some View {
        Button { pick(nil) } label: {
            HStack(spacing: 12) {
                KitIconBox(systemName: "sparkle.magnifyingglass", size: 40)
                Text("Detect language").font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                Spacer()
                if selected == nil { checkmark }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .listRowBackground(Kit.card)
        .accessibilityIdentifier("lang-auto")
    }

    private func row(_ lang: Lang) -> some View {
        Button { pick(lang.id) } label: {
            HStack(spacing: 12) {
                LangBadge(id: lang.id)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.name).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                    Text(lang.nativeName).font(.caption).foregroundStyle(Color.secondary)
                }
                Spacer()
                if selected == lang.id {
                    checkmark
                } else if isLocked(lang.id) {
                    Image(systemName: "crown.fill").foregroundStyle(Kit.blue).accessibilityLabel("Pro")
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .listRowBackground(Kit.card)
        .accessibilityIdentifier("lang-\(lang.id)")
    }

    private var checkmark: some View {
        Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Kit.blue).accessibilityLabel("Selected")
    }

    private func pick(_ id: String?) {
        onPick(id)
        dismiss()
    }
}

/// Warns before translating when the pair needs a download or isn't supported.
@MainActor
struct PackBanner: View {
    let source: String?
    let target: String
    @EnvironmentObject var model: AppModel
    @State private var status: PackStatus?
    @State private var busy = false

    private struct Check: Equatable {
        let source: String?
        let target: String
        let ready: Bool
    }

    var body: some View {
        Group {
            if let source, status == .downloadable {
                downloadCard(source)
            } else if let source, status == .unsupported {
                ErrorCard(message: TranslateFailure.unsupportedPair(LanguageNames.name(source), LanguageNames.name(target))
                    .localizedDescription)
            } else {
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
        }
        .task(id: Check(source: source, target: target, ready: model.languagesLoaded)) { await refresh() }
    }

    private func downloadCard(_ source: String) -> some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: "arrow.down.circle", solid: false, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Language pack needed").font(.subheadline.weight(.semibold))
                Text("iOS will ask to download it").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                busy = true
                Task {
                    _ = await model.preparePack(from: source, to: target)
                    await refresh()
                    busy = false
                }
            } label: { GetLabel(busy: busy) }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityIdentifier("bannerGetPack")
        }
        .kitCard()
    }

    private func refresh() async {
        guard let source, source != target, !model.languages.isEmpty else {
            status = nil
            return
        }
        status = await model.status(from: source, to: target)
    }
}

struct GetLabel: View {
    let busy: Bool
    var body: some View {
        if busy {
            ProgressView().frame(width: 60, height: 44)
        } else {
            KitChip(title: "Get", selected: true).frame(minHeight: 44)
        }
    }
}
