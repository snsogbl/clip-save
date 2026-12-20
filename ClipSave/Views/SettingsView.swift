import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @State private var showPasswordDialog = false
    @State private var showScriptManager = false
    @State private var isRecordingHotkey = false
    @State private var hotkeyMessage = ""
    @State private var hotkeyMessageIsError = false
    @State private var recordingPreview = ""

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                HStack {
                    Text(state.t("settings.title"))
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button {
                        state.showSettings = false
                    } label: {
                        Text(state.t("common.close"))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 44)
            Divider().opacity(0.5)
            ScrollView {
                VStack(spacing: 10) {
                    securitySection
                    generalSection
                    interfaceSection
                    scriptsSection
                    aboutSection
                    donationSection
                }
                .padding(14)
            }
        }
        .frame(width: 600, height: 700)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            state.syncLoginItemState()
        }
        .sheet(isPresented: $showPasswordDialog) {
            PasswordDialogView().environmentObject(state)
        }
        .sheet(isPresented: $showScriptManager) {
            ScriptManagerView().environmentObject(state)
        }
    }

    // MARK: - Security

    private var securitySection: some View {
        SettingsSectionCard(title: state.t("settings.security")) {
            SettingRow(showDivider: state.settings.password.isEmpty ? false : true) {
                SettingTitle(state.t("settings.appPassword"), subtitle: state.t("settings.passwordDesc"))
            } trailing: {
                Button {
                    showPasswordDialog = true
                } label: {
                    Text(state.settings.password.isEmpty ? state.t("settings.setPassword") : state.t("settings.changePassword"))
                }
                .buttonStyle(SoftButtonStyle(compact: true))
            }
            if !state.settings.password.isEmpty {
                SettingRow(showDivider: false) {
                    SettingTitle(state.t("settings.removePassword"), subtitle: state.t("settings.removePasswordDesc"))
                } trailing: {
                    HStack(spacing: 6) {
                        Button {
                            state.confirm(title: state.t("message.removePasswordTitle"),
                                          message: state.t("message.removePasswordConfirm"),
                                          confirmText: state.t("passwordDialog.confirm"),
                                          cancelText: state.t("passwordDialog.cancel")) {
                                state.settings.password = ""
                                ToastPresenter.shared.show(state.t("message.removePasswordSuccess"))
                            }
                        } label: {
                            Text(state.t("settings.removePassword"))
                        }
                        .buttonStyle(SoftButtonStyle(danger: true, compact: true))

                        Button {
                            state.lockApp()
                        } label: {
                            Text(state.t("settings.lock"))
                        }
                        .buttonStyle(SoftButtonStyle(compact: true))
                    }
                }
            }
        }
    }

    // MARK: - General

    private var generalSection: some View {
        SettingsSectionCard(title: state.t("settings.general")) {
            SettingRow {
                SettingTitle(state.t("settings.autoClean"), subtitle: state.t("settings.autoCleanDesc"))
            } trailing: {
                Toggle("", isOn: $state.settings.autoClean)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            if state.settings.autoClean {
                SettingRow {
                    SettingTitle(state.t("settings.retentionDays"), subtitle: state.t("settings.retentionDaysDesc"))
                } trailing: {
                    HStack(spacing: 6) {
                        Text("\(state.settings.retentionDays)")
                            .font(.system(size: 13, design: .monospaced))
                            .frame(width: 34, alignment: .trailing)
                        Stepper("", value: Binding(get: { state.settings.retentionDays }, set: { state.settings.retentionDays = max(1, min(365, $0)) }), in: 1...365)
                            .labelsHidden()
                    }
                }
            }
            SettingRow {
                SettingTitle(state.t("settings.hotkey"),
                             subtitle: state.t("settings.hotkeyDesc", HotkeySpec.parse(state.settings.hotkey)?.display ?? state.settings.hotkey))
            } trailing: {
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(isRecordingHotkey && !recordingPreview.isEmpty ? recordingPreview : hotkeyDisplay)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.5))
                        Button {
                            hotkeyMessage = ""
                            hotkeyMessageIsError = false
                            recordingPreview = ""
                            isRecordingHotkey = true
                        } label: {
                            Text(isRecordingHotkey ? state.t("settings.recording") : state.t("settings.record"))
                        }
                        .buttonStyle(SoftButtonStyle(compact: true))
                        .disabled(isRecordingHotkey)
                    }
                    if isRecordingHotkey {
                        Text(state.t("settings.recordingPlaceholder"))
                            .font(.system(size: 11))
                            .foregroundStyle(.clipSecondary)
                    }
                    if !hotkeyMessage.isEmpty {
                        Text(hotkeyMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(hotkeyMessageIsError ? .clipDanger : .clipSuccess)
                            .frame(maxWidth: 280, alignment: .trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .background(
                    HotkeyCaptureView(isRecording: isRecordingHotkey,
                                      onKey: { raw in
                        if let error = state.setHotkey(raw) {
                            hotkeyMessage = error
                            hotkeyMessageIsError = true
                        } else {
                            hotkeyMessage = ""
                            hotkeyMessageIsError = false
                        }
                        recordingPreview = ""
                        isRecordingHotkey = false
                    }, onCancel: {
                        recordingPreview = ""
                        isRecordingHotkey = false
                    }, onInvalid: { message in
                        hotkeyMessage = message
                        hotkeyMessageIsError = true
                        recordingPreview = ""
                        isRecordingHotkey = false
                    }, onModifiers: { display in
                        recordingPreview = display
                    })
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                )
            }
            SettingRow {
                SettingTitle(state.t("settings.doubleClickPaste"), subtitle: state.t("settings.doubleClickPasteDesc"))
            } trailing: {
                Toggle("", isOn: $state.settings.doubleClickPaste)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            SettingRow {
                SettingTitle(state.t("settings.backgroundMode"), subtitle: state.t("settings.backgroundModeDesc"))
            } trailing: {
                Toggle("", isOn: $state.settings.backgroundMode)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            SettingRow {
                SettingTitle(state.t("settings.autoStart"), subtitle: state.t("settings.autoStartDescMac"))
            } trailing: {
                Toggle("", isOn: Binding(get: { state.settings.autoStart }, set: { state.setAutoStart($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            SettingRow(showDivider: false) {
                SettingTitle(state.t("settings.clearAll"), subtitle: state.t("settings.clearAllDesc"))
            } trailing: {
                Button {
                    state.clearAllItems()
                } label: {
                    Text(state.t("settings.clearAllButton"))
                }
                .buttonStyle(SoftButtonStyle(danger: true, compact: true))
            }
        }
    }

    private var hotkeyDisplay: String {
        HotkeySpec.parse(state.settings.hotkey)?.display ?? state.settings.hotkey
    }

    // MARK: - Interface

    private var interfaceSection: some View {
        SettingsSectionCard(title: state.t("settings.interface")) {
            SettingRow {
                SettingTitle(state.t("settings.pageSize"), subtitle: state.t("settings.pageSizeDesc"))
            } trailing: {
                HStack(spacing: 6) {
                    TextField("", value: Binding(get: { state.settings.pageSize }, set: { state.settings.pageSize = max(10, min(200, $0)) }), formatter: NumberFormatter())
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 54)
                    Stepper("", value: Binding(get: { state.settings.pageSize }, set: { state.settings.pageSize = max(10, min(200, $0)) }), in: 10...200, step: 10)
                        .labelsHidden()
                }
            }
            SettingRow(showDivider: false) {
                SettingTitle(state.t("settings.language"), subtitle: state.t("settings.languageDesc"))
            } trailing: {
                Picker("", selection: Binding(get: { state.settings.language }, set: { newValue in
                    state.settings.language = newValue
                    ToastPresenter.shared.show(state.t("message.settingsSaved"))
                })) {
                    ForEach(Localization.supportedLanguages, id: \.self) { lang in
                        Text(Localization.languageDisplayName(lang)).tag(lang)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            }
        }
    }

    // MARK: - Scripts

    private var scriptsSection: some View {
        SettingsSectionCard(title: state.t("settings.scripts.title")) {
            SettingRow(showDivider: false) {
                SettingTitle(state.t("settings.scripts.manage"), subtitle: state.t("settings.scripts.desc"))
            } trailing: {
                Button {
                    showScriptManager = true
                } label: {
                    Text(state.t("settings.scripts.manageButton"))
                }
                .buttonStyle(SoftButtonStyle(compact: true))
            }
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        SettingsSectionCard(title: state.t("settings.about")) {
            aboutRow(state.t("settings.appName"), state.t("app.name"))
            aboutRow(state.t("settings.version"), state.t("app.version"))
            aboutRow(state.t("settings.description"), state.t("app.description"), divider: false)
        }
    }

    private func aboutRow(_ label: String, _ value: String, divider: Bool = true) -> some View {
        SettingRow(showDivider: divider) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.clipSecondary)
                .frame(width: 90, alignment: .leading)
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(.clipLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
        } trailing: {
            EmptyView()
        }
    }

    // MARK: - Donation

    private var donationSection: some View {
        SettingsSectionCard(title: "💗 \(state.t("settings.donationTitle"))") {
            VStack(spacing: 10) {
                Text(state.t("settings.donationDesc"))
                Text(state.t("settings.donationImpact"))
                Text(state.t("settings.donationMotivation"))
                    .fontWeight(.medium)
                Divider().opacity(0.5)
                Text(state.t("settings.donationScan"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.clipSecondary)
                if let url = Bundle.main.url(forResource: "donation", withExtension: "png"),
                   let image = NSImage(contentsOf: url) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 220, height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                }
                Text("\"\(state.t("settings.donationCoffee")) ☕\"")
                    .font(.system(size: 11.5))
                    .italic()
                    .foregroundStyle(.clipSecondary)
                Button {
                    if let url = URL(string: "https://github.com/snsogbl/clip-save") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label(state.t("settings.donationStar"), systemImage: "star.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .padding(.top, 2)
            }
            .font(.system(size: 13))
            .foregroundStyle(.clipLabel)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct PasswordDialogView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var errorMessage = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(state.t("passwordDialog.title"))
                .font(.system(size: 14, weight: .semibold))

            VStack(alignment: .leading, spacing: 5) {
                Text(state.t("passwordDialog.newPassword"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.clipSecondary)
                SecureField(state.t("passwordDialog.newPlaceholder"), text: $newPassword)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { save() }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(state.t("passwordDialog.confirmPassword"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.clipSecondary)
                SecureField(state.t("passwordDialog.confirmPlaceholder"), text: $confirmPassword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { save() }
            }

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(.clipDanger)
            }

            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text(state.t("passwordDialog.cancel"))
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                Button {
                    save()
                } label: {
                    Text(state.t("passwordDialog.confirm"))
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { focused = true }
        }
    }

    private func save() {
        if newPassword.isEmpty {
            errorMessage = state.t("passwordDialog.passwordRequired")
            return
        }
        if newPassword != confirmPassword {
            errorMessage = state.t("passwordDialog.passwordMismatch")
            return
        }
        if newPassword.count < 4 {
            errorMessage = state.t("passwordDialog.passwordTooShort")
            return
        }
        state.settings.password = PasswordHasher.hash(newPassword)
        ToastPresenter.shared.show(state.t("passwordDialog.success"))
        dismiss()
    }
}
