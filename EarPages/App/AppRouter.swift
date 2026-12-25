import SwiftUI
import UniformTypeIdentifiers

enum EPTab: Hashable {
    case library, bookmarks, voices, settings
}

enum EPSheet: Identifiable, Equatable {
    case add
    case paste
    case paywall
    case scan(UUID)

    var id: String {
        switch self {
        case .add: return "add"
        case .paste: return "paste"
        case .paywall: return "paywall"
        case .scan(let id): return "scan-\(id.uuidString)"
        }
    }
}

enum EPPick {
    case any, pdf, epub, text

    var types: [UTType] {
        switch self {
        case .any: return [.pdf, .epub, .plainText, .rtf]
        case .pdf: return [.pdf]
        case .epub: return [.epub]
        case .text: return [.plainText, .rtf]
        }
    }
}

/// Which tab, sheet or full-screen view is showing.
@MainActor
final class AppRouter: ObservableObject {
    @Published var tab: EPTab = .library
    @Published var sheet: EPSheet?
    @Published var showPlayer = false
    @Published var showPicker = false
    @Published private(set) var pick: EPPick = .any
    @Published var toast: String?

    private var afterSheet: (() -> Void)?

    /// Opens the file picker, or the paywall when the free library is full.
    func addFile(_ kind: EPPick, _ library: LibraryStore, _ pro: ProStore) {
        guard LibraryLogic.canAdd(library.books, isPro: pro.isPro) else { return show(.paywall) }
        pick = kind
        afterCurrentSheet { [weak self] in self?.showPicker = true }
    }

    func addText(_ library: LibraryStore, _ pro: ProStore) {
        show(LibraryLogic.canAdd(library.books, isPro: pro.isPro) ? .paste : .paywall)
    }

    func open(_ book: EPBook, _ player: ListenPlayer, at position: EPPosition? = nil, autoplay: Bool = false) {
        if book.needsScan { return show(.scan(book.id)) }
        player.open(book.id, at: position, autoplay: autoplay)
        afterCurrentSheet { [weak self] in self?.showPlayer = true }
    }

    /// Replaces the current sheet, waiting for it to close first.
    func show(_ next: EPSheet) {
        afterCurrentSheet { [weak self] in self?.sheet = next }
    }

    private func afterCurrentSheet(_ action: @escaping () -> Void) {
        if sheet == nil {
            action()
        } else {
            afterSheet = action
            sheet = nil
        }
    }

    func sheetClosed() {
        let action = afterSheet
        afterSheet = nil
        action?()
    }
}
