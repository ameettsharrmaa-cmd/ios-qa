import SwiftUI

extension AppLock {
    var biometrySymbol: String {
        switch biometryName {
        case "Face ID": return "faceid"
        case "Touch ID": return "touchid"
        case "Optic ID": return "opticid"
        default: return "lock.fill"
        }
    }
}

struct LockView: View {
    @EnvironmentObject var lock: AppLock

    var body: some View {
        ZStack {
            Kit.gradient.ignoresSafeArea()
            VStack(spacing: 14) {
                Spacer()
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 54, weight: .semibold))
                    .frame(width: 124, height: 124)
                    .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 40, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 40, style: .continuous).stroke(.white.opacity(0.35)))
                    .padding(.bottom, 12)
                    .accessibilityHidden(true)
                Text("KeyGuard is locked").font(.title.bold())
                Text("Your codes are hidden until you unlock.")
                    .font(.subheadline).opacity(0.92)
                if let e = lock.lastError {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.black.opacity(0.25), in: Capsule())
                }
                Spacer()
                unlockButton
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.bottom, 30)
        }
    }

    private var unlockButton: some View {
        Button {
            Task { await lock.unlock() }
        } label: {
            Label("Unlock with \(lock.biometryName)", systemImage: lock.biometrySymbol)
                .font(.headline)
                .foregroundStyle(Kit.blue)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("unlockButton")
    }
}
