import SwiftUI

@MainActor
struct SettingsView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var router: AppRouter
    @AppStorage(ReaderSettings.sizeKey) private var size = ReaderSettings.defaultSize
    @AppStorage(ReaderSettings.wordKey) private var highlightWord = true
    @State private var usedSpace = ""
    @State private var showSpeed = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(eyebrow: "EarPages", title: "Settings") { ProCrown() }
                KitSheet {
                    proCard
                    KitSectionTitle("Listening")
                    listening
                    KitSectionTitle("Reading along")
                    reading
                    KitSectionTitle("About")
                    about
                }
            }
            .padding(.bottom, 12)
        }
        .sheet(isPresented: $showSpeed) { SpeedSheet() }
        .task {
            let folder = library.baseDir
            let bytes = await Task.detached { LibraryStore.size(of: folder) }.value
            usedSpace = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    @ViewBuilder
    private var proCard: some View {
        if pro.isPro {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crown.fill")
                Text("EarPages Pro is active").font(.headline)
            }
            .kitCard()
        } else {
            Button { router.show(.paywall) } label: {
                HStack(spacing: 12) {
                    KitIconBox(systemName: "crown.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("EarPages Pro").font(.headline).foregroundStyle(Color.primary)
                        Text("Unlimited books, all speeds").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    chevron
                }
                .kitCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settingsPro")
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary).accessibilityHidden(true)
    }

    private var listening: some View {
        VStack(spacing: 0) {
            Button { showSpeed = true } label: {
                line("gauge.with.needle", "Speed") { Text(SpeedCurve.label(player.effectiveSpeed)); chevron }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settingsSpeed")
            Divider()
            Button { router.tab = .voices } label: {
                line("waveform", "Voice") { Text(player.voice?.name ?? "Automatic").lineLimit(1); chevron }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settingsVoice")
        }
        .kitCard()
    }

    private var reading: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The voice reads and the page follows.")
                .font(.system(size: UIFontMetrics(forTextStyle: .body).scaledValue(for: CGFloat(size)), design: .serif))
                .frame(maxWidth: .infinity, alignment: .leading)
            Slider(value: $size, in: ReaderSettings.sizes, step: 2) {
                Text("Text size")
            } minimumValueLabel: {
                Image(systemName: "textformat.size.smaller")
            } maximumValueLabel: {
                Image(systemName: "textformat.size.larger")
            }
            .accessibilityIdentifier("sizeSlider")
            Divider()
            Toggle("Highlight each word", isOn: $highlightWord)
                .tint(Kit.blue)
                .accessibilityIdentifier("wordToggle")
        }
        .kitCard()
    }

    private var about: some View {
        VStack(spacing: 0) {
            line("lock.fill", "Your files stay on this iPhone") { EmptyView() }
            Divider()
            line("internaldrive", "Library size") { Text(usedSpace) }
            Divider()
            Button {
                Task {
                    await pro.restore()
                    router.toast = pro.isPro ? "EarPages Pro is active" : "No purchase found"
                }
            } label: {
                line("arrow.clockwise", "Restore purchases") { chevron }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settingsRestore")
            Divider()
            Link(destination: AppLinks.privacy) { line("hand.raised.fill", "Privacy policy") { chevron } }
                .buttonStyle(.plain)
            Divider()
            Link(destination: AppLinks.terms) { line("doc.plaintext", "Terms of use") { chevron } }
                .buttonStyle(.plain)
            Divider()
            line("info.circle", "Version") { Text(version) }
        }
        .kitCard()
    }

    private func line<Trailing: View>(_ icon: String, _ title: String,
                                      @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 34)
            Text(title).font(.body).foregroundStyle(Color.primary)
            Spacer(minLength: 8)
            HStack(spacing: 8) { trailing() }.font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
