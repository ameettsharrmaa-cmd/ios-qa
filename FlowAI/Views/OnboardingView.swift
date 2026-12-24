import SwiftUI

/// Three intro pictures, then microphone + speech permission and keyboard tips.
@MainActor
struct OnboardingView: View {
    let onFinish: () -> Void
    @EnvironmentObject var dictation: DictationController
    @State private var page = 0
    @State private var permissionsAsked = false
    @State private var granted = false

    private struct Page {
        let title: String
        let text: String
    }

    private let pages = [
        Page(title: "Speak, don't type",
             text: "Talk the way you think. SayNeat transcribes as you speak, on your iPhone whenever it's supported."),
        Page(title: "Polished in a second",
             text: "Ums, false starts and \"no wait\" corrections disappear. Punctuation, capitals and lists are fixed for you."),
        Page(title: "Paste it anywhere",
             text: "Your text is copied automatically. Add the SayNeat Keyboard in Settings › General › Keyboard to insert recent dictations in any app."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { i in
                    OnboardingArt(page: i)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tag(i)
                        .accessibilityIdentifier("onboardingPage\(i)")
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(minHeight: 180)
            .padding(.bottom, 28)
            sheet.layoutPriority(1) // words and buttons first, the picture takes the rest
        }
        .background(Kit.gradient.ignoresSafeArea())
    }

    private var sheet: some View {
        VStack(spacing: 18) {
            dots
            ViewThatFits(in: .vertical) {
                words
                ScrollView { words }
            }
            buttons
        }
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
                .fill(Kit.page)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(pages.indices, id: \.self) { i in
                Capsule()
                    .fill(i == page ? Kit.blue : Kit.blue.opacity(0.25))
                    .frame(width: i == page ? 24 : 8, height: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page + 1) of \(pages.count)")
    }

    private var words: some View {
        VStack(spacing: 10) {
            Text(pages[page].title).font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text(pages[page].text).font(.body).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            if page < pages.count - 1 {
                Button { withAnimation { page += 1 } } label: { Text("Continue") }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("onboardingNext")
            } else {
                if permissionsAsked {
                    Text(granted ? "You're all set." : "You can allow access later in Settings › SayNeat.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button { Task { await askPermissions() } } label: { Text("Allow Microphone & Speech") }
                        .buttonStyle(KitPrimaryButtonStyle())
                        .accessibilityIdentifier("onboardingPermissions")
                }
                Button { onFinish() } label: { Text("Get Started") }
                    .buttonStyle(KitSecondaryButtonStyle())
                    .accessibilityIdentifier("onboardingDone")
            }
        }
    }

    private func askPermissions() async {
        if dictation.transcriber.isMock {
            granted = true
        } else {
            granted = await LiveTranscriber.requestPermissions()
        }
        permissionsAsked = true
    }
}

/// White-on-blue pictures: talking, messy to neat, and the keyboard.
private struct OnboardingArt: View {
    let page: Int

    var body: some View {
        picture
            .padding(.horizontal, 28)
            .dynamicTypeSize(.large) // part of the drawing, so it keeps its size
            .accessibilityHidden(true)
    }

    @ViewBuilder private var picture: some View {
        switch page {
        case 0: talking
        case 1: tidying
        default: MiniKeyboard().shadow(color: .black.opacity(0.2), radius: 16, y: 8)
        }
    }

    private var talking: some View {
        VStack(spacing: 26) {
            Image(systemName: "mic.fill")
                .font(.system(size: 48, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .frame(width: 112, height: 112)
                .background(Color.white, in: Circle())
                .padding(16)
                .background(Color.white.opacity(0.22), in: Circle())
            KitWaveform(levels: KitWaveform.shape(31, seed: 5))
                .frame(maxWidth: 250)
                .frame(height: 54)
        }
    }

    private var tidying: some View {
        MessyNeatCard(raw: "um can we meet at 5 no wait 6", neat: TextCleaner.clean("um can we meet at 5 no wait 6"))
            .frame(maxWidth: 320)
            .shadow(color: .black.opacity(0.15), radius: 16, y: 8)
    }
}
