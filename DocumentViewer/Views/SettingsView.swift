import SwiftUI

/// `SettingsScreen.kt`. As in the Android app the three values live only as long as the screen is open,
/// and nothing else reads them.
@MainActor
struct SettingsView: View {
    @EnvironmentObject private var router: AppRouter

    @State private var autoSave = true
    @State private var cloudSync = true
    @State private var theme = "System"

    static let themes = ["Light", "Dark", "System"]

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Settings", onBack: { router.pop() }) { EmptyView() }
            ScrollView {
                VStack(spacing: 12) {
                    switchCard(title: "Auto-save", subtitle: "Save automatically", isOn: $autoSave, id: "autoSaveSwitch")
                    switchCard(title: "Cloud Sync", subtitle: "Sync to Google Drive", isOn: $cloudSync, id: "cloudSyncSwitch")
                    themeCard
                    versionCard
                }
                .padding(16)
            }
        }
        .screenFrame()
    }

    private func switchCard(title: String, subtitle: String, isOn: Binding<Bool>, id: String) -> some View {
        SurfaceCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Typo.titleSmall)
                        .foregroundStyle(Palette.onSurface)
                    Text(subtitle)
                        .font(Typo.bodySmall)
                        .foregroundStyle(Palette.onSurfaceVariant)
                }
                Spacer()
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .tint(Palette.primary)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier(id)
            }
            .padding(16)
        }
    }

    private var themeCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Theme")
                    .font(Typo.titleSmall)
                    .foregroundStyle(Palette.onSurface)
                Menu {
                    ForEach(SettingsView.themes, id: \.self) { option in
                        Button(option) { theme = option }
                    }
                } label: {
                    NamedMenuLabel(name: "Theme, \(theme)") {
                        DropdownField(value: theme)
                    }
                }
                .accessibilityLabel("Theme, \(theme)")
                .accessibilityIdentifier("themeMenu")
            }
            .padding(16)
        }
    }

    private var versionCard: some View {
        SurfaceCard {
            HStack {
                Text("App Version")
                    .font(Typo.titleSmall)
                    .foregroundStyle(Palette.onSurface)
                Spacer()
                Text(AppBuildConfig.versionName)
                    .font(Typo.labelSmall)
                    .foregroundStyle(Palette.onSurface)
                    .accessibilityIdentifier("appVersion")
            }
            .padding(16)
        }
    }
}
