import PDFKit
import SwiftUI
import UIKit

/// One change of page text while it is being typed: what is changed, and the box it is typed in.
final class InlineTextSession: NSObject, ObservableObject, UITextViewDelegate {
    let block: TextBlock
    let page: PDFPage
    /// Screen points per page point when typing began.
    let startScale: CGFloat
    let paper: UIColor
    /// The text as typing began, in screen points.
    let startText: NSAttributedString
    /// Counts changes of the text, so the box is laid out again as it grows.
    @Published var revision = 0

    weak var textView: UITextView?
    var onDone: () -> Void = {}
    var onCancel: () -> Void = {}
    var onDelete: () -> Void = {}

    init(block: TextBlock, page: PDFPage, scale: CGFloat, paper: UIColor) {
        self.block = block
        self.page = page
        self.startScale = max(scale, 0.05)
        self.paper = paper
        self.startText = TextEditing.scaled(block.text, by: max(scale, 0.05))
    }

    /// What was typed, with fonts back in page points.
    var result: NSAttributedString {
        TextEditing.scaled(textView?.attributedText ?? startText, by: 1 / startScale)
    }

    var changed: Bool { !(textView?.attributedText ?? startText).isEqual(to: startText) }

    func textViewDidChange(_ textView: UITextView) { revision += 1 }

    // MARK: Styles

    /// The chosen words, or all of them when none are chosen.
    private func target(_ view: UITextView) -> NSRange {
        view.selectedRange.length > 0 ? view.selectedRange : NSRange(location: 0, length: view.textStorage.length)
    }

    private func baseFont(_ view: UITextView) -> UIFont {
        (view.typingAttributes[.font] as? UIFont) ?? UIFont.systemFont(ofSize: 14 * startScale)
    }

    @objc func toggleBold() {
        guard let view = textView else { return }
        let range = target(view), kept = view.selectedRange
        var bold = !TextEditing.isBold(baseFont(view))
        if range.length > 0, let first = view.textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont {
            bold = !TextEditing.isBold(first)
        }
        view.textStorage.beginEditing()
        view.textStorage.enumerateAttribute(.font, in: range) { value, piece, _ in
            let font = (value as? UIFont) ?? baseFont(view)
            view.textStorage.addAttribute(.font, value: TextEditing.with(font, bold: bold, italic: TextEditing.isItalic(font)), range: piece)
        }
        view.textStorage.endEditing()
        if kept.length == 0 || range.length == view.textStorage.length {
            let font = baseFont(view)
            view.typingAttributes[.font] = TextEditing.with(font, bold: bold, italic: TextEditing.isItalic(font))
        }
        view.selectedRange = kept
        boldButton?.isSelected = bold
        boldButton?.backgroundColor = bold ? UIColor.systemGray4 : UIColor.clear
        revision += 1
    }

    @objc func pickColor(_ sender: UIButton) {
        guard let view = textView, InkColor.allCases.indices.contains(sender.tag) else { return }
        let color = InkColor.allCases[sender.tag].uiColor
        let range = target(view), kept = view.selectedRange
        view.textStorage.addAttribute(.foregroundColor, value: color, range: range)
        if kept.length == 0 || range.length == view.textStorage.length { view.typingAttributes[.foregroundColor] = color }
        view.selectedRange = kept
        revision += 1
    }

    @objc func tapDone() { onDone() }
    @objc func tapCancel() { onCancel() }
    @objc func tapDelete() { onDelete() }

    // MARK: Bar above the keyboard

    private weak var boldButton: UIButton?

    private func barButton(_ id: String, label: String, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.accessibilityIdentifier = id
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
        button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        button.layer.cornerRadius = 9
        return button
    }

    func makeBar() -> UIView {
        let done = barButton("inlineDone", label: "Done", action: #selector(tapDone))
        done.setTitle("Done", for: .normal)
        done.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
        done.setTitleColor(.white, for: .normal)
        done.backgroundColor = UIColor(red: 220 / 255, green: 38 / 255, blue: 38 / 255, alpha: 1)
        done.contentEdgeInsets = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)

        let bold = barButton("inlineBold", label: "Bold", action: #selector(toggleBold))
        bold.setTitle("B", for: .normal)
        bold.titleLabel?.font = UIFont.systemFont(ofSize: 18, weight: .heavy)
        bold.setTitleColor(.label, for: .normal)
        bold.isSelected = TextEditing.isBold((startText.length > 0 ? startText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont : nil)
            ?? UIFont.systemFont(ofSize: 12))
        bold.backgroundColor = bold.isSelected ? UIColor.systemGray4 : UIColor.clear
        boldButton = bold

        // What ends the change comes first, so it is on screen on every iPhone; the colours scroll.
        var items: [UIView] = []
        for (index, ink) in InkColor.allCases.enumerated() {
            let dot = barButton("inlineColor-\(ink.rawValue)", label: ink.name, action: #selector(pickColor(_:)))
            dot.tag = index
            let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { ctx in
                ink.uiColor.setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 22, height: 22))
                UIColor.separator.setStroke()
                ctx.cgContext.strokeEllipse(in: CGRect(x: 1, y: 1, width: 22, height: 22))
            }
            dot.setImage(image.withRenderingMode(.alwaysOriginal), for: .normal)
            items.append(dot)
        }
        let delete = barButton("inlineDelete", label: "Delete text", action: #selector(tapDelete))
        delete.setImage(UIImage(systemName: "trash"), for: .normal)
        delete.tintColor = .systemRed
        let cancel = barButton("inlineCancel", label: "Cancel", action: #selector(tapCancel))
        cancel.setImage(UIImage(systemName: "xmark"), for: .normal)
        cancel.tintColor = .secondaryLabel
        items.insert(contentsOf: [done, cancel, delete, bold], at: 0)

        let stack = UIStackView(arrangedSubviews: items)
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let bar = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 50))
        bar.backgroundColor = .secondarySystemBackground
        bar.autoresizingMask = [.flexibleWidth]
        bar.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: bar.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        return bar
    }
}

/// The box the text is typed in: a text view with the page's words, in the page's place.
struct InlineTextBox: UIViewRepresentable {
    let session: InlineTextSession
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let revision: Int

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = session
        view.isScrollEnabled = false
        view.textContainerInset = UIEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        view.textContainer.lineFragmentPadding = 0
        view.backgroundColor = session.paper
        view.attributedText = session.startText
        view.allowsEditingTextAttributes = true
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.autocapitalizationType = .none
        view.layer.borderColor = UIColor(red: 220 / 255, green: 38 / 255, blue: 38 / 255, alpha: 1).cgColor
        view.layer.borderWidth = 1.5
        view.layer.cornerRadius = 3
        view.accessibilityIdentifier = "inlineTextEditor"
        view.inputAccessoryView = session.makeBar()
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .vertical)
        session.textView = view
        if session.startText.length > 0 {
            var attributes = session.startText.attributes(at: session.startText.length - 1, effectiveRange: nil)
            if attributes[.font] == nil { attributes[.font] = UIFont.systemFont(ofSize: 14 * session.startScale) }
            view.typingAttributes = attributes
        }
        DispatchQueue.main.async {
            view.becomeFirstResponder()
            view.selectedRange = NSRange(location: view.textStorage.length, length: 0)
        }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let fitted = uiView.sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
        return CGSize(width: min(maxWidth, max(minWidth, ceil(fitted.width) + 6)), height: max(ceil(fitted.height), 20))
    }
}

/// Lies over the page while text is typed. A tap beside the box finishes the change.
struct InlineTextOverlay: View {
    @ObservedObject var session: InlineTextSession
    /// Where the text is on screen right now, in this overlay's coordinates.
    let place: () -> CGRect?
    @State private var settle = 0

    var body: some View {
        GeometryReader { geo in
            let rect: CGRect = place() ?? CGRect(x: 16, y: 40, width: 200, height: 24)
            let now: CGFloat = session.block.bounds.width > 0 ? rect.width / session.block.bounds.width : session.startScale
            let x: CGFloat = min(max(rect.minX - 4, 4), max(4, geo.size.width - 60))
            let y: CGFloat = min(max(rect.minY - 4, 4), max(4, geo.size.height - 44))
            let oneLine: Bool = session.block.bounds.height < 1.8 * max(session.block.lineHeight, 1)
            let room: CGFloat = max(60, geo.size.width - x - 6)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.05)
                    .contentShape(Rectangle())
                    .onTapGesture { session.onDone() }
                    .accessibilityHidden(true)
                InlineTextBox(session: session,
                              minWidth: min(room, rect.width + 8),
                              maxWidth: oneLine ? room : min(room, rect.width + 8),
                              revision: session.revision + settle)
                    .fixedSize()
                    .scaleEffect(max(0.2, now / session.startScale), anchor: .topLeading)
                    .offset(x: x, y: y)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { settle += 1 }
        }
    }
}
