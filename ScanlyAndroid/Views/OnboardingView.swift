import SwiftUI

private struct OnboardingPage {
    let icon: String
    let title: String
    let text: String
}

@MainActor
struct OnboardingView: View {
    let onFinished: () -> Void
    @EnvironmentObject private var prefs: UserPrefs
    @State private var index = 0

    private let pages = [
        OnboardingPage(icon: "plus.circle.fill", title: "Scan anything",
                       text: "Capture documents with automatic edge detection, cropping and batch scanning."),
        OnboardingPage(icon: "pencil", title: "Edit & export",
                       text: "Apply filters, rotate pages and export polished PDFs ready to share."),
        OnboardingPage(icon: "magnifyingglass", title: "OCR & QR tools",
                       text: "Extract text from images and scan QR codes — all on-device."),
    ]

    private var isLast: Bool { index == pages.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip") { finish() }
                    .buttonStyle(PlainTextButtonStyle())
                    .accessibilityIdentifier("onboardingSkip")
            }
            .padding(8)
            pager
            dots
            Button(isLast ? "Get started" : "Next") {
                if isLast {
                    finish()
                } else {
                    withAnimation { index += 1 }
                }
            }
            .buttonStyle(WideFilledButtonStyle())
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
            .accessibilityIdentifier("onboardingNext")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface.ignoresSafeArea())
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
        VStack(spacing: 0) {
            Image(systemName: page.icon)
                .font(.system(size: 80))
                .foregroundStyle(Palette.brandBlue)
                .frame(width: 96, height: 96)
                .padding(.bottom, 32)
                .accessibilityHidden(true)
            Text(page.title)
                .font(Typo.headlineMedium)
                .foregroundStyle(Palette.onSurface)
                .multilineTextAlignment(.center)
            Text(page.text)
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.top, 16)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dots: some View {
        HStack(spacing: 8) {
            ForEach(0..<pages.count, id: \.self) { number in
                Circle()
                    .fill(number == index ? Palette.brandBlue : Palette.surfaceVariant)
                    .frame(width: number == index ? 10 : 8, height: number == index ? 10 : 8)
            }
        }
        .padding(16)
        .accessibilityHidden(true)
    }

    private func finish() {
        onFinished()
        prefs.setOnboardingDone()
    }
}

/// A filled button that takes the whole width.
struct WideFilledButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.labelLarge)
            .foregroundStyle(enabled ? Palette.onPrimary : Palette.onSurface.opacity(0.38))
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(enabled ? Palette.brandBlue : Palette.onSurface.opacity(0.12), in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule())
    }
}
