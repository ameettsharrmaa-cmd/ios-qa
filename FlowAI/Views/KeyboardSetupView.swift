import SwiftUI
import UIKit

/// Picture guide for turning the SayNeat Keyboard on, plus a field to try it in.
@MainActor
struct KeyboardSetupView: View {
    @State private var tryText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                tip
                KitSectionTitle("Turn it on")
                steps
                openSettings
                whyCard
                KitSectionTitle("Try it here")
                TextField("Switch to SayNeat Keyboard and tap a dictation", text: $tryText, axis: .vertical)
                    .accessibilityIdentifier("keyboardTryField")
                    .frame(minHeight: 44)
                    .kitCard()
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("SayNeat Keyboard")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var tip: some View {
        VStack(alignment: .leading, spacing: 12) {
            flow
            Text("Open SayNeat to dictate").font(.headline)
            Text("iOS doesn't let keyboards use the microphone. Dictate in SayNeat and your polished text waits in the SayNeat Keyboard, ready to insert in any app with one tap.")
                .font(.subheadline)
                .opacity(0.92)
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("keyboardTip")
    }

    /// Microphone → keyboard → message.
    private var flow: some View {
        HStack(spacing: 10) {
            flowIcon("mic.fill")
            Image(systemName: "arrow.right").font(.system(size: 14, weight: .bold))
            flowIcon("keyboard")
            Image(systemName: "arrow.right").font(.system(size: 14, weight: .bold))
            flowIcon("message.fill")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .accessibilityHidden(true)
    }

    private func flowIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 22, weight: .semibold))
            .frame(width: 56, height: 56)
            .background(Color.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private var steps: some View {
        GuideStep(number: 1, text: "Open Settings › General › Keyboard › Keyboards.") {
            VStack(spacing: 6) {
                MiniSettingsRow(title: "General", accessory: .chevron)
                MiniSettingsRow(title: "Keyboard", accessory: .chevron)
                MiniSettingsRow(title: "Keyboards", accessory: .chevron, highlighted: true)
            }
        }
        GuideStep(number: 2, text: "Tap Add New Keyboard… and choose SayNeat.") {
            VStack(spacing: 6) {
                MiniSettingsRow(title: "Add New Keyboard…", accessory: .chevron)
                MiniSettingsRow(title: "SayNeat", accessory: .plus, highlighted: true)
            }
        }
        GuideStep(number: 3, text: "Tap SayNeat and turn on Allow Full Access.") {
            VStack(spacing: 6) {
                MiniSettingsRow(title: "SayNeat", accessory: .chevron)
                MiniSettingsRow(title: "Allow Full Access", accessory: .switchOn)
            }
        }
        GuideStep(number: 4, text: "In any app, hold or tap the globe key and pick SayNeat. Tap a dictation to insert it.") {
            MiniKeyboard()
        }
    }

    private var openSettings: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        } label: {
            Label("Open Settings", systemImage: "gear")
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .accessibilityIdentifier("openSettingsButton")
    }

    private var whyCard: some View {
        HStack(alignment: .top, spacing: 12) {
            KitIconBox(systemName: "lock.shield", solid: false, size: 42)
            VStack(alignment: .leading, spacing: 5) {
                Text("Why Full Access?").font(.headline)
                Text("Full Access lets the keyboard read the dictations SayNeat saves in its shared App Group folder on your iPhone. The keyboard has no network code, never sends anything and never records what you type.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .kitCard()
    }
}

/// Numbered step with a drawing above its sentence.
private struct GuideStep<Art: View>: View {
    let number: Int
    let text: String
    let art: Art

    init(number: Int, text: String, @ViewBuilder art: () -> Art) {
        self.number = number
        self.text = text
        self.art = art()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            art
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(Kit.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 12) {
                Text("\(number)")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Kit.gradient, in: Circle())
                Text(text).font(.subheadline)
            }
            .accessibilityElement(children: .combine)
        }
        .kitCard()
    }
}
