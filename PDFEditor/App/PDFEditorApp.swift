import SwiftUI
import UIKit

@main
struct PDFEditorApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var pro = ProStore()
    @Environment(\.scenePhase) private var scenePhase

    #if DEBUG
    init() { HangLog.startIfAsked() }
    #endif

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .environmentObject(pro)
                .task { await pro.load() }
                // A plan or a pass can end while the app waits in the background.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await pro.refreshEntitlement() } }
                }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ExportFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

enum Bytes {
    static func string(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    static func text(_ n: Int64) -> String { string(n) }
}

@MainActor
enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

/// A short message that slides in at the top and hides itself.
struct ToastModifier: ViewModifier {
    /// How long a message stays. Screen tests on slow Macs ask for longer with `-longToasts`, or the message
    /// is gone before they can look at it.
    static let stay: UInt64 = ProcessInfo.processInfo.arguments.contains("-longToasts") ? 9_000_000_000 : 3_200_000_000
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let message {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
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
                .allowsHitTesting(false) // never block the toolbar buttons under it
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: message) {
                    // Stopped early means that a newer message took over: that one must stay.
                    guard (try? await Task.sleep(nanoseconds: ToastModifier.stay)) != nil else { return }
                    if self.message == message { withAnimation { self.message = nil } }
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }
}
