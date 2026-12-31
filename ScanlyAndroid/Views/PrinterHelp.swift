import SwiftUI

/// How to connect a printer. Opens before the first print, and any time from Settings.
struct PrinterHelpSheet: View {
    /// Before printing: goes on to the iPhone's print screen. Nil in Settings, where the sheet only explains.
    var onPrint: (() -> Void)?
    var onShare: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private static let steps = [
        "Turn on your printer. Keep it on the same Wi\u{2011}Fi as your iPhone.",
        "On the print screen, tap Printer and choose yours.",
        "Tap the print button at the top.",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image(systemName: "printer.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 48, height: 48)
                        .background(ToolColor.blue.gradient, in: RoundedRectangle(cornerRadius: Metrics.corner))
                        .accessibilityHidden(true)
                    Text("Connect your printer")
                        .font(Typo.sheetTitle)
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("printerHelpTitle")
                }
                .padding(.bottom, 4)
                ForEach(Array(PrinterHelpSheet.steps.enumerated()), id: \.offset) { index, text in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)")
                            .font(Typo.font(14, .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 26, height: 26)
                            .background(Palette.blue, in: Rectangle())
                        Text(text)
                            .font(Typo.rowLabel)
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                    .accessibilityElement(children: .combine)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Printer not in the list?")
                        .font(Typo.rowTitle)
                        .foregroundStyle(Palette.ink)
                    Text("It may not support AirPrint. Share the PDF to your printer's own app instead.")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ToolColor.orange.card, in: RoundedRectangle(cornerRadius: Metrics.corner))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("printerHelpNotListed")
                buttons
                    .padding(.top, 4)
            }
            .padding(.horizontal, Metrics.side)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .background(Color.white.ignoresSafeArea())
        .presentationDetents([.height(onPrint == nil ? 490 : 550), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Metrics.corner)
        .presentationBackground(Color.white)
    }

    @ViewBuilder
    private var buttons: some View {
        if let onPrint {
            Button(action: onPrint) {
                Text("Continue to print")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(height: 54, font: Typo.font(16, .bold)))
            .accessibilityIdentifier("printerHelpPrint")
            if let onShare {
                Button(action: onShare) {
                    Text("Share PDF")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("printerHelpShare")
            }
        } else {
            Button {
                dismiss()
            } label: {
                Text("Got it")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(height: 54, font: Typo.font(16, .bold)))
            .accessibilityIdentifier("printerHelpClose")
        }
    }
}
