import SwiftUI

/// Drawn keyboard with a dictation card on top. The card and the globe key are the blue parts.
struct MiniKeyboard: View {
    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                card(width: 84)
                card(width: 62)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            keys(9)
            keys(8).padding(.horizontal, 10)
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 20)
                    .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 5))
                key.frame(height: 20)
                key.frame(width: 38, height: 20)
            }
        }
        .padding(9)
        .frame(width: 230)
        .background(Kit.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityHidden(true)
    }

    private var key: some View {
        RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.22))
    }

    private func keys(_ count: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { _ in key }
        }
        .frame(height: 17)
    }

    private func card(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(Kit.blue).frame(width: 22, height: 4)
            Capsule().fill(Kit.blue.opacity(0.35)).frame(width: width - 18, height: 4)
            Capsule().fill(Kit.blue.opacity(0.35)).frame(width: width - 30, height: 4)
        }
        .padding(9)
        .frame(width: width, alignment: .leading)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Kit.blue.opacity(0.5)))
    }
}

/// One row of a drawn Settings screen.
struct MiniSettingsRow: View {
    enum Accessory { case chevron, plus, switchOn }
    let title: String
    let accessory: Accessory
    var highlighted = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            mark
        }
        .foregroundStyle(highlighted ? Color.white : Color.primary)
        .padding(.horizontal, 12)
        .frame(width: 220, height: 34)
        .background(highlighted ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.card),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var mark: some View {
        switch accessory {
        case .chevron:
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).opacity(0.6)
        case .plus:
            Image(systemName: "plus").font(.system(size: 13, weight: .bold))
        case .switchOn:
            Capsule()
                .fill(Kit.blue)
                .frame(width: 38, height: 22)
                .overlay(alignment: .trailing) {
                    Circle().fill(Color.white).frame(width: 18, height: 18).padding(2)
                }
        }
    }
}
