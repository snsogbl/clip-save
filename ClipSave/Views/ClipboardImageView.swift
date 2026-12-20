import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentDetailView: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem

    var body: some View {
        Group {
            switch item.contentType {
            case "Image":
                ClipboardImageView(item: item)
            case "File":
                ClipboardFileView(item: item)
            case "URL":
                ClipboardURLView(item: item)
            case "Color":
                ClipboardColorView(item: item)
            case "JSON":
                ClipboardJSONView(item: item)
            default:
                ClipboardTextView(item: item)
            }
        }
        .id(item.id)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ClipboardImageView: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem

    @State private var hasQRCode = false
    @State private var qrResult = ""
    @State private var isRecognizing = false
    @State private var showOCRText = false
    @State private var ocrTextResult = ""
    @State private var isLoadingOCR = false
    @State private var showPreview = false

    private var image: NSImage? {
        guard let data = item.imageData else { return nil }
        return NSImage(data: data)
    }

    private var imageData: Data? { item.imageData }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 480)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { showPreview = true }
                    .help("点击查看大图")
                    .sheet(isPresented: $showPreview) {
                        ImagePreviewSheet(image: image)
                    }
            } else {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text(state.t("main.loading"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.clipSecondary)
                    Spacer()
                }
                .frame(height: 180)
            }

            if !qrResult.isEmpty {
                resultCard(title: state.t("components.image.qrContent"),
                           titleColor: .clipLabel,
                           background: Color.primary.opacity(0.04),
                           border: Color.clipSeparator.opacity(0.6),
                           content: qrResult,
                           copyTitle: state.t("components.image.copy")) {
                    state.copyText(qrResult)
                }
            }

            if showOCRText && !ocrTextResult.isEmpty {
                resultCard(title: state.t("components.image.ocrText"),
                           titleColor: .clipBlue,
                           background: Color.clipBlue.opacity(0.07),
                           border: Color.clipBlue.opacity(0.3),
                           content: ocrTextResult,
                           copyTitle: state.t("components.image.copy")) {
                    state.copyText(ocrTextResult)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        saveImage()
                    } label: {
                        Text(state.t("components.image.saveToLocal"))
                    }
                    .buttonStyle(SoftButtonStyle())

                    if hasQRCode {
                        Button {
                            recognizeQR()
                        } label: {
                            Text(isRecognizing ? state.t("components.image.recognizing") : state.t("components.image.recognizeQR"))
                        }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(isRecognizing)
                    }

                    Button {
                        extractText()
                    } label: {
                        Text(isLoadingOCR ? state.t("components.image.extracting") : state.t("components.image.extractText"))
                    }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(isLoadingOCR)

                    if !item.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if state.isSayPlaying {
                            Button {
                                state.stopSpeech()
                            } label: {
                                Label(state.t("components.text.stop"), systemImage: "pause.circle")
                            }
                            .buttonStyle(SoftButtonStyle())
                        } else {
                            Button {
                                SpeechService.shared.speak(item.ocrText)
                            } label: {
                                Label(state.t("components.text.play"), systemImage: "play.circle")
                            }
                            .buttonStyle(SoftButtonStyle())
                        }
                    }
                }
            }
        }
        .task(id: item.id) {
            guard let data = imageData else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            let result: String? = await Task.detached(priority: .utility) {
                QRCodeService.recognize(in: data)
            }.value
            hasQRCode = result != nil
            if result == nil { qrResult = "" }
        }
    }

    private func resultCard(title: String, titleColor: Color, background: Color, border: Color,
                            content: String, copyTitle: String, onCopy: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(titleColor)
                Spacer()
                Button(action: onCopy) {
                    Text(copyTitle)
                }
                .buttonStyle(SoftButtonStyle(compact: true))
            }
            Text(content)
                .font(.system(size: 12.5))
                .foregroundStyle(.clipLabel)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.clipField))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(border, lineWidth: 1))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(background))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(border, lineWidth: 1))
    }

    private func recognizeQR() {
        guard !isRecognizing, let data = imageData else { return }
        isRecognizing = true
        Task {
            let result: String? = await Task.detached(priority: .userInitiated) {
                QRCodeService.recognize(in: data)
            }.value
            await MainActor.run {
                isRecognizing = false
                if let result {
                    qrResult = result
                    ToastPresenter.shared.show(state.t("components.image.qrGenerated"))
                } else {
                    ToastPresenter.shared.show(state.t("components.image.qrGenerateFailed"), isError: true)
                }
            }
        }
    }

    private func extractText() {
        guard !isLoadingOCR else { return }
        if !item.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ocrTextResult = item.ocrText
            showOCRText = true
            return
        }
        isLoadingOCR = true
        if let latest = Database.shared.clipboardItem(id: item.id), !latest.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ocrTextResult = latest.ocrText
            showOCRText = true
        } else {
            ToastPresenter.shared.show(state.t("components.image.noOCRText"), isError: true)
        }
        isLoadingOCR = false
    }

    private func saveImage() {
        guard let data = imageData else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let name = "clipboard-\(f.string(from: Date())).png"
        state.savePNG(data: data, suggestedName: name,
                      successKey: "components.image.qrSaved",
                      errorKey: "components.image.qrSaveFailed")
    }
}

struct ImagePreviewSheet: View {
    let image: NSImage
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1

    private var pixelSize: CGSize {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return CGSize(width: cg.width, height: cg.height)
        }
        return image.size
    }

    private var basePointSize: CGSize {
        let s = image.size
        return CGSize(width: max(s.width, 1), height: max(s.height, 1))
    }

    private var sheetSize: CGSize {
        let visible = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        return CGSize(width: min(1120, max(820, visible.width * 0.80)),
                      height: min(780, max(620, visible.height * 0.82)))
    }

    private var contentSize: CGSize {
        CGSize(width: sheetSize.width - 24, height: sheetSize.height - 36 - 20)
    }

    private var maxImageSize: CGSize {
        CGSize(width: max(120, contentSize.width - 16), height: max(120, contentSize.height - 16))
    }

    /// 图片适配预览区域时的缩放比例（小图允许放大，最多 4 倍）
    private var fitScale: CGFloat {
        let size = basePointSize
        return min(maxImageSize.width / size.width, maxImageSize.height / size.height, 4.0)
    }

    private var displayPercent: Int {
        Int(((zoom * fitScale) * 100).rounded())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("\(Int(pixelSize.width)) × \(Int(pixelSize.height))")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    zoom = max(0.25, zoom - 0.25)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .help("缩小")

                Text("\(displayPercent)%")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 52)

                Button {
                    zoom = min(6, zoom + 0.25)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .help("放大")

                Button("适应") {
                    zoom = 1
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
                .help("适应窗口")

                Button("1:1") {
                    zoom = 1 / max(fitScale, 0.01)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
                .help("实际大小 100%")

                Divider().frame(height: 14).padding(.horizontal, 2)

                Button {
                    dismiss()
                } label: {
                    Text(stateCloseText)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)

            ScrollView([.horizontal, .vertical]) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: basePointSize.width * fitScale * zoom,
                           height: basePointSize.height * fitScale * zoom)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.16), radius: 10, x: 0, y: 3)
                    .padding(8)
                    .frame(minWidth: contentSize.width, minHeight: contentSize.height, alignment: .center)
            }
            .frame(width: contentSize.width, height: contentSize.height)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .frame(width: sheetSize.width, height: sheetSize.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var stateCloseText: String { "关闭" }
}
