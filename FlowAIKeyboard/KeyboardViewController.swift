import UIKit
import SwiftUI

/// SayNeat Keyboard. Keyboards can't use the microphone, so this one inserts the latest polished
/// dictations from the App Group (plus a compact QWERTY for normal typing).
final class KeyboardViewController: UIInputViewController {
    private let model = KeyboardModel()
    private var host: UIHostingController<KeyboardRootView>?

    override func viewDidLoad() {
        super.viewDidLoad()
        model.insert = { [weak self] text in self?.textDocumentProxy.insertText(text) }
        model.deleteBackward = { [weak self] in self?.textDocumentProxy.deleteBackward() }
        model.nextKeyboard = { [weak self] in self?.advanceToNextInputMode() }

        let host = UIHostingController(rootView: KeyboardRootView(model: model))
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        self.host = host

        let height = view.heightAnchor.constraint(equalToConstant: 300)
        height.priority = UILayoutPriority(999)
        height.isActive = true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.hasFullAccess = hasFullAccess
        model.showsGlobe = needsInputModeSwitchKey
        model.reload()
    }
}

@MainActor
final class KeyboardModel: ObservableObject {
    @Published var entries: [DictationEntry] = []
    @Published var isPro = false
    @Published var hasFullAccess = false
    @Published var showsGlobe = true
    @Published var shift = false
    @Published var numbers = false
    @Published var flash: String?

    var insert: (String) -> Void = { _ in }
    var deleteBackward: () -> Void = {}
    var nextKeyboard: () -> Void = {}

    var visible: [DictationEntry] {
        isPro ? entries : Array(entries.prefix(FlowShared.freeKeyboardItems))
    }

    var lockedCount: Int { max(0, entries.count - visible.count) }

    func reload() {
        let url = FlowHistoryStore.fileURL(in: FlowShared.containerURL())
        entries = FlowHistoryStore.readEntries(from: url)
        isPro = FlowShared.defaults.bool(forKey: FlowShared.proKey)
    }

    func type(_ key: String) {
        insert(shift ? key.uppercased() : key)
        if shift { shift = false }
    }

    func insertEntry(_ entry: DictationEntry) {
        insert(entry.polished)
        flash = "Inserted"
    }
}
