import SwiftUI
import UIKit

@MainActor
struct KeyboardRootView: View {
    @ObservedObject var model: KeyboardModel

    private static let letterRows: [[String]] = [
        ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
        ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
        ["z", "x", "c", "v", "b", "n", "m"],
    ]
    private static let numberRows: [[String]] = [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
        ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
        [".", ",", "?", "!", "'"],
    ]

    private var rows: [[String]] { model.numbers ? Self.numberRows : Self.letterRows }

    var body: some View {
        VStack(spacing: 6) {
            dictationStrip
                .frame(height: 92)
            keyRow(rows[0])
            keyRow(rows[1])
                .padding(.horizontal, model.numbers ? 0 : 16)
            HStack(spacing: 5) {
                if model.numbers {
                    Spacer(minLength: 0)
                } else {
                    FunctionKey(systemImage: model.shift ? "shift.fill" : "shift", label: "Shift", highlighted: model.shift) { model.shift.toggle() }
                        .frame(width: 44)
                }
                ForEach(rows[2], id: \.self) { key in
                    LetterKey(title: model.shift ? key.uppercased() : key) { model.type(key) }
                }
                FunctionKey(systemImage: "delete.left", label: "Delete") { model.deleteBackward() }
                    .frame(width: 44)
            }
            HStack(spacing: 5) {
                FunctionKey(title: model.numbers ? "ABC" : "123", label: model.numbers ? "Letters" : "Numbers") {
                    model.numbers.toggle()
                }
                .frame(width: 50)
                if model.showsGlobe {
                    FunctionKey(systemImage: "globe", label: "Next keyboard") { model.nextKeyboard() }
                        .frame(width: 44)
                }
                LetterKey(title: "space") { model.insert(" ") }
                FunctionKey(title: "return", label: "Return", highlighted: true) { model.insert("\n") }
                    .frame(width: 80)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Dictations

    @ViewBuilder
    private var dictationStrip: some View {
        if !model.hasFullAccess {
            TipCard(icon: "lock.open",
                    text: "To see your dictations here, turn on Allow Full Access in Settings › General › Keyboard › Keyboards › SayNeat. Nothing you type is sent anywhere.")
        } else if model.entries.isEmpty {
            TipCard(icon: "mic.fill",
                    text: "Open SayNeat to dictate. Keyboards can't use the microphone, so your polished text appears here, ready to insert.")
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(model.visible) { entry in
                        Button { model.insertEntry(entry) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Image(systemName: entry.style.icon)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 20, height: 20)
                                        .background(FlowTheme.blue, in: Circle())
                                    Text(entry.label)
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.down.to.line")
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(KeyColors.accent)
                                Text(entry.polished)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .frame(width: 200, alignment: .leading)
                            .frame(maxHeight: .infinity)
                            .background(KeyColors.key, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Insert: \(entry.polished)")
                    }
                    if model.lockedCount > 0 {
                        VStack(spacing: 4) {
                            Image(systemName: "crown.fill").foregroundStyle(KeyColors.accent)
                            Text("+\(model.lockedCount) more with SayNeat Pro")
                                .font(.caption2)
                                .multilineTextAlignment(.center)
                        }
                        .padding(8)
                        .frame(width: 120)
                        .frame(maxHeight: .infinity)
                        .background(KeyColors.key.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, 2)
            }
            .overlay(alignment: .topTrailing) {
                if let flash = model.flash {
                    Text(flash)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(FlowTheme.gradient, in: Capsule())
                        .foregroundStyle(.white)
                        .task(id: flash) {
                            try? await Task.sleep(nanoseconds: 1_200_000_000)
                            model.flash = nil
                        }
                }
            }
        }
    }

    private func keyRow(_ keys: [String]) -> some View {
        HStack(spacing: 5) {
            ForEach(keys, id: \.self) { key in
                LetterKey(title: model.shift && !model.numbers ? key.uppercased() : key) { model.type(key) }
            }
        }
    }
}

enum KeyColors {
    static let key = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : UIColor.white
    })
    /// Blue for small text and icons: lighter in dark mode so it stays readable on grey keys.
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.65, green: 0.83, blue: 1, alpha: 1)
            : UIColor(red: 37 / 255, green: 99 / 255, blue: 235 / 255, alpha: 1)
    })
    static let function = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.27, alpha: 1) : UIColor(white: 0.68, alpha: 1)
    })
}

private struct LetterKey: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: title.count > 1 ? 15 : 21))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(KeyColors.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
        }
        .buttonStyle(.plain)
    }
}

private struct FunctionKey: View {
    var title: String? = nil
    var systemImage: String? = nil
    let label: String
    var highlighted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 17))
                } else {
                    Text(title ?? "").font(.system(size: 15))
                }
            }
            .foregroundStyle(highlighted ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(highlighted ? FlowTheme.blue : KeyColors.function, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct TipCard: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(FlowTheme.gradient, in: Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(KeyColors.key.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
