import SwiftUI
import UIKit

/// The coloured app bar at the top of a screen (Material TopAppBar): back arrow, title, action icons.
@MainActor
struct TopBar<Actions: View>: View {
    let title: String
    var color: Color = Pal.docxBlue
    var titleSize: CGFloat = 20
    var titleWeight: Font.Weight = .regular
    var titleID: String = "screenTitle"
    var onBack: (() -> Void)?
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 0) {
            if let onBack {
                BarIcon(symbol: "arrow.backward", label: "Back", id: "backButton", action: onBack)
            } else {
                Spacer().frame(width: 16)
            }
            Text(title)
                .font(.system(size: titleSize, weight: titleWeight))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier(titleID)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            actions()
        }
        .padding(.trailing, 4)
        .frame(height: 56)
        .background(color.ignoresSafeArea(edges: .top))
    }
}

extension TopBar where Actions == EmptyView {
    init(title: String, color: Color = Pal.docxBlue, titleSize: CGFloat = 20, titleWeight: Font.Weight = .regular,
         titleID: String = "screenTitle", onBack: (() -> Void)? = nil) {
        self.init(title: title, color: color, titleSize: titleSize, titleWeight: titleWeight, titleID: titleID,
                  onBack: onBack, actions: { EmptyView() })
    }
}

/// An icon button of an app bar.
@MainActor
struct BarIcon: View {
    let symbol: String
    let label: String
    let id: String
    var tint: Color = .white
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(enabled ? tint : tint.opacity(0.4))
                .frame(width: 44, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// A text button of an app bar ("Save", "Apply", "Confirm").
@MainActor
struct BarTextButton: View {
    let title: String
    let id: String
    var weight: Font.Weight = .regular
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: weight))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .frame(height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

/// The three-dot button that opens a menu.
@MainActor
struct MoreLabel: View {
    var tint: Color = .white

    var body: some View {
        Image(systemName: "ellipsis")
            .rotationEffect(.degrees(90))
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 44, height: 48)
            .contentShape(Rectangle())
            .accessibilityLabel("More")
    }
}

/// The bottom navigation of the four main screens.
@MainActor
struct BottomNav: View {
    @EnvironmentObject private var app: AppModel
    let selected: String

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Pal.borderGray).frame(height: 0.5)
            HStack(spacing: 0) {
                item("Home", symbol: "house.fill", key: "nav_home") { app.home() }
                item("Files", symbol: "folder.fill", key: "nav_files") { app.openFiles() }
                item("Tools", symbol: "wrench.and.screwdriver.fill", key: "nav_tools") { app.screen = .tools }
                item("Settings", symbol: "gearshape.fill", key: "nav_settings") { app.screen = .settings }
            }
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
        .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
    }

    private func item(_ name: String, symbol: String, key: String, action: @escaping () -> Void) -> some View {
        let isSelected = selected == name
        return Button {
            if !isSelected { action() }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected ? Pal.docxBlueDark : Pal.textSecondary)
                    .frame(width: 64, height: 32)
                    .background(Capsule().fill(isSelected ? Pal.fillBlue : Color.clear))
                Text(L10n.t(key))
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Pal.textPrimary : Pal.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nav-\(name)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The message that slides in at the bottom (Android snackbar and toast).
@MainActor
struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x323232)))
            .padding(.horizontal, 12)
            .padding(.bottom, 76)
            .accessibilityIdentifier("toast")
            .allowsHitTesting(false)
    }
}

/// A filled button (Material `Button`).
@MainActor
struct FilledButton: View {
    let title: String
    var symbol: String?
    var color: Color = Pal.docxBlue
    var enabled: Bool = true
    var fullWidth: Bool = false
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 15)) }
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(enabled ? Color.white : Pal.textHint)
            .padding(.horizontal, 20)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: 40)
            .background(Capsule().fill(enabled ? color : Pal.borderGray))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier(id)
    }
}

/// An outlined button (Material `OutlinedButton`).
@MainActor
struct OutlineButton: View {
    let title: String
    var symbol: String?
    var color: Color = Pal.docxBlue
    var enabled: Bool = true
    var fullWidth: Bool = false
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 15)) }
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(enabled ? color : Pal.textHint)
            .padding(.horizontal, 18)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: 40)
            .background(Capsule().stroke(enabled ? Pal.textHint : Pal.borderGray, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier(id)
    }
}

/// A text field with a border (Material `OutlinedTextField`).
@MainActor
struct OutlinedField: View {
    let placeholder: String
    @Binding var text: String
    var symbol: String?
    var accent: Color = Pal.docxBlue
    let id: String
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).foregroundStyle(Pal.textSecondary) }
            TextField(placeholder, text: $text)
                .font(.system(size: 15))
                .foregroundStyle(Pal.textPrimary)
                .tint(accent)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 4).stroke(Pal.textHint, lineWidth: 1))
    }
}

/// The system share sheet.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The system's save screen: the user picks the folder (iPhone, iCloud Drive …) and the file name.
struct SaveToPicker: UIViewControllerRepresentable {
    let files: [URL]
    /// Where the files were saved. Not called when the user cancels.
    let onSave: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: files, asCopy: true)
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onSave: onSave) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onSave: ([URL]) -> Void
        init(onSave: @escaping ([URL]) -> Void) { self.onSave = onSave }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onSave(urls)
        }
    }
}

/// The app's own file list, shown in place of the system Files picker when `-mockPicker` is set (UI tests).
@MainActor
struct MockPickerView: View {
    let request: PickRequest
    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    private var files: [DeviceFile] {
        FileStore.allFiles(extensions: request.extensions)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(request.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Pal.textPrimary)
                Spacer()
                Button("Cancel", action: onCancel).accessibilityIdentifier("mockPickerCancel")
            }
            .padding(16)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(files) { file in
                        Button { onPick([file.url]) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: Pal.icon(for: file.format)).foregroundStyle(Pal.color(for: file.format))
                                Text(file.name).font(.system(size: 15)).foregroundStyle(Pal.textPrimary).lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mockPick-\(file.name)")
                    }
                    if files.isEmpty {
                        Text("No files of this kind in the app's folder.")
                            .font(.system(size: 13)).foregroundStyle(Pal.textHint).padding(24)
                    }
                }
            }
        }
        .background(Pal.surfaceWhite)
        .accessibilityIdentifier("mockPicker")
    }
}

extension View {
    /// The white (or given) page behind a screen's content.
    func screenBackground(_ color: Color = Pal.surfaceWhite) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).background(color)
    }
}
