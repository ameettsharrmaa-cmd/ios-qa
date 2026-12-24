import SwiftUI

/// A tiny drawing of what each writing style's page looks like.
struct StyleArt: View {
    let style: FlowStyle
    let ink: Color

    var body: some View {
        drawing
            .frame(width: 60, height: 40)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var drawing: some View {
        switch style {
        case .clean: clean
        case .formal: formal
        case .casual: casual
        case .email: email
        case .bullets: bullets
        case .message: message
        }
    }

    private func line(_ width: CGFloat, faint: Bool = false) -> some View {
        Capsule().fill(ink.opacity(faint ? 0.4 : 1)).frame(width: width, height: 4)
    }

    private var clean: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                line(36)
                Image(systemName: "sparkles").font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
            }
            line(54, faint: true)
            line(42, faint: true)
        }
    }

    private var formal: some View {
        VStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(ink).frame(width: 30, height: 7)
            line(56, faint: true)
            line(56, faint: true)
            line(56, faint: true)
        }
    }

    private var casual: some View {
        HStack(spacing: 7) {
            Image(systemName: "face.smiling").font(.system(size: 22, weight: .semibold)).foregroundStyle(ink)
            VStack(alignment: .leading, spacing: 6) {
                line(26, faint: true)
                line(18, faint: true)
            }
        }
    }

    private var email: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle().fill(ink).frame(width: 9, height: 9)
                line(24)
            }
            line(54, faint: true)
            line(48, faint: true)
            line(20)
        }
    }

    private var bullets: some View {
        VStack(alignment: .leading, spacing: 6) {
            bullet(40)
            bullet(32)
            bullet(36)
        }
    }

    private func bullet(_ width: CGFloat) -> some View {
        HStack(spacing: 6) {
            Circle().fill(ink).frame(width: 7, height: 7)
            line(width, faint: true)
        }
    }

    private var message: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 7).fill(ink.opacity(0.4)).frame(width: 34, height: 15)
                Spacer(minLength: 0)
            }
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 8).fill(ink).frame(width: 40, height: 17)
            }
        }
    }
}

/// Big picture tiles, one per style. Not lazy, so every tile always exists for VoiceOver and tests.
struct StyleTiles: View {
    let selected: FlowStyle
    let isPro: Bool
    let onSelect: (FlowStyle) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var rows: [[FlowStyle]] {
        let all = FlowStyle.allCases
        let columns = typeSize.isAccessibilitySize ? 2 : 3
        return stride(from: 0, to: all.count, by: columns).map { start in
            Array(all[start..<min(start + columns, all.count)])
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(row) { tile($0) }
                }
            }
        }
    }

    private func tile(_ style: FlowStyle) -> some View {
        let isOn = style == selected
        let locked = style.isPro && !isPro
        return Button { onSelect(style) } label: {
            VStack(spacing: 9) {
                StyleArt(style: style, ink: isOn ? Color.white : Kit.blue)
                HStack(spacing: 4) {
                    Text(style.title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    if locked { Image(systemName: "lock.fill").font(.caption2).opacity(0.6) }
                }
            }
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(isOn ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.card),
                        in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locked ? "\(style.title), Pro" : style.title)
        .accessibilityIdentifier("style-\(style.rawValue)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One slim row of style buttons, for places where the text matters more: listening and the result.
struct StyleStrip: View {
    let selected: FlowStyle
    let isPro: Bool
    var onBlue = false
    let onSelect: (FlowStyle) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(FlowStyle.allCases) { item($0) }
        }
    }

    private func item(_ style: FlowStyle) -> some View {
        let isOn = style == selected
        let locked = style.isPro && !isPro
        return Button { onSelect(style) } label: {
            VStack(spacing: 4) {
                Image(systemName: style.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(iconColor(isOn))
                    .frame(width: 42, height: 42)
                    .background(circleFill(isOn), in: Circle())
                    .overlay(alignment: .topTrailing) {
                        if locked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(onBlue ? Color.white : Color.secondary)
                        }
                    }
                Text(style.title)
                    .font(.caption2.weight(isOn ? .bold : .medium))
                    .foregroundStyle(onBlue ? Color.white : (isOn ? Kit.blue : Color.secondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locked ? "\(style.title), Pro" : style.title)
        .accessibilityIdentifier("style-\(style.rawValue)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func iconColor(_ isOn: Bool) -> Color {
        if onBlue { return isOn ? Kit.blue : Color.white }
        return isOn ? Color.white : Kit.blue
    }

    private func circleFill(_ isOn: Bool) -> Color {
        if onBlue { return isOn ? Color.white : Color.white.opacity(0.2) }
        return isOn ? Kit.blue : Kit.tint
    }
}
