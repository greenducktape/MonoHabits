import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var model

    enum Mode { case login, register, reset }
    enum Field { case email, code, password }

    @State private var mode: Mode = .login
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""            // emailed 6-digit code, or legacy recovery code
    @State private var codeSent = false     // email reset: step 2
    @State private var emailReset = false   // server can send reset emails
    @State private var error: String?
    @State private var success: String?
    @State private var loading = false
    @State private var newRecoveryCode: String?
    @FocusState private var focus: Field?

    private var accent: Color { model.palette.accentColor }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let rc = newRecoveryCode { recoveryCard(rc) } else { form }
            }
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Brand.paper)
        .task { emailReset = await APIClient.shared.authConfig().emailReset }
    }

    private var title: String {
        switch mode {
        case .login: String(localized: "Log in")
        case .register: String(localized: "Create account")
        case .reset: codeSent ? String(localized: "New password") : String(localized: "Reset password")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Masthead
            Text(AppInfo.name)
                .font(.display(72)).tracking(-5)
                .lineLimit(1).minimumScaleFactor(0.5)
            Text("One lap a year. One day at a time.")
                .font(.sans(17)).foregroundStyle(Brand.muted)
            Rectangle().fill(accent).frame(width: 56, height: 5).padding(.top, 18)

            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.sans(15, weight: .black)).textCase(.uppercase)
                Spacer()
                if mode == .reset && emailReset {
                    Text(codeSent ? "STEP 2/2" : "STEP 1/2").font(.mono(9)).foregroundStyle(Brand.muted)
                }
            }
            .padding(.top, 44).padding(.bottom, 10)
            .rule(Brand.ink)

            if let error { message(error, color: Brand.red) }
            if let success { message(success, color: accent) }

            VStack(spacing: 6) {
                field(String(localized: "Email"), text: $email, field: .email)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .onSubmit { focus = mode == .reset ? .code : .password }
                    .disabled(mode == .reset && codeSent)

                if mode == .reset && (codeSent || !emailReset) {
                    field(emailReset ? String(localized: "6-digit code from the email") : String(localized: "Recovery code"), text: $code, field: .code)
                        .keyboardType(emailReset ? .numberPad : .default)
                        .textContentType(.oneTimeCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }

                if mode != .reset || codeSent || !emailReset {
                    field(mode == .reset ? String(localized: "New password") : String(localized: "Password"), text: $password, field: .password, secure: true)
                        .textContentType(mode == .login ? .password : .newPassword)
                        .submitLabel(.go)
                        .onSubmit(submit)
                }
            }
            .padding(.top, 8)

            Button(action: submit) {
                Text(loading ? "Working…" : buttonTitle)
            }
            .buttonStyle(.brutal)
            .disabled(loading)
            .opacity(loading ? 0.6 : 1)
            .padding(.top, 26)

            VStack(alignment: .leading, spacing: 14) {
                if mode == .login { link(String(localized: "Forgot password?")) { switchTo(.reset) } }
                if mode == .reset && codeSent { link(String(localized: "Send a new code")) { codeSent = false; code = "" } }
                link(mode == .reset ? String(localized: "Back to log in")
                     : mode == .register ? String(localized: "Have an account? Log in")
                     : String(localized: "New here? Create an account")) {
                    switchTo(mode == .login ? .register : .login)
                }
            }
            .padding(.top, 26)
        }
    }

    private var buttonTitle: String {
        switch mode {
        case .login: String(localized: "Log in")
        case .register: String(localized: "Create account")
        case .reset: (emailReset && !codeSent) ? String(localized: "Email me a code") : String(localized: "Set new password")
        }
    }

    private func recoveryCard(_ rc: String) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Save your\nrecovery code.").font(.display(36)).tracking(-1.6)
            Text("You need it if you ever forget your password.").font(.sans(16)).foregroundStyle(Brand.muted)
            Text(rc)
                .font(.mono(34, weight: .bold)).tracking(5)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 18)
                .overlay(alignment: .top) { Rectangle().fill(Brand.ink).frame(height: 1) }
                .rule(Brand.ink)
            HStack(spacing: 10) {
                Button { UIPasteboard.general.string = rc; model.show(String(localized: "Copied")) } label: { Text("Copy") }
                    .buttonStyle(.brutal(Brand.paper, Brand.ink, compact: true))
                ShareLink(item: "\(AppInfo.name) recovery code: \(rc)") { Text("Share").frame(maxWidth: .infinity) }
                    .buttonStyle(.brutal(Brand.paper, Brand.ink, compact: true))
            }
            Button("I've saved it") { model.didSignIn() }.buttonStyle(.brutal)
        }
    }

    // MARK: - Pieces

    private func field(_ placeholder: String, text: Binding<String>, field: Field, secure: Bool = false) -> some View {
        Group {
            if secure {
                SecureField("", text: text, prompt: Text(placeholder).foregroundStyle(Brand.muted))
            } else {
                TextField("", text: text, prompt: Text(placeholder).foregroundStyle(Brand.muted))
            }
        }
        .focused($focus, equals: field)
        .accessibilityIdentifier("field-\(field)")
        .font(.sans(19, weight: .medium))
        .foregroundStyle(Brand.ink)
        .tint(accent)
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            Rectangle().fill(focus == field ? accent : Brand.hairline).frame(height: focus == field ? 2 : 1)
        }
    }

    private func message(_ text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle().fill(color).frame(width: 3)
            Text(text).font(.sans(14, weight: .semibold)).foregroundStyle(color == Brand.red ? Brand.red : Brand.ink)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 14)
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.uppercased()).font(.mono(10)).foregroundStyle(Brand.ink).underline(true, color: Brand.hairline)
        }
    }

    private func switchTo(_ m: Mode) {
        withAnimation(.snappy) { mode = m }
        error = nil
        success = nil
        codeSent = false
        code = ""
    }

    private func submit() {
        guard !loading else { return }
        error = nil
        success = nil
        let mail = email.trimmingCharacters(in: .whitespaces)
        guard mail.contains("@") else { error = String(localized: "Enter a valid email."); return }

        // Email reset, step 1: just send the code.
        if mode == .reset && emailReset && !codeSent {
            loading = true
            Task {
                defer { loading = false }
                do {
                    try await APIClient.shared.sendResetCode(email: mail)
                    codeSent = true
                    success = "If an account exists for \(mail), a code is on its way. Check your inbox."
                    focus = .code
                } catch { self.error = error.localizedDescription }
            }
            return
        }

        guard password.count >= (mode == .login ? 1 : 8) else {
            error = mode == .login ? String(localized: "Enter your password.") : String(localized: "Password must be at least 8 characters.")
            return
        }
        if mode == .reset && code.trimmingCharacters(in: .whitespaces).isEmpty {
            error = String(localized: "Enter the code.")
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
                    // With email reset available, no recovery code to write down.
                    if !emailReset, let rc = res.user?.recoveryCode {
                        newRecoveryCode = rc
                    } else {
                        model.didSignIn()
                    }
                case .reset:
                    if emailReset {
                        try await APIClient.shared.resetPassword(email: mail, emailCode: code, newPassword: password)
                    } else {
                        try await APIClient.shared.resetPassword(email: mail, recoveryCode: code, newPassword: password)
                    }
                    switchTo(.login)
                    success = String(localized: "Password changed. Log in with the new one.")
                    password = ""
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
