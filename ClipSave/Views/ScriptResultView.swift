import SwiftUI

struct ScriptResultView: View {
    @EnvironmentObject private var state: AppState
    let itemID: String
    let result: ScriptResult

    private var timeString: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: result.timestamp)
    }

    var body: some View {
        GroupPanel(padding: 0, corner: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if result.status == .executing {
                        ProgressView().controlSize(.small)
                        Text(result.scriptName ?? state.t("scripts.executing"))
                            .font(.system(size: 12.5, weight: .semibold))
                    } else {
                        Text(result.error != nil ? state.t("scripts.executeError") : state.t("scripts.executeSuccess"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(result.error != nil ? Color.clipDanger : Color.primary)
                        Button {
                            state.copyText(result.formattedReturnValue)
                        } label: {
                            Text(state.t("main.copy"))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        if let name = result.scriptName, !name.isEmpty {
                            Text(name)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Text(timeString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                if result.status == .executing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("\(state.t("scripts.executing")): \(result.scriptName ?? "")")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.04)))
                } else if let error = result.error, !error.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                        Text(error)
                            .font(.system(size: 12))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.clipDanger)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.clipDanger.opacity(0.08)))
                }

                if let value = result.returnValue, result.status == .streaming || result.status == .completed {
                    ScrollView {
                        Text(result.formattedReturnValue)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9)
                    }
                    .frame(maxHeight: 260, alignment: .top)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.045)))
                    .overlay(alignment: .trailing) {
                        if result.status == .streaming {
                            ProgressView().controlSize(.small).padding(8)
                        }
                    }
                    .id(String(describing: value))
                } else if result.status != .executing && result.status != .streaming && result.error == nil {
                    Text(state.t("scripts.noReturnValue"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(8)
                }
            }
        }
    }
}
