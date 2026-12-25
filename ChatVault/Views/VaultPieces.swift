import SwiftUI

private struct CVHeroBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Scrolling page: blue hero with a white sheet over its bottom edge. Once the hero has scrolled away a
/// blue strip stays behind the status bar, so the clock never sits on top of cards.
struct CVHeroPage<Hero: View, Content: View>: View {
    let hero: Hero
    let content: Content
    @State private var heroGone = false

    init(@ViewBuilder hero: () -> Hero, @ViewBuilder content: () -> Content) {
        self.hero = hero()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero.background(heroReader)
                KitSheet { content }
            }
            .padding(.bottom, 20)
        }
        .coordinateSpace(name: "cvHeroPage")
        .scrollDismissesKeyboard(.immediately)
        .onPreferenceChange(CVHeroBottomKey.self) { bottom in heroGone = bottom < 30 }
        .background(Kit.page.ignoresSafeArea())
        .overlay(alignment: .top) {
            if heroGone {
                Color.clear.frame(height: 0).background(Kit.blue, ignoresSafeAreaEdges: .top)
            }
        }
    }

    private var heroReader: some View {
        GeometryReader { geo in
            Color.clear.preference(key: CVHeroBottomKey.self, value: geo.frame(in: .named("cvHeroPage")).maxY)
        }
    }
}

/// The app's emblem: a round vault door with a wheel and chat bubbles in the middle. White, for blue backgrounds.
struct VaultDoor: View {
    var size: CGFloat = 108
    /// Symbol in the middle of the wheel.
    var symbol = "bubble.left.and.bubble.right.fill"
    /// Turns the wheel a little, as if the door was open.
    var isOpen = false

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.16))
            Circle().stroke(Color.white.opacity(0.95), lineWidth: size * 0.05).padding(size * 0.025)
            ForEach(0..<12, id: \.self) { i in
                Circle()
                    .fill(Color.white.opacity(0.9))
                    .frame(width: size * 0.05, height: size * 0.05)
                    .offset(y: -size * 0.40)
                    .rotationEffect(.degrees(Double(i) * 30))
            }
            wheel.rotationEffect(.degrees(isOpen ? 30 : 0))
            Circle().fill(Color.white).frame(width: size * 0.46, height: size * 0.46)
            Image(systemName: symbol)
                .font(.system(size: size * 0.19, weight: .semibold))
                .foregroundStyle(Kit.blue)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var wheel: some View {
        ForEach(0..<3, id: \.self) { i in
            Capsule()
                .fill(Color.white)
                .frame(width: size * 0.06, height: size * 0.68)
                .rotationEffect(.degrees(Double(i) * 60))
        }
    }
}

/// Blue progress card shown while a chat is being put in the vault.
struct ImportingCard: View {
    var body: some View {
        VStack(spacing: 14) {
            VaultDoor(size: 84, isOpen: true)
            Text("Importing chat…").font(.headline).foregroundStyle(.white)
            ProgressView().tint(.white)
        }
        .padding(28)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
        .accessibilityElement(children: .combine)
    }
}

/// A Pro-only place: icon, one line and the button to the plans.
struct ProGate: View {
    let systemName: String
    let title: String
    let message: String
    let buttonID: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            KitEmpty(systemName: systemName, title: title, message: message)
            Button(action: action) { Label("See Pro Plans", systemImage: "crown.fill") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier(buttonID)
        }
    }
}

// MARK: Import guide drawings

/// Small drawn phone screens for the "how to export" steps. No real app is shown.
struct GuideArt: View {
    let step: Int

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Kit.line).frame(width: 26, height: 5).padding(.top, 7).padding(.bottom, 6)
            screen
            Spacer(minLength: 0)
        }
        .frame(width: 92, height: 128)
        .background(Kit.page)
        .clipShape(shape)
        .overlay(shape.stroke(Kit.blue.opacity(0.35), lineWidth: 2))
        .accessibilityHidden(true)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }

    @ViewBuilder private var screen: some View {
        switch step {
        case 0: chatScreen
        case 1: headerScreen
        case 2: listScreen
        default: shareScreen
        }
    }

    private func bar(_ width: CGFloat, _ height: CGFloat = 7, strong: Bool = false) -> some View {
        Capsule().fill(strong ? Kit.blue : Kit.blue.opacity(0.18)).frame(width: width, height: height)
    }

    private var chatScreen: some View {
        VStack(spacing: 7) {
            HStack { bar(44, 15); Spacer(minLength: 0) }
            HStack { Spacer(minLength: 0); bar(50, 15, strong: true) }
            HStack { bar(56, 15); Spacer(minLength: 0) }
            HStack { Spacer(minLength: 0); bar(34, 15, strong: true) }
        }
        .padding(.horizontal, 10)
    }

    private var headerScreen: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Kit.blue).frame(width: 18, height: 18)
                bar(36, 8, strong: true)
            }
            .padding(7)
            .overlay(Capsule().stroke(Kit.sky, lineWidth: 2))
            HStack { bar(44, 13); Spacer(minLength: 0) }
            HStack { bar(56, 13); Spacer(minLength: 0) }
        }
        .padding(.horizontal, 8)
    }

    private var listScreen: some View {
        VStack(spacing: 8) {
            HStack { bar(50); Spacer(minLength: 0) }
            HStack { bar(38); Spacer(minLength: 0) }
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                Capsule().fill(Color.white).frame(width: 32, height: 6)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(height: 26)
            .background(Kit.blue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack { bar(46); Spacer(minLength: 0) }
        }
        .padding(.horizontal, 9)
    }

    private var shareScreen: some View {
        VStack(spacing: 9) {
            bar(40)
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 6).fill(Kit.blue.opacity(0.18)).frame(width: 20, height: 20)
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                RoundedRectangle(cornerRadius: 6).fill(Kit.blue.opacity(0.18)).frame(width: 20, height: 20)
            }
            HStack(spacing: 6) {
                Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(Kit.blue)
                bar(40)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 6)
        .padding(.top, 10)
    }
}
