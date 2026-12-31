import SwiftUI
import UIKit

/// What can be done with a document that has just come in.
enum NextStep: String, CaseIterable, Identifiable {
    case edit, sign, text, protect, compress, print, saveOrShare
    /// The second page of the list, behind "Save or share".
    case savePdf, sharePdf, shareJpg

    var id: String { rawValue }

    static let main: [NextStep] = [.edit, .sign, .text, .protect, .compress, .print, .saveOrShare]
    static let ways: [NextStep] = [.savePdf, .sharePdf, .shareJpg]
}

/// "What next?": opens once over a new document. Every row starts on that same document, so nothing has to be
/// chosen again. Swiping it down leaves the document as it is.
struct WhatNextSheet: View {
    let name: String
    let pageCount: Int
    let pick: (NextStep) -> Void
    @State private var showWays = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                header
                    .padding(.bottom, 6)
                ForEach(showWays ? NextStep.ways : NextStep.main) { step in
                    row(step)
                }
            }
            .padding(.horizontal, Metrics.side)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .background(Color.white.ignoresSafeArea())
        .presentationDetents([.height(590), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Metrics.corner)
        .presentationBackground(Color.white)
    }

    private var header: some View {
        HStack(spacing: 6) {
            if showWays {
                IconButton(systemName: "chevron.left", label: "Back to What next", id: "nextBack") { showWays = false }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(showWays ? "Save or share" : "What next?")
                    .font(Typo.sheetTitle)
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("nextTitle")
                Text("\(name) · \(ScanFormat.pagesText(pageCount))")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
                    .accessibilityIdentifier("nextDocument")
            }
        }
    }

    private func row(_ step: NextStep) -> some View {
        let look = WhatNextSheet.look(step)
        return Button {
            if step == .saveOrShare {
                showWays = true
            } else {
                pick(step)
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: look.icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 40, height: 40)
                    .background(look.color.gradient, in: RoundedRectangle(cornerRadius: Metrics.corner))
                VStack(alignment: .leading, spacing: 1) {
                    Text(look.title)
                        .font(Typo.rowTitle)
                        .foregroundStyle(Palette.ink)
                    Text(look.detail)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.blue)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(look.color.card, in: RoundedRectangle(cornerRadius: Metrics.corner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(look.title), \(look.detail)")
        .accessibilityIdentifier("next-\(step.rawValue)")
    }

    private struct Look {
        let title: String
        let detail: String
        let icon: String
        let color: ToolColor
    }

    private static func look(_ step: NextStep) -> Look {
        switch step {
        case .edit:
            return Look(title: "Edit pages", detail: "Filters, rotate or delete", icon: "pencil", color: ToolColor.blue)
        case .sign:
            return Look(title: "Sign", detail: "Draw it or use a photo", icon: "signature", color: ToolColor.pink)
        case .text:
            return Look(title: "Get the text", detail: "Copy, edit or share the words", icon: "text.viewfinder", color: ToolColor.orange)
        case .protect:
            return Look(title: "Protect", detail: "Password or watermark", icon: "lock.fill", color: ToolColor.teal)
        case .compress:
            return Look(title: "Compress", detail: "Make the PDF smaller", icon: "arrow.down.right.and.arrow.up.left", color: ToolColor.indigo)
        case .print:
            return Look(title: "Print", detail: "On your Wi-Fi printer", icon: "printer.fill", color: ToolColor.blue)
        case .saveOrShare:
            return Look(title: "Save or share", detail: "PDF or JPG", icon: "square.and.arrow.up", color: ToolColor.green)
        case .savePdf:
            return Look(title: "Save PDF to iPhone", detail: "Choose the folder in Files", icon: "arrow.down.to.line", color: ToolColor.blue)
        case .sharePdf:
            return Look(title: "Share PDF", detail: "WhatsApp, Mail and more", icon: "doc.fill", color: ToolColor.green)
        case .shareJpg:
            return Look(title: "Share JPG", detail: "Every page as a picture", icon: "photo.fill", color: ToolColor.orange)
        }
    }
}

/// The camera, the picture picker or the Files screen may still be closing over the app. A sheet that is asked
/// for meanwhile would not open at all, so this waits until nothing is in front (at most five seconds).
@MainActor
enum ScreenReady {
    static func wait() async -> Bool {
        try? await Task.sleep(nanoseconds: 500_000_000)
        for _ in 0..<45 {
            if Task.isCancelled { return false }
            if !isCovered { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private static var isCovered: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .contains { $0.rootViewController?.presentedViewController != nil }
    }
}
