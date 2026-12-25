import SwiftUI

@main
struct MileLogApp: App {
    @StateObject private var store = TripStore()
    @StateObject private var pro = ProStore()
    @StateObject private var tracker = DriveTracker()

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(store)
                .environmentObject(pro)
                .environmentObject(tracker)
                .task { await pro.load() }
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

enum Show {
    static func miles(_ m: Double) -> String { m.formatted(.number.precision(.fractionLength(1))) + " mi" }
    static func money(_ v: Double) -> String { v.formatted(.currency(code: "USD")) }
    /// A rate in dollars per mile as cents, e.g. 72.5¢.
    static func cents(_ rate: Double) -> String { (rate * 100).formatted(.number.precision(.fractionLength(0...1))) + "¢" }
}
