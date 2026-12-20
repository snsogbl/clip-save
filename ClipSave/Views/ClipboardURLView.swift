import SwiftUI

struct ClipboardURLView: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem

    @State private var isGenerating = false
    @State private var qrCodeData = ""

    private var url: String { item.content }

    private var urlParams: [(key: String, value: String)] {
        guard let qIndex = url.firstIndex(of: "?") else { return [] }
        var query = String(url[url.index(after: qIndex)...])
        if let hash = query.firstIndex(of: "#") { query = String(query[..<hash]) }
        var result: [(String, String)] = []
        for pair in query.split(separator: "&", omittingEmptySubsequences: false) {
            if pair.isEmpty { continue }
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = decode(String(parts[0]))
            let value = parts.count > 1 ? decode(String(parts[1])) : ""
            result.append((key, value))
        }
        return result
    }

    private func decode(_ s: String) -> String {
        let plus = s.replacingOccurrences(of: "+", with: " ")
        return plus.removingPercentEncoding ?? plus
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(url)
                .font(.system(size: 14.5))
                .foregroundStyle(.clipBlue)
                .lineSpacing(4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5))

            HStack(spacing: 8) {
                Button {
                    state.openURL(url)
                } label: {
                    Label(state.t("components.url.openInBrowser"), systemImage: "link")
                }
                .buttonStyle(SoftButtonStyle())

                Button {
                    generateQR()
                } label: {
                    Text(isGenerating ? state.t("components.url.generating") : state.t("components.url.generateQR"))
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(isGenerating)
            }

            if !qrCodeData.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(state.t("components.url.generatedQR"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.clipLabel)
                    if let data = Data(base64Encoded: qrCodeData), let image = NSImage(data: data) {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 200, height: 200)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(.white))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.clipSeparator.opacity(0.6), lineWidth: 1))
                    }
                    HStack(spacing: 8) {
                        Button {
                            saveQR()
                        } label: {
                            Text(state.t("components.url.saveQR"))
                        }
                        .buttonStyle(SoftButtonStyle(compact: true))
                        Button {
                            copyQR()
                        } label: {
                            Text(state.t("components.url.copyQR"))
                        }
                        .buttonStyle(SoftButtonStyle(compact: true))
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.035)))
            }

            if !urlParams.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(state.t("components.url.urlParams"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.clipLabel)
                    VStack(spacing: 0) {
                        HStack {
                            Text(state.t("components.url.key"))
                                .frame(width: 150, alignment: .leading)
                            Divider()
                            Text(state.t("components.url.value"))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.clipLabel)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 10)
                        .background(Color.primary.opacity(0.04))
                        ForEach(Array(urlParams.enumerated()), id: \.offset) { _, param in
                            Divider().opacity(0.5)
                            HStack(alignment: .top) {
                                Text(param.key)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.clipLabel)
                                    .textSelection(.enabled)
                                    .frame(width: 150, alignment: .leading)
                                Divider()
                                Text(param.value)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.clipSecondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 7)
                            .padding(.horizontal, 10)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5))
                }
            }
        }
    }

    private func generateQR() {
        guard !isGenerating else { return }
        isGenerating = true
        let content = url
        Task {
            let data: Data? = await Task.detached(priority: .userInitiated) {
                QRCodeService.generate(content: content, size: 256)
            }.value
            await MainActor.run {
                isGenerating = false
                if let data {
                    qrCodeData = data.base64EncodedString()
                    ToastPresenter.shared.show(state.t("components.url.qrGenerated"))
                } else {
                    ToastPresenter.shared.show(state.t("components.url.qrGenerateFailed"), isError: true)
                }
            }
        }
    }

    private func saveQR() {
        guard let data = Data(base64Encoded: qrCodeData) else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        state.savePNG(data: data, suggestedName: "qrcode-\(f.string(from: Date())).png",
                      successKey: "components.url.qrSaved",
                      errorKey: "components.url.qrSaveFailed")
    }

    private func copyQR() {
        guard let data = Data(base64Encoded: qrCodeData) else { return }
        state.copyImageData(data, successKey: "components.url.qrCopied", errorKey: "components.url.qrCopyFailed")
    }
}
