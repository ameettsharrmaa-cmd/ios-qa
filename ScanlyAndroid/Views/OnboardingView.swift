import SwiftUI

private struct OnboardingBenefit: Identifiable {
    let icon: String
    let title: String
    let text: String

    var id: String { title }
}

private struct OnboardingPage {
    /// nil = the drawn scanner picture of the design; otherwise a large symbol on a sheet.
    let symbol: String?
    let title: String
    let benefits: [OnboardingBenefit]
}

@MainActor
struct OnboardingView: View {
    let onFinished: () -> Void
    @EnvironmentObject private var prefs: UserPrefs
    @State private var index = 0

    private let pages = [
        OnboardingPage(symbol: nil, title: "Scan paper into clean PDFs", benefits: [
            OnboardingBenefit(icon: "viewfinder", title: "Auto edges", text: "Finds the page and crops it for you"),
            OnboardingBenefit(icon: "text.viewfinder", title: "Text from pictures", text: "Copy or share the words in a photo"),
            OnboardingBenefit(icon: "lock", title: "Sign and protect", text: "Signature, watermark and PDF password"),
        ]),
        OnboardingPage(symbol: "slider.horizontal.3", title: "Edit & export", benefits: [
            OnboardingBenefit(icon: "camera.filters", title: "Five filters", text: "Original, grayscale, colour and two black and white looks"),
            OnboardingBenefit(icon: "rotate.right", title: "Rotate pages", text: "Turn any page the right way up"),
            OnboardingBenefit(icon: "square.and.arrow.up", title: "PDF or JPG", text: "Share a whole document or its pages"),
        ]),
        OnboardingPage(symbol: "qrcode", title: "OCR & QR tools", benefits: [
            OnboardingBenefit(icon: "text.viewfinder", title: "Text (OCR)", text: "Recognise text, then copy or share it"),
            OnboardingBenefit(icon: "qrcode", title: "QR codes", text: "Scan, copy, share or open links"),
            OnboardingBenefit(icon: "iphone", title: "On this iPhone", text: "No account, no server, no ads"),
        ]),
    ]

    private var isLast: Bool { index == pages.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            pager
            dots
                .padding(.top, 12)
            Button {
                if isLast {
                    finish()
                } else {
                    withAnimation { index += 1 }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(isLast ? "Get started" : "Next")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .bold))
                }
            }
            .buttonStyle(PrimaryButtonStyle(height: 54, radius: 18))
            .padding(.horizontal, Metrics.side)
            .padding(.top, 20)
            .accessibilityLabel(isLast ? "Get started" : "Next")
            .accessibilityIdentifier("onboardingNext")
            Button("Skip") { finish() }
                .buttonStyle(QuietButtonStyle())
                .padding(.top, 4)
                .padding(.bottom, 8)
                .accessibilityIdentifier("onboardingSkip")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.page.ignoresSafeArea())
    }

    private var pager: some View {
        TabView(selection: $index) {
            ForEach(0..<pages.count, id: \.self) { number in
                pageView(pages[number])
                    .tag(number)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    private func pageView(_ page: OnboardingPage) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                OnboardingArt(symbol: page.symbol)
                Text(page.title)
                    .font(Typo.screenTitle)
                    .tracking(-0.5)
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
                    .padding(.top, 24)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 8) {
                    ForEach(page.benefits) { benefit in
                        benefitRow(benefit)
                    }
                }
                .padding(.top, 20)
            }
            .padding(.horizontal, Metrics.side)
            .padding(.top, 12)
            .padding(.bottom, 8)
        }
    }

    private func benefitRow(_ benefit: OnboardingBenefit) -> some View {
        HStack(spacing: 12) {
            IconTile(systemName: benefit.icon, side: 40, radius: 13, iconSize: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(benefit.title)
                    .font(Typo.rowTitle)
                    .foregroundStyle(Palette.ink)
                Text(benefit.text)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 60)
        .cardSurface(radius: 18)
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(0..<pages.count, id: \.self) { number in
                Capsule()
                    .fill(number == index ? Palette.blue : Palette.faint)
                    .frame(width: number == index ? 22 : 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }

    private func finish() {
        onFinished()
        prefs.setOnboardingDone()
    }
}

/// The picture at the top of an onboarding page, on the design's light blue panel (350 x 250).
struct OnboardingArt: View {
    let symbol: String?

    var body: some View {
        Canvas { context, size in
            let scale: CGFloat = size.width / 350
            var ctx = context
            ctx.scaleBy(x: scale, y: scale)
            ctx.fill(Path(ellipseIn: CGRect(x: -10, y: 140, width: 140, height: 140)), with: .color(Palette.blueMist))
            ctx.fill(Path(ellipseIn: CGRect(x: 264, y: -6, width: 92, height: 92)), with: .color(Palette.blueMist))
            if symbol == nil {
                OnboardingDrawing.drawSheet(ctx)
                OnboardingDrawing.drawPhone(ctx)
            }
        }
        .aspectRatio(350.0 / 250.0, contentMode: .fit)
        .overlay {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 64, weight: .regular))
                    .foregroundStyle(Palette.blueDark)
                    .frame(width: 132, height: 132)
                    .background(Palette.page, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
        .background(Palette.blueLight)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Draws the design's scanner picture. Not a view, so the canvas can call it from anywhere.
enum OnboardingDrawing {
    private static func line(_ fromX: CGFloat, _ y: CGFloat, _ toX: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: fromX, y: y))
        path.addLine(to: CGPoint(x: toX, y: y))
        return path
    }

    private static func pen(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }

    /// The paper sheet, turned a little to the left.
    static func drawSheet(_ base: GraphicsContext) {
        var ctx = base
        ctx.translateBy(x: 115, y: 135)
        ctx.rotate(by: .degrees(-8))
        ctx.translateBy(x: -115, y: -135)
        let sheet = Path(roundedRect: CGRect(x: 50, y: 50, width: 130, height: 170), cornerRadius: 8)
        ctx.fill(sheet, with: .color(Color.white))
        ctx.stroke(sheet, with: .color(Color(hex: 0x93C5FD)), lineWidth: 2)
        ctx.stroke(line(66, 76, 126), with: .color(Palette.ink), style: pen(6))
        let rows: [(CGFloat, CGFloat)] = [(100, 164), (116, 164), (132, 136), (156, 164), (172, 164), (188, 120)]
        for row in rows {
            ctx.stroke(line(66, row.0, row.1), with: .color(Palette.faint), style: pen(4))
        }
    }

    /// The phone that scans a page: frame corners, scan line and shutter.
    static func drawPhone(_ ctx: GraphicsContext) {
        ctx.fill(Path(roundedRect: CGRect(x: 176, y: 24, width: 124, height: 204), cornerRadius: 24), with: .color(Palette.ink))
        ctx.fill(Path(roundedRect: CGRect(x: 184, y: 34, width: 108, height: 184), cornerRadius: 16), with: .color(Palette.nightCard))
        ctx.fill(Path(roundedRect: CGRect(x: 204, y: 62, width: 68, height: 94), cornerRadius: 4), with: .color(Color.white))
        ctx.stroke(line(214, 78, 244), with: .color(Palette.ink), style: pen(4))
        let rows: [(CGFloat, CGFloat)] = [(92, 262), (102, 262), (112, 248), (128, 262), (138, 242)]
        for row in rows {
            ctx.stroke(line(214, row.0, row.1), with: .color(Palette.faint), style: pen(3))
        }
        var corners = Path()
        corners.move(to: CGPoint(x: 196, y: 70))
        corners.addLine(to: CGPoint(x: 196, y: 54))
        corners.addLine(to: CGPoint(x: 212, y: 54))
        corners.move(to: CGPoint(x: 264, y: 54))
        corners.addLine(to: CGPoint(x: 280, y: 54))
        corners.addLine(to: CGPoint(x: 280, y: 70))
        corners.move(to: CGPoint(x: 280, y: 148))
        corners.addLine(to: CGPoint(x: 280, y: 164))
        corners.addLine(to: CGPoint(x: 264, y: 164))
        corners.move(to: CGPoint(x: 212, y: 164))
        corners.addLine(to: CGPoint(x: 196, y: 164))
        corners.addLine(to: CGPoint(x: 196, y: 148))
        ctx.stroke(corners, with: .color(Palette.blueSky), style: pen(4))
        ctx.stroke(line(194, 109, 282), with: .color(Palette.blue), style: pen(3))
        ctx.fill(Path(ellipseIn: CGRect(x: 225, y: 181, width: 26, height: 26)), with: .color(Color.white))
        ctx.fill(Path(ellipseIn: CGRect(x: 229, y: 185, width: 18, height: 18)), with: .color(Palette.blue))
    }
}
