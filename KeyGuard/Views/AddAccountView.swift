import SwiftUI
import AVFoundation
import PhotosUI
import VisionKit

/// Dark scanner screen. "Type key" pushes the manual form.
struct AddAccountView: View {
    private enum Camera { case checking, ready, denied, unavailable }

    @EnvironmentObject var store: AccountStore
    @Environment(\.dismiss) private var dismiss
    let onAdded: (OTPAccount) -> Void

    @State private var camera: Camera = .checking
    @State private var showKey = false
    @EnvironmentObject private var draft: AddDraft
    @State private var picked: PhotosPickerItem?
    @State private var error: String?

    init(onAdded: @escaping (OTPAccount) -> Void) { self.onAdded = onAdded }

    var body: some View {
        NavigationStack {
            scanner
                .toolbar(.hidden, for: .navigationBar)
                .navigationTitle("Scan")
                .navigationDestination(isPresented: $showKey) {
                    ManualKeyView(onSave: { finish($0) })
                }
        }
        .task { await prepareCamera() }
        .onAppear { if draft.manualOpen { showKey = true } }
        .onChange(of: showKey) { _, open in draft.manualOpen = open }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { await readImage(item) }
        }
    }

    // MARK: Layout

    private var scanner: some View {
        ScrollView {
            VStack(spacing: 10) {
                header
                Text(camera == .ready ? "Point at the QR code" : "Add a QR code")
                    .font(.title2.bold())
                    .padding(.top, 14)
                Text(hint).font(.subheadline).opacity(0.85)
                viewfinder.padding(.vertical, 18)
                if camera == .denied { settingsLink }
                if let error { errorLabel(error) }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .foregroundStyle(.white)
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .background(backdrop.ignoresSafeArea())
    }

    private var backdrop: some View {
        ZStack {
            Color(red: 0.027, green: 0.047, blue: 0.110)
            RadialGradient(colors: [Kit.blue.opacity(0.55), .clear], center: .center, startRadius: 10, endRadius: 420)
        }
    }

    private var header: some View {
        ZStack {
            Text("Add Account").font(.headline).accessibilityAddTraits(.isHeader)
            HStack {
                Button { dismiss() } label: { KitHeroIcon(systemName: "xmark") }
                    .accessibilityLabel("Cancel")
                    .accessibilityIdentifier("cancelAddButton")
                Spacer()
            }
        }
    }

    private var hint: String {
        switch camera {
        case .checking, .ready:
            return "Find it in the website's security settings, where you turn on two-factor authentication."
        case .denied:
            return "Camera access is off. Allow it in Settings, choose a screenshot, or type the setup key."
        case .unavailable:
            return "The camera scanner isn't available here. Choose a screenshot of the QR code, or type the setup key."
        }
    }

    private var viewfinder: some View {
        let shape = RoundedRectangle(cornerRadius: 36, style: .continuous)
        return ZStack {
            shape.fill(Color.white.opacity(0.08))
            // The camera stops while the manual form is open.
            if camera == .ready && !showKey {
                QRScannerView(onFound: { handle($0) }).clipShape(shape)
                ScanLine()
            } else {
                Image(systemName: "qrcode").font(.system(size: 110, weight: .medium)).opacity(0.9)
            }
        }
        .overlay(shape.stroke(Color.white, lineWidth: 4))
        .frame(width: 260, height: 260)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(camera == .ready ? "Camera, looking for a QR code" : "QR code")
        .accessibilityIdentifier("scannerFrame")
    }

    private func errorLabel(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline.weight(.medium))
            .padding(14)
            .background(Color.red.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityIdentifier("addError")
    }

    private var settingsLink: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        } label: {
            Text("Open Settings")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background(Color.white.opacity(0.2), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var actions: some View {
        HStack(spacing: 14) {
            PhotosPicker(selection: $picked, matching: .images) {
                ScanAction(systemName: "photo", title: "From Photos")
            }
            .accessibilityIdentifier("pickImageButton")
            Button {
                error = nil
                showKey = true
            } label: {
                ScanAction(systemName: "key.fill", title: "Type key")
            }
            .accessibilityIdentifier("typeKeyButton")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: Logic

    @MainActor private func prepareCamera() async {
        guard DataScannerViewController.isSupported else { camera = .unavailable; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { camera = .denied; return }
        default:
            camera = .denied
            return
        }
        camera = DataScannerViewController.isAvailable ? .ready : .unavailable
    }

    @MainActor private func readImage(_ item: PhotosPickerItem) async {
        defer { picked = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { error = "Couldn't open that image."; return }
        let found = await QRReader.strings(in: image)
        if let first = found.first { _ = handle(first) } else { error = "No QR code found in that image." }
    }

    /// Returns true when the account was added; otherwise the scanner keeps looking.
    @MainActor private func handle(_ text: String) -> Bool {
        if text.lowercased().hasPrefix("otpauth-migration:") {
            error = "Google Authenticator export codes aren't supported yet. Add each account from its website or setup key."
            return false
        }
        switch OTPAuthURI.parse(text) {
        case .success(let a):
            let problem = finish(a)
            error = problem
            return problem == nil
        case .failure(.notTOTP):
            error = "This QR code uses counter-based codes (HOTP), which KeyGuard doesn't support yet."
            return false
        case .failure(.unsupported):
            error = "This QR code uses settings KeyGuard doesn't support, so its codes would be wrong."
            return false
        case .failure:
            error = "That QR code isn't a two-factor setup code."
            return false
        }
    }

    /// Saves and closes, or returns the problem to show.
    @MainActor private func finish(_ a: OTPAccount) -> String? {
        if store.contains(a) { return "This account is already in KeyGuard." }
        guard store.add(a) else { return "This account couldn't be saved. Restart your iPhone and try again." }
        onAdded(a)
        dismiss()
        return nil
    }
}

private struct ScanAction: View {
    let systemName: String
    let title: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemName).font(.title3.weight(.semibold))
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 78)
        .background(Color(red: 0.16, green: 0.20, blue: 0.32),
                    in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Moving line, only shown over the live camera.
private struct ScanLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var down = false

    private var offset: CGFloat {
        if reduceMotion { return 0 }
        return down ? 100 : -100
    }

    var body: some View {
        Capsule()
            .fill(Kit.sky)
            .frame(width: 236, height: 4)
            .shadow(color: Kit.sky, radius: 8)
            .offset(y: offset)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) { down = true }
            }
    }
}

struct ManualKeyView: View {
    /// Returns an error message to show, or nil when the account was saved.
    let onSave: (OTPAccount) -> String?

    @State private var issuer = ""
    @State private var label = ""
    @State private var secret = ""
    @State private var digits = 6
    @State private var period = 30
    @State private var algorithm: OTPAlgorithm = .sha1
    @State private var error: String?
    @EnvironmentObject private var draft: AddDraft

    init(onSave: @escaping (OTPAccount) -> String?) { self.onSave = onSave }

    var body: some View {
        Form {
            keySection
            Section("Advanced") {
                Picker("Digits", selection: $digits) {
                    Text("6").tag(6); Text("8").tag(8)
                }
                Picker("Refresh every", selection: $period) {
                    Text("30 seconds").tag(30); Text("60 seconds").tag(60)
                }
                Picker("Algorithm", selection: $algorithm) {
                    ForEach(OTPAlgorithm.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).font(.subheadline)
                        .accessibilityIdentifier("addError")
                }
            }
        }
        .onAppear {
            guard !draft.isEmpty else { return }
            issuer = draft.issuer; label = draft.label; secret = draft.secret
            digits = draft.digits; period = draft.period; algorithm = draft.algorithm
        }
        .onChange(of: issuer) { _, v in draft.issuer = v }
        .onChange(of: label) { _, v in draft.label = v }
        .onChange(of: secret) { _, v in draft.secret = v }
        .onChange(of: digits) { _, v in draft.digits = v }
        .onChange(of: period) { _, v in draft.period = v }
        .onChange(of: algorithm) { _, v in draft.algorithm = v }
        .scrollContentBackground(.hidden)
        .background(Kit.page)
        .navigationTitle("Type Key")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { save() }
                    .disabled(secret.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("saveAccountButton")
            }
        }
    }

    private var keySection: some View {
        Section {
            TextField("Website or app, e.g. GitHub", text: $issuer)
                .accessibilityIdentifier("issuerField")
            TextField("Account, e.g. you@email.com", text: $label)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .accessibilityIdentifier("accountField")
            TextField("Setup key", text: $secret, axis: .vertical)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.body.monospaced())
                .accessibilityIdentifier("secretField")
        } footer: {
            Text("Websites show this key under the QR code, often labelled “Can't scan?”.")
        }
    }

    private func save() {
        guard let key = Base32.decode(secret), key.count >= 5 else {
            error = "That setup key isn't valid. It should only contain letters A–Z and numbers 2–7."
            return
        }
        let i = issuer.trimmingCharacters(in: .whitespaces)
        let l = label.trimmingCharacters(in: .whitespaces)
        guard !(i.isEmpty && l.isEmpty) else {
            error = "Add the website name or your account so you can tell codes apart."
            return
        }
        error = onSave(OTPAccount(issuer: i, label: l, secret: key, digits: digits, period: period, algorithm: algorithm))
    }
}

struct QRScannerView: UIViewControllerRepresentable {
    /// Returns true when the code was accepted and scanning should stop.
    let onFound: (String) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                           qualityLevel: .balanced,
                                           isGuidanceEnabled: false,
                                           isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        if !vc.isScanning && !context.coordinator.done { try? vc.startScanning() }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Bool
        private(set) var done = false
        init(onFound: @escaping (String) -> Bool) { self.onFound = onFound }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                if case .barcode(let code) = item, let text = code.payloadStringValue, onFound(text) {
                    done = true
                    scanner.stopScanning()
                    return
                }
            }
        }
    }
}
