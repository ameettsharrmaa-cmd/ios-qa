import SwiftUI
import UIKit

/// Live input meter: bars from 0…1 levels, newest on the right.
struct FlowWaveform: View {
    let levels: [Float]

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 3) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(Kit.gradient)
                        .frame(width: 4, height: max(4, CGFloat(level) * geo.size.height))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Small capsule message at the top, clear of the buttons and tiles below.
struct ToastModifier: ViewModifier {
    @Binding var message: String?

    /// 3 s for people; longer under the UI-test launch args so slow CI simulators can read it.
    static let durationNanos: UInt64 = ProcessInfo.processInfo.arguments.contains("-mockSpeech") ? 12_000_000_000 : 3_000_000_000

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let message {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .foregroundStyle(Color.primary)
                    .background(Kit.card, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("toast")
                    .task(id: message) {
                        try? await Task.sleep(nanoseconds: ToastModifier.durationNanos)
                        withAnimation { self.message = nil }
                    }
            }
        }
        .animation(.spring(duration: 0.3), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View {
        modifier(ToastModifier(message: message))
    }
}

/// Weekly free-words ring.
struct UsageMeter: View {
    let used: Int
    let resetDate: Date

    private var fraction: Double { min(1, Double(used) / Double(WordAllowance.weeklyLimit)) }

    var body: some View {
        HStack(spacing: 14) {
            ring
            VStack(alignment: .leading, spacing: 3) {
                Text("\(used.formatted()) of \(WordAllowance.weeklyLimit.formatted()) free words this week")
                    .font(.subheadline.weight(.semibold))
                Text("Resets \(resetDate.formatted(.dateTime.weekday(.wide).month().day()))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("usageMeter")
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(Kit.tint, lineWidth: 7)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(Kit.blue, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "textformat").font(.system(size: 14, weight: .semibold)).foregroundStyle(Kit.blue)
        }
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
    }
}

/// Multi-line text editor sheet used for editing results.
struct EditTextSheet: View {
    let title: String
    @State var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .focused($focused)
                .onAppear {
                    focused = true
                    DictationLaunch.shared.isTyping = true
                }
                .onDisappear { DictationLaunch.shared.isTyping = false }
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("editText")
                .padding(12)
                .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                .padding(16)
                .background(Kit.page.ignoresSafeArea())
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            onSave(text.trimmingCharacters(in: .whitespacesAndNewlines))
                            dismiss()
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("saveEdit")
                    }
                }
        }
    }
}

enum Clipboard {
    static func copy(_ text: String) {
        UIPasteboard.general.string = text
    }
}
