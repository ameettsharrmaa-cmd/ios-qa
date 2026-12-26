import SwiftUI

@MainActor
struct ToolsTab: View {
    let startScan: () -> Void
    let pickImages: () -> Void
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ToolCard(icon: "plus.circle.fill", title: "Scan document",
                         subtitle: "Camera scan with edge detection and batch mode",
                         id: "tool-scan", action: startScan)
                ToolCard(icon: "plus", title: "Import images",
                         subtitle: "Create a document from gallery photos",
                         id: "tool-import", action: pickImages)
                ToolCard(icon: "list.bullet", title: "Extract text (OCR)",
                         subtitle: "Recognize text in an image, copy or share it",
                         id: "tool-ocr") { router.push(.ocr) }
                ToolCard(icon: "magnifyingglass", title: "QR scanner",
                         subtitle: "Scan QR codes, copy, share or open links",
                         id: "tool-qr") { router.push(.qr) }
                ToolCard(icon: "pencil", title: "Signature",
                         subtitle: "Draw your signature and place it on scanned pages",
                         premium: true, id: "tool-signature") {
                    // Premium gate: the entitlement is checked before entering the tool.
                    router.push(prefs.isPremium ? .signaturePad : .paywall)
                }
                ToolCard(icon: "lock.fill", title: "Watermark & PDF password",
                         subtitle: "Applied when exporting a document as PDF",
                         premium: true, id: "tool-watermark") {
                    if prefs.isPremium {
                        overlays.showToast("Open a document and tap Share PDF to add a watermark or password", long: true)
                    } else {
                        router.push(.paywall)
                    }
                }
            }
            .padding(12)
        }
    }
}

struct ToolCard: View {
    let icon: String
    let title: String
    let subtitle: String
    var premium: Bool = false
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 22))
                    .foregroundStyle(Palette.brandBlue)
                    .frame(width: 28, height: 28)
                    .padding(.trailing, 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Typo.titleMedium)
                        .foregroundStyle(Palette.onSurface)
                    Text(subtitle)
                        .font(Typo.bodySmall)
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if premium {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.brandBlue)
                        .frame(width: 18, height: 18)
                        .accessibilityLabel("Premium feature")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .cardSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }
}
