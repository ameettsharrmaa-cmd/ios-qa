import SwiftUI

/// `LoginScreen.kt`: login, register and "Skip for now".
@MainActor
struct LoginView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var files: FileListModel
    @StateObject private var auth: AuthModel

    @State private var isRegisterMode = false
    @State private var email = ""
    @State private var password = ""
    @State private var username = ""
    @State private var passwordVisible = false

    init(api: BackendAPI, session: SessionStore) {
        _auth = StateObject(wrappedValue: AuthModel(api: api, session: session))
    }

    private var isLoading: Bool { auth.state == .loading }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                fields
                errorText
                buttons
                skipPart
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
        }
        .screenFrame()
        .onChange(of: auth.state) { _, state in
            if case .success = state {
                files.loadFiles()
                router.showFileList()
            }
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            Spacer().frame(height: 24)
            Image(systemName: "doc.text.fill")
                .font(.system(size: 36))
                .foregroundStyle(Palette.onPrimaryContainer)
                .frame(width: 72, height: 72)
                .background(Palette.primaryContainer, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityHidden(true)
            Text("DocumentViewer")
                .font(Typo.font(28, .bold))
                .foregroundStyle(Palette.primary)
                .accessibilityIdentifier("loginTitle")
            Text("View, Edit & Convert Documents")
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.onSurfaceVariant)
            Spacer().frame(height: 16)
        }
    }

    private var fields: some View {
        VStack(spacing: 12) {
            if isRegisterMode {
                OutlinedField(label: "Username", text: $username, id: "loginUsername")
            }
            OutlinedField(label: "Email", text: $email, id: "loginEmail", keyboard: .emailAddress)
            ZStack(alignment: .trailing) {
                OutlinedField(label: "Password", text: $password, id: "loginPassword", secure: !passwordVisible)
                BarIconButton(symbol: passwordVisible ? "eye.slash" : "eye",
                              label: passwordVisible ? "Hide password" : "Show password",
                              id: "passwordVisibility") {
                    passwordVisible.toggle()
                }
                .padding(.trailing, 4)
            }
        }
    }

    @ViewBuilder
    private var errorText: some View {
        if case .error(let message) = auth.state {
            Text(message)
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.error)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("loginError")
        }
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            Spacer().frame(height: 4)
            Button {
                submit()
            } label: {
                if isLoading {
                    Spinner(color: Palette.onPrimary)
                } else {
                    Text(isRegisterMode ? "Register" : "Login")
                }
            }
            .buttonStyle(FilledButtonStyle(height: 52, fullWidth: true))
            .disabled(isLoading)
            .accessibilityIdentifier("loginSubmit")

            Button {
                auth.clearError()
                isRegisterMode.toggle()
            } label: {
                Text(isRegisterMode ? "Already have an account? Login" : "Don't have an account? Register")
            }
            .buttonStyle(OutlinedButtonStyle(height: 48, fullWidth: true))
            .disabled(isLoading)
            .accessibilityIdentifier("loginToggleMode")
        }
    }

    private var skipPart: some View {
        VStack(spacing: 12) {
            Spacer().frame(height: 8)
            HStack(spacing: 0) {
                Rectangle().fill(Palette.outlineVariant).frame(height: 1)
                Text("  or  ")
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .fixedSize()
                Rectangle().fill(Palette.outlineVariant).frame(height: 1)
            }
            Spacer().frame(height: 8)
            Button {
                auth.clearError()
                auth.skipLogin()
            } label: {
                Text("Skip for now →")
                    .font(Typo.labelLarge)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("loginSkip")
            Text("Use app offline without cloud features")
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.tertiary)
            Spacer().frame(height: 16)
            Text("Backend: \(BackendConfig.baseURL)")
                .font(Typo.labelSmall)
                .foregroundStyle(Palette.onSurfaceVariant)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("backendLabel")
        }
    }

    private func submit() {
        auth.clearError()
        let mail = email
        let secret = password
        let name = username
        let register = isRegisterMode
        Task {
            if register {
                await auth.register(email: mail, password: secret, username: name)
            } else {
                await auth.login(email: mail, password: secret)
            }
        }
    }
}
