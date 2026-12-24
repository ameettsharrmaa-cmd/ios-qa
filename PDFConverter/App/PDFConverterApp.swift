import SwiftUI
import UIKit

@main
struct PDFConverterApp: App {
    @StateObject private var history = HistoryStore()
    @StateObject private var pro = ProStore()
    @StateObject private var usage = UsageLimiter()

    init() { InputFiles.clearOld() }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(history)
                .environmentObject(pro)
                .environmentObject(usage)
                .task { await pro.load() }
        }
    }
}

/// Navigation destinations of the single NavigationStack.
enum Route: Hashable {
    case converter(ConverterKind, URL?)
    case history
    case result(UUID)
}

@MainActor
final class Router: ObservableObject {
    @Published var path: [Route] = []
    @Published var toast: String?

    func flash(_ message: String) {
        withAnimation { toast = message }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation { self?.toast = nil }
        }
    }
}

struct ToastView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("toast")
    }
}

enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

enum Bytes {
    static func string(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}

/// Copies files picked with `fileImporter` (or received via "Open in") into a private temp folder,
/// so they stay readable after the security scope ends.
enum InputFiles {
    /// Removes the copies left from earlier runs. Only call at launch, before any file is opened.
    static func clearOld() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("Inputs", isDirectory: true))
    }

    /// Copies the picked files, and tells which ones couldn't be read.
    static func importCopies(_ urls: [URL]) -> (copies: [URL], problem: String?) {
        var copies: [URL] = []
        var failed: [String] = []
        for url in urls {
            if let copy = importCopy(url) { copies.append(copy) } else { failed.append("“\(url.lastPathComponent)”") }
        }
        guard !failed.isEmpty else { return (copies, nil) }
        return (copies, "\(failed.joined(separator: ", ")) couldn't be opened. If it is in iCloud, check your connection and try again.")
    }

    static func importCopy(_ url: URL) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Inputs", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch {
            return nil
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
