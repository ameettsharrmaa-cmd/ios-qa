import SwiftUI
import UIKit

@main
struct PlantIDApp: App {
    @StateObject private var garden = GardenStore()
    @StateObject private var pro = ProStore()
    @StateObject private var limiter = DailyLimiter()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(garden)
                .environmentObject(pro)
                .environmentObject(limiter)
                .task { await pro.load() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        limiter.refresh()
                        garden.catchUp()
                        // Before the purchases are read, a Pro user's reminders would be cancelled.
                        Task {
                            await pro.settle()
                            garden.rescheduleReminders(isPro: pro.isPro)
                        }
                    }
                }
                .onChange(of: pro.isPro) { _, isPro in garden.rescheduleReminders(isPro: isPro) }
        }
    }
}

/// Launch arguments used by UI tests and simulator QA.
enum LaunchArgs {
    static var all: [String] { ProcessInfo.processInfo.arguments }
    static var resetData: Bool { all.contains("-resetData") }
    static var sampleData: Bool { all.contains("-sampleData") }
    static var mockAPI: Bool { all.contains("-mockAPI") }
    /// Debug only: every identification fails as if there was no internet connection.
    static var mockOffline: Bool { all.contains("-mockOffline") }
}

/// Colours that carry a meaning. Everything else uses `Kit` (white + blue).
enum Theme {
    /// Only for plants themselves (photo placeholders), never for buttons or frames.
    static let leaf = Color(red: 0.133, green: 0.773, blue: 0.369)      // #22C55E
    static let danger = Color(red: 0.863, green: 0.149, blue: 0.149)    // #DC2626
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor
enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

/// A short message that slides in at the top and hides itself.
struct ToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let message {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Kit.blue)
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityIdentifier("toast")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: message) {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    withAnimation { self.message = nil }
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }
}

/// Toolbar crown that opens the paywall (or shows a PRO badge).
struct CrownButton: View {
    @EnvironmentObject var pro: ProStore
    @Binding var showPaywall: Bool

    var body: some View {
        Button { showPaywall = true } label: {
            Label(pro.isPro ? "Pro" : "Go Pro", systemImage: "crown.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(Kit.blue)
        }
        .accessibilityLabel(pro.isPro ? "Pro" : "Go Pro")
        .accessibilityIdentifier("crownButton")
    }
}
