import SwiftUI
import AVFoundation
import UIKit

@MainActor
struct LightMeterView: View {
    @EnvironmentObject var pro: ProStore
    @StateObject private var meter = LightMeter()
    @State private var showPaywall = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        HeroPage {
            KitHero(eyebrow: "Light meter", title: "Is this spot bright enough?") {
                HeroCrown { showPaywall = true }
            } extra: {
                if pro.isPro { cameraFrame } else { sunFrame }
            }
        } content: {
            if pro.isPro { meterContent } else { lockedContent }
        }
        .sheet(isPresented: $showPaywall) { PaywallView(reason: "The light meter is part of Plant ID Pro.") }
        .onDisappear { meter.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { meter.stop() }
        }
    }

    // MARK: Hero

    private var sunFrame: some View {
        Image(systemName: "sun.max.fill")
            .font(.system(size: 64))
            .frame(maxWidth: .infinity)
            .frame(height: 150)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .viewfinder()
            .accessibilityHidden(true)
    }

    private var cameraFrame: some View {
        ZStack {
            Color.black.opacity(0.35)
            if meter.status == .running {
                CameraPreview(session: meter.session).accessibilityHidden(true)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: statusIcon).font(.largeTitle).accessibilityHidden(true)
                    Text(statusText).font(.subheadline)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("lightStatusText")
                }
                .padding(.horizontal, 34)
            }
        }
        .frame(height: 230)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .viewfinder()
    }

    // MARK: Sheet

    @ViewBuilder private var lockedContent: some View {
        Text("Point your camera where the plant will sit and get an estimate.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        Button { showPaywall = true } label: { Label("Unlock Light Meter", systemImage: "crown.fill") }
            .buttonStyle(KitPrimaryButtonStyle())
            .accessibilityIdentifier("unlockLightButton")
        levels
    }

    @ViewBuilder private var meterContent: some View {
        if meter.status == .running { reading }
        if meter.status == .idle {
            Button { Task { await meter.start() } } label: {
                Label("Start Measuring", systemImage: "camera.metering.center.weighted")
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .accessibilityIdentifier("startMeterButton")
        }
        howTo
        levels
    }

    private var reading: some View {
        VStack(spacing: 10) {
            LightScale(level: meter.level)
            Text(meter.level.title).font(.title.bold())
                .accessibilityIdentifier("lightLevelText")
            Text("About \(Int(meter.lux).formatted()) lux (estimate)")
                .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            Text(meter.level.detail).font(.subheadline).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .kitCard()
    }

    private var howTo: some View {
        VStack(alignment: .leading, spacing: 8) {
            KitSectionTitle("How to measure")
            Text("Hold the phone where the leaves will be, with the back camera facing the window or light source. Readings come from the camera's exposure, so treat them as a rough guide, not a lux meter.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .kitCard()
    }

    private var levels: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(LightLevel.allCases) { level in
                HStack(alignment: .top, spacing: 12) {
                    KitIconBox(systemName: level.symbol, solid: false, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(level.title).font(.subheadline.weight(.semibold))
                        Text(level.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .kitCard()
    }

    private var statusIcon: String {
        switch meter.status {
        case .idle, .running: return "camera.aperture"
        case .denied: return "lock.fill"
        case .unavailable: return "camera.badge.ellipsis"
        }
    }

    private var statusText: String {
        switch meter.status {
        case .idle, .running: return "Tap Start Measuring to use the back camera."
        case .denied: return "Camera access is off. Allow it in Settings to measure light."
        case .unavailable: return "No back camera is available on this device."
        }
    }
}

/// Four steps from shade to direct sun, filled up to the current level.
struct LightScale: View {
    let level: LightLevel

    private var step: Int { LightLevel.allCases.firstIndex(of: level) ?? 0 }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(0..<LightLevel.allCases.count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(i <= step ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.tint))
                    .frame(height: 18 + CGFloat(i) * 13)
            }
        }
        .frame(height: 57, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// Live back-camera preview.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}
