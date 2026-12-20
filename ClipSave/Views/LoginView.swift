import SwiftUI
import AppKit

struct LoginView: View {
    @EnvironmentObject private var state: AppState
    @State private var password = ""
    @State private var errorMessage = ""
    @FocusState private var passwordFocused: Bool

    var body: some View {
        ZStack {
            VStack(spacing: 14) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 64, height: 64)
                VStack(spacing: 4) {
                    Text(state.t("app.name"))
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(state.t("login.title"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 10) {
                    SecureField(state.t("login.passwordPlaceholder"), text: $password)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
                        .frame(width: 250)
                        .focused($passwordFocused)
                        .onSubmit { submit() }

                    Button(action: submit) {
                        Text(state.t("login.unlockButton"))
                            .frame(width: 250)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.defaultAction)

                    if !errorMessage.isEmpty {
                        Text(errorMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .frame(width: 270)
                    }
                }
                .padding(.top, 4)

                VStack(spacing: 3) {
                    Text(state.t("login.forgotPassword"))
                    Text(state.t("login.dbLocation"))
                }
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.top, 6)
            }
            .padding(32)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                passwordFocused = true
            }
        }
    }

    private func submit() {
        if password.isEmpty {
            errorMessage = state.t("login.passwordRequired")
            return
        }
        if state.unlock(password: password) {
            errorMessage = ""
            password = ""
        } else {
            errorMessage = state.t("login.passwordError")
        }
    }
}
