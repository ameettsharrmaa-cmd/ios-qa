import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct DocxEditorApp: App {
    @StateObject private var library = DocumentLibrary()
    @StateObject private var pro = ProStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(pro)
                .task { await pro.load() }
                .onOpenURL { url in Task { await pro.settle(); library.incoming = url } }
        }
    }
}

extension UTType {
    /// Word .docx. Declared by the system; the fallbacks keep this non-optional.
    static let docxDocument: UTType = UTType("org.openxmlformats.wordprocessingml.document")
        ?? UTType(filenameExtension: "docx")
        ?? .data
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

@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

/// A capsule message that slides in from the top. Pair with `flash` helpers in views.
struct ToastModifier: ViewModifier {
    /// How long a toast stays up. UI tests (`-uiTesting`) keep it longer so slow CI simulators can still read it.
    static var duration: Double {
        ProcessInfo.processInfo.arguments.contains("-uiTesting") ? 10 : 3
    }

    let message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let message {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("toast")
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: message)
    }
}

extension View {
    func toast(_ message: String?) -> some View { modifier(ToastModifier(message: message)) }
}

enum Bytes {
    static func string(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}
