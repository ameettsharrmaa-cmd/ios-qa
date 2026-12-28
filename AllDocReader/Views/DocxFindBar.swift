import SwiftUI

/// The find bar of the Word editor: the words, how many places, previous and next, and replace.
@MainActor
struct DocxFindBar: View {
    @ObservedObject var vm: EditorViewModel
    @Binding var query: String
    /// Brings a paragraph into view and marks it.
    let onShow: (Int) -> Void
    let onClose: () -> Void

    @State private var replacement = ""
    @State private var index = 0

    private var matches: [FindMatch] { DocxFind.matches(query, in: vm.paras) }

    var body: some View {
        let found: [FindMatch] = matches
        let at: Int = min(max(index, 0), max(found.count - 1, 0))
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                field("Find in document", text: $query, symbol: "magnifyingglass", id: "editorSearchField")
                BarIcon(symbol: "chevron.up", label: "Previous match", id: "findPrevious", enabled: found.count > 0) { move(-1) }
                BarIcon(symbol: "chevron.down", label: "Next match", id: "findNext", enabled: found.count > 0) { move(1) }
                BarIcon(symbol: "xmark", label: "Close search", id: "editorSearchClose") { onClose() }
            }
            HStack(spacing: 0) {
                field("Replace with", text: $replacement, symbol: "arrow.2.squarepath", id: "replaceField")
                BarTextButton(title: "Replace", id: "replaceOne") { replaceOne() }
                    .disabled(found.isEmpty)
                    .opacity(found.isEmpty ? 0.4 : 1)
                BarTextButton(title: "All", id: "replaceAll") { replaceAll() }
                    .disabled(found.isEmpty)
                    .opacity(found.isEmpty ? 0.4 : 1)
            }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty { status(found, at: at) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Pal.docxBlueDark)
        .onChange(of: query) { _, _ in
            index = 0
            if let first = matches.first { onShow(first.paragraph) }
        }
    }

    private func status(_ found: [FindMatch], at: Int) -> some View {
        HStack(spacing: 10) {
            Text(found.isEmpty ? "No matches" : "\(at + 1) of \(found.count)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white)
                .accessibilityIdentifier("findCount")
            around(found, at: at)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(1)
                .accessibilityIdentifier("findSnippet")
            Spacer(minLength: 0)
        }
        .frame(minHeight: 20)
    }

    /// The match with the words around it: the field of a paragraph cannot mark single words.
    private func around(_ found: [FindMatch], at: Int) -> Text {
        guard at < found.count, let item = vm.paras.first(where: { $0.id == found[at].paragraph }) else {
            return Text("Text in tables is not searched.")
        }
        let parts = DocxFind.snippet(found[at], in: item.text)
        return Text(parts.before) + Text(parts.hit).bold().underline() + Text(parts.after)
    }

    private func field(_ prompt: String, text: Binding<String>, symbol: String, id: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(Color.white)
            TextField("", text: text, prompt: Text(prompt).foregroundColor(Color.white.opacity(0.7)))
                .foregroundStyle(Color.white)
                .tint(Color.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.5), lineWidth: 1))
    }

    private func move(_ step: Int) {
        let found = matches
        if found.isEmpty { return }
        let at: Int = min(max(index, 0), found.count - 1)
        // After the last match comes the first one again.
        index = (at + step + found.count) % found.count
        onShow(found[index].paragraph)
    }

    private func replaceOne() {
        let found = matches
        if found.isEmpty { return }
        let match: FindMatch = found[min(max(index, 0), found.count - 1)]
        vm.replace(match, with: replacement)
        let left = matches
        index = DocxFind.indexAfter(match, newLength: (replacement as NSString).length, matches: left, paras: vm.paras)
        if index < left.count { onShow(left[index].paragraph) }
    }

    private func replaceAll() {
        vm.replaceAll(query, with: replacement)
        index = 0
    }
}
