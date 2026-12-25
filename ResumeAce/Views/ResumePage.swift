import SwiftUI

private struct PageHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The real resume template drawn at any width. Shows the first page, or all of it with `wholeDocument`.
struct ResumePage: View {
    let resume: Resume
    let width: CGFloat
    var showWatermark = false
    var wholeDocument = false
    @State private var contentHeight: CGFloat = pageHeight

    private var scale: CGFloat { max(width, 1) / pageWidth }
    private var shownHeight: CGFloat { (wholeDocument ? contentHeight : pageHeight) * scale }

    var body: some View {
        ResumeDocument(resume: resume, showWatermark: showWatermark)
            .background(heightReader)
            // Always laid out against one Letter page, so the size shown never feeds back into the layout.
            .frame(width: pageWidth, height: pageHeight, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: max(width, 1), height: shownHeight, alignment: .topLeading)
            .clipped()
            .onPreferenceChange(PageHeightKey.self) { height in contentHeight = max(height, pageHeight) }
    }

    private var heightReader: some View {
        GeometryReader { geo in
            Color.clear.preference(key: PageHeightKey.self, value: geo.size.height)
        }
    }
}

/// Small picture of a resume's first page. Decorative: give the button around it a label.
struct PageThumb: View {
    let resume: Resume
    var radius: CGFloat = 8

    var body: some View {
        Color.white
            .aspectRatio(pageWidth / pageHeight, contentMode: .fit)
            .overlay {
                GeometryReader { geo in ResumePage(resume: resume, width: geo.size.width) }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One template, drawn with the user's own resume.
struct TemplateOption: View {
    let resume: Resume
    let template: TemplateID
    let selected: Bool
    let locked: Bool
    let action: () -> Void

    private var page: Resume {
        var r = resume
        r.template = template
        return r
    }

    private var spokenLabel: String {
        locked ? "\(template.title) template, Pro" : "\(template.title) template"
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                PageThumb(resume: page)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(selected ? Kit.blue : Color.gray.opacity(0.3), lineWidth: selected ? 3 : 1)
                    }
                    .overlay(alignment: .bottomTrailing) { badge }
                    .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
                Text(template.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selected ? Kit.blue : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("template-\(template.rawValue)")
    }

    @ViewBuilder private var badge: some View {
        if selected || locked {
            Image(systemName: selected ? "checkmark" : "lock.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Kit.blue, in: Circle())
                .padding(5)
        }
    }
}
