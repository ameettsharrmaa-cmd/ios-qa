import SwiftUI
import UIKit

@MainActor
struct PageEditorView: View {
    let pageId: Int64
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var router: AppRouter

    @State private var working = false
    @State private var signing = false
    @State private var sigOffset = CGSize.zero
    @State private var sigBase = CGSize.zero
    @State private var sigScale: CGFloat = 1
    @State private var scaleBase: CGFloat = 1
    @State private var containerSize = CGSize.zero
    /// Size of the page picture in pixels, needed to map the overlay onto the picture.
    @State private var imageDims: CGSize?
    @State private var signature: UIImage?

    private struct DimsKey: Hashable {
        let path: String
        let stamp: Int64
    }

    private var page: ScanPage? { repo.page(pageId) }

    /// "800 x 1100": the picture's size in pixels, for VoiceOver and the tests.
    private var dimsText: String {
        guard let imageDims else { return "" }
        return "\(Int(imageDims.width)) x \(Int(imageDims.height))"
    }

    var body: some View {
        let current = page
        VStack(spacing: 0) {
            TopBar(title: "Edit page", onBack: { router.pop() })
            GeometryReader { geo in
                canvas(current, container: geo.size)
                    .onAppear { containerSize = geo.size }
                    .onChange(of: geo.size) { _, size in containerSize = size }
            }
            if signing {
                signingBar
            } else {
                filterRow
                toolRow
            }
        }
        .screenFrame()
        .task(id: DimsKey(path: current?.filePath ?? "", stamp: current?.updatedAt ?? 0)) {
            await loadDims(current)
        }
    }

    private func loadDims(_ current: ScanPage?) async {
        guard let current else {
            imageDims = nil
            return
        }
        let path = repo.fileURL(current).path
        let size: CGSize? = await Task.detached(priority: .userInitiated) { () -> CGSize? in
            guard let image = UIImage(contentsOfFile: path) else { return nil }
            return ImageFilters.pixelSize(of: image)
        }.value
        imageDims = size
    }

    // MARK: Picture

    private func canvas(_ current: ScanPage?, container: CGSize) -> some View {
        ZStack {
            if let current {
                FileImage(url: repo.fileURL(current), stamp: current.updatedAt, fill: false, maxPixels: 2200, backdrop: Color.clear)
                    .accessibilityElement()
                    .accessibilityLabel("Page image")
                    .accessibilityValue(dimsText)
                    .accessibilityIdentifier("pageImage")
            }
            signatureOverlay(container: container)
            if working {
                ProgressView()
                    .controlSize(.large)
                    .tint(Palette.brandBlue)
                    .accessibilityIdentifier("pageWorking")
            }
        }
        .frame(width: container.width, height: container.height)
    }

    @ViewBuilder
    private func signatureOverlay(container: CGSize) -> some View {
        if signing, let signature, let fitted = SignaturePlacement.fittedImageRect(container: container, image: imageDims) {
            let sigSize = ImageFilters.pixelSize(of: signature)
            let baseWidth: CGFloat = fitted.width * 0.4
            let baseHeight: CGFloat = sigSize.width > 0 ? baseWidth * sigSize.height / sigSize.width : 0
            Image(uiImage: signature)
                .resizable()
                .frame(width: baseWidth, height: baseHeight)
                .border(Palette.brandBlue, width: 1)
                .scaleEffect(sigScale)
                .offset(sigOffset)
                .accessibilityLabel("Signature preview")
                .accessibilityValue(sigOffset == .zero ? "centre" : "moved")
                .accessibilityIdentifier("signaturePreview")
            // Drag and pinch anywhere over the page move and resize the signature.
            Color.clear
                .contentShape(Rectangle())
                .gesture(placeGesture)
                .accessibilityHidden(true)
        }
    }

    private var placeGesture: some Gesture {
        let drag = DragGesture()
            .onChanged { value in
                sigOffset = CGSize(width: sigBase.width + value.translation.width,
                                   height: sigBase.height + value.translation.height)
            }
            .onEnded { _ in sigBase = sigOffset }
        let pinch = MagnificationGesture()
            .onChanged { value in
                sigScale = min(max(scaleBase * value, 0.3), 3)
            }
            .onEnded { _ in scaleBase = sigScale }
        return drag.simultaneously(with: pinch)
    }

    // MARK: Controls

    private var signingBar: some View {
        HStack(spacing: 12) {
            Button("Cancel") { signing = false }
                .buttonStyle(WideOutlinedButtonStyle())
                .accessibilityIdentifier("signCancel")
            Button("Apply signature") { applySignature() }
                .buttonStyle(WideFilledButtonStyle())
                .disabled(working)
                .accessibilityIdentifier("signApply")
        }
        .padding(16)
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ScanFilter.allCases) { filter in
                    Button(filter.label) { applyFilter(filter) }
                        .buttonStyle(ChipButtonStyle())
                        .disabled(working)
                        .accessibilityIdentifier("filter-\(filter.rawValue)")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var toolRow: some View {
        HStack(spacing: 12) {
            Button { rotate() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise")
                    Text("Rotate")
                }
            }
            .buttonStyle(WideOutlinedButtonStyle())
            .disabled(working)
            .accessibilityIdentifier("rotateButton")
            Button { sign() } label: {
                HStack(spacing: 8) {
                    Image(systemName: prefs.isPremium ? "pencil" : "lock.fill")
                    Text("Sign")
                }
            }
            .buttonStyle(WideFilledButtonStyle())
            .disabled(working)
            .accessibilityIdentifier("signButton")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: Actions

    private func applyFilter(_ filter: ScanFilter) {
        guard let current = page else { return }
        let url = repo.fileURL(current)
        working = true
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                ImageFilters.applyToFile(url, filter: filter)
            }.value
            repo.touchPage(current.id)
            working = false
        }
    }

    private func rotate() {
        guard let current = page else { return }
        let url = repo.fileURL(current)
        working = true
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                ImageFilters.rotateFile(url, degrees: 90)
            }.value
            repo.touchPage(current.id)
            working = false
        }
    }

    private func sign() {
        // Premium gate: signature is a premium feature.
        if !prefs.isPremium {
            router.push(.paywall)
        } else if !repo.store.hasSignature {
            router.push(.signaturePad)
        } else {
            signature = UIImage(contentsOfFile: repo.store.signatureFile().path)
            sigOffset = .zero
            sigBase = .zero
            sigScale = 1
            scaleBase = 1
            signing = signature != nil
        }
    }

    /// Bakes the saved signature into the page picture at the place and size shown.
    private func applySignature() {
        guard let current = page,
              let fitted = SignaturePlacement.fittedImageRect(container: containerSize, image: imageDims) else {
            signing = false
            return
        }
        let spot = SignaturePlacement.normalized(container: containerSize, fitted: fitted, offset: sigOffset, scale: sigScale)
        let pageURL = repo.fileURL(current)
        let signatureURL = repo.store.signatureFile()
        working = true
        Task { @MainActor in
            _ = await Task.detached(priority: .userInitiated) { () -> Bool in
                SignatureRenderer.applyToFile(page: pageURL, signature: signatureURL,
                                              centerXNorm: spot.centerX, centerYNorm: spot.centerY,
                                              widthFraction: spot.widthFraction)
            }.value
            repo.touchPage(current.id)
            working = false
            signing = false
        }
    }
}

/// Material "OutlinedButton" that takes the whole width.
struct WideOutlinedButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.labelLarge)
            .foregroundStyle(enabled ? Palette.brandBlue : Palette.onSurface.opacity(0.38))
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(configuration.isPressed ? Palette.brandBlue.opacity(0.1) : Color.clear, in: Capsule())
            .overlay(Capsule().stroke(Palette.outline, lineWidth: 1))
            .contentShape(Capsule())
    }
}

/// Material filter chip, not selected.
struct ChipButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return configuration.label
            .font(Typo.labelLarge)
            .foregroundStyle(enabled ? Palette.onSurfaceVariant : Palette.onSurface.opacity(0.38))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(configuration.isPressed ? Palette.secondaryContainer : Color.clear, in: shape)
            .overlay(shape.stroke(Palette.outline, lineWidth: 1))
            .contentShape(shape)
    }
}
