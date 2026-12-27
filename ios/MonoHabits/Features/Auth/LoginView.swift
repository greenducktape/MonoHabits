import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var model

    enum Mode { case login, register, reset }

    @State private var mode: Mode = .login
    @State private var email = ""
    @State private var password = ""
    @State private var recoveryCode = ""
    @State private var error: String?
    @State private var success: String?
    @State private var loading = false
    @State private var newRecoveryCode: String?
    @FocusState private var focus: Field?

    enum Field { case email, code, password }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let code = newRecoveryCode {
                    recoveryCard(code)
                } else {
                    formCard
                }
            }
            .padding(24)
            .padding(.top, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Brand.paper)
    }

    private var title: String {
        switch mode {
        case .login: "Login"
        case .register: "Create Account"
        case .reset: "Reset Password"
        }
    }

    private var formCard: some View {
        VStack(spacing: 0) {
            Text(AppInfo.name)
                .font(.display(40))
                .textCase(.uppercase)
                .tracking(-1)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text("Track your habits with brutalist elegance.")
                .font(.serif(20))
                .foregroundStyle(Brand.ink.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.top, 6)
                .padding(.bottom, 28)

            Text(title)
                .font(.display(20))
                .textCase(.uppercase)
                .tracking(2)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 8)
                .overlay(alignment: .bottom) { Rectangle().frame(height: 2) }
                .padding(.bottom, 20)

            if let error {
                banner(error, fill: Brand.red.opacity(0.1), stroke: Brand.red, text: Brand.red)
            }
            if let success {
                banner(success, fill: Color.green.opacity(0.15), stroke: Brand.ink, text: Brand.ink)
            }

            VStack(spacing: 18) {
                underlinedField("Email address", text: $email, field: .email)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .onSubmit { focus = mode == .reset ? .code : .password }

                if mode == .reset {
                    underlinedField("Recovery code", text: $recoveryCode, field: .code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                }

                underlinedField(mode == .reset ? "New password" : "Password", text: $password, field: .password, secure: true)
                    .textContentType(mode == .login ? .password : .newPassword)
                    .submitLabel(.go)
                    .onSubmit(submit)
            }
            .padding(.bottom, 28)

            Button(action: submit) {
                Text(loading ? "Processing…" : (mode == .login ? "Log In" : title))
            }
            .buttonStyle(.brutal)
            .disabled(loading)
            .opacity(loading ? 0.6 : 1)

            VStack(spacing: 14) {
                if mode == .login {
                    linkButton("Forgot password?") { switchTo(.reset) }
                }
                linkButton(mode == .reset ? "Back to login"
                           : mode == .register ? "Already have an account? Log in"
                           : "Need an account? Sign up") {
                    switchTo(mode == .login ? .register : .login)
                }
            }
            .padding(.top, 26)
        }
        .padding(24)
        .brutalCard(shadow: 8)
    }

    private func recoveryCard(_ code: String) -> some View {
        VStack(spacing: 20) {
            Text("Save your recovery code")
                .font(.display(20))
                .textCase(.uppercase)
                .tracking(1.5)
                .multilineTextAlignment(.center)
            Text("You need it if you ever forget your password. There is no email reset.")
                .font(.serif(19))
                .foregroundStyle(Brand.ink.opacity(0.7))
                .multilineTextAlignment(.center)
            Text(code)
                .font(.system(size: 30, weight: .bold, design: .monospaced))
                .tracking(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .background(Brand.paper)
                .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: Brand.border))
            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.string = code
                    model.show("Copied")
                } label: { Text("Copy") }
                .buttonStyle(.brutal(Brand.card, Brand.ink))
                ShareLink(item: "\(AppInfo.name) recovery code: \(code)") {
                    Text("Share").frame(maxWidth: .infinity)
                }
                .buttonStyle(.brutal(Brand.card, Brand.ink))
            }
            Button("I have saved it") { model.didSignIn() }
                .buttonStyle(.brutal)
        }
        .padding(24)
        .brutalCard(shadow: 8)
    }

    // MARK: - Pieces

    private func underlinedField(_ placeholder: String, text: Binding<String>, field: Field, secure: Bool = false) -> some View {
        Group {
            if secure {
                SecureField("", text: text, prompt: Text(placeholder.uppercased()).foregroundStyle(Brand.ink.opacity(0.3)))
            } else {
                TextField("", text: text, prompt: Text(placeholder.uppercased()).foregroundStyle(Brand.ink.opacity(0.3)))
            }
        }
        .focused($focus, equals: field)
        .font(.display(18))
        .foregroundStyle(Brand.ink)
        .tint(Brand.ink)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(focus == field ? Brand.blue : Brand.ink)
                .frame(height: Brand.border)
        }
    }

    private func banner(_ text: String, fill: Color, stroke: Color, text textColor: Color) -> some View {
        Text(text)
            .font(.display(11))
            .textCase(.uppercase)
            .tracking(1.2)
            .foregroundStyle(textColor)
            .frame(maxWidth: .infinity)
            .padding(12)
            .background(fill)
            .overlay(Rectangle().strokeBorder(stroke, lineWidth: Brand.border))
            .padding(.bottom, 18)
    }

    private func linkButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.display(11))
                .textCase(.uppercase)
                .tracking(1.4)
                .underline(true, color: Brand.ink.opacity(0.6))
                .foregroundStyle(Brand.ink.opacity(0.6))
        }
    }

    private func switchTo(_ m: Mode) {
        withAnimation(.snappy) { mode = m }
        error = nil
        success = nil
    }

    private func submit() {
        guard !loading else { return }
        error = nil
        success = nil
        let mail = email.trimmingCharacters(in: .whitespaces)
        guard mail.contains("@") else { error = "Enter a valid email"; return }
        guard password.count >= (mode == .login ? 1 : 8) else {
            error = mode == .login ? "Enter your password" : "Password must be at least 8 characters"
            return
        }
        loading = true
        focus = nil
        Task {
            defer { loading = false }
            do {
                switch mode {
                case .login:
                    try await APIClient.shared.login(email: mail, password: password)
                    model.didSignIn()
                case .register:
                    let res = try await APIClient.shared.register(email: mail, password: password)
                    if let code = res.user?.recoveryCode {
                        newRecoveryCode = code
                    } else {
                        model.didSignIn()
                    }
                case .reset:
                    try await APIClient.shared.resetPassword(email: mail, recoveryCode: recoveryCode, newPassword: password)
                    success = "Password reset. You can log in now."
                    mode = .login
                    password = ""
                    recoveryCode = ""
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
