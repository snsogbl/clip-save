import SwiftUI

struct ClipboardTextView: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem

    @State private var decodedText = ""
    @State private var translatedText = ""
    @State private var translateFrom = "zh"
    @State private var translateTo = "en"
    @State private var translating = false

    private var text: String { item.content }

    private var needsURIDecoding: Bool {
        text.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil
    }

    private var needsUnicodeDecoding: Bool {
        text.range(of: #"\\u[0-9A-Fa-f]{4}"#, options: .regularExpression) != nil
    }

    private var isCodeLike: Bool {
        Self.checkIsCode(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(text)
                .font(.system(size: 14.5, design: isCodeLike ? .monospaced : .default))
                .foregroundStyle(.clipLabel)
                .lineSpacing(isCodeLike ? 2 : 5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !state.isSayPlaying || needsURIDecoding || needsUnicodeDecoding {
                HStack(spacing: 8) {
                    if state.isSayPlaying {
                        Button {
                            state.stopSpeech()
                        } label: {
                            Label(state.t("components.text.stop"), systemImage: "pause.circle")
                        }
                        .buttonStyle(SoftButtonStyle(compact: true))
                    } else {
                        Button {
                            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                ToastPresenter.shared.show(state.t("components.text.playEmpty"), isError: true)
                            } else {
                                SpeechService.shared.speak(text)
                            }
                        } label: {
                            Label(state.t("components.text.play"), systemImage: "play.circle")
                        }
                        .buttonStyle(SoftButtonStyle(compact: true))
                    }

                    if needsURIDecoding {
                        Button {
                            toggleURIDecode()
                        } label: {
                            Label(state.t("components.text.decodeUri"), systemImage: "link")
                        }
                        .buttonStyle(SoftButtonStyle(compact: true))
                    }
                    if needsUnicodeDecoding {
                        Button {
                            toggleUnicodeDecode()
                        } label: {
                            Label(state.t("components.text.decodeUnicode"), systemImage: "doc.text")
                        }
                        .buttonStyle(SoftButtonStyle(compact: true))
                    }
                }
            }

            if !decodedText.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Divider().opacity(0.6)
                    Text(state.t("components.text.decodedText"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.clipLabel)
                    Text(decodedText)
                        .font(.system(size: 14))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.035)))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.clipSeparator.opacity(0.7), lineWidth: 1))
                }
            }

            if !translatedText.isEmpty || translating {
                VStack(alignment: .leading, spacing: 8) {
                    Divider().opacity(0.6)
                    HStack(spacing: 8) {
                        Text(state.t("components.text.translatedText"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.clipLabel)
                        Picker("", selection: $translateFrom) {
                            ForEach(TranslationService.languages, id: \.code) { lang in
                                Text(languageName(lang.code)).tag(lang.code)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 96)
                        .onChange(of: translateFrom) { _, _ in translateWithSelection() }

                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 10))
                            .foregroundStyle(.clipSecondary)

                        Picker("", selection: $translateTo) {
                            ForEach(TranslationService.languages, id: \.code) { lang in
                                Text(languageName(lang.code)).tag(lang.code)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 96)
                        .onChange(of: translateTo) { _, _ in translateWithSelection() }

                        if translating {
                            ProgressView().controlSize(.small)
                        }
                        Spacer()
                    }
                    if !translatedText.isEmpty {
                        Text(translatedText)
                            .font(.system(size: 14))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.035)))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.clipSeparator.opacity(0.7), lineWidth: 1))
                    }
                }
            }
        }
        .onChange(of: state.translateRequestToken) { _, _ in
            translateText()
        }
    }

    private func languageName(_ code: String) -> String {
        state.t("components.language.\(code)")
    }

    private func toggleURIDecode() {
        if let decoded = text.removingPercentEncoding {
            decodedText = decoded
        } else {
            decodedText = state.t("components.text.decodeFailed", "无效的 URI 编码")
        }
    }

    private func toggleUnicodeDecode() {
        let pattern = #"\\u([0-9A-Fa-f]{4})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let ns = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { decodedText = text; return }
        var output = text
        for match in matches.reversed() {
            if match.numberOfRanges >= 2 {
                let hex = ns.substring(with: match.range(at: 1))
                if let value = UInt32(hex, radix: 16), let scalar = UnicodeScalar(value) {
                    let range = Range(match.range(at: 0), in: output)
                    if let range {
                        output.replaceSubrange(range, with: String(Character(scalar)))
                    }
                }
            }
        }
        decodedText = output
    }

    private func translateText() {
        let isChinese = text.range(of: #"[\u4e00-\u9fa5]"#, options: .regularExpression) != nil
        translateFrom = isChinese ? "zh" : "en"
        translateTo = isChinese ? "en" : "zh"
        performTranslate(from: translateFrom, to: translateTo)
    }

    private func translateWithSelection() {
        performTranslate(from: translateFrom, to: translateTo)
    }

    private func performTranslate(from: String, to: String) {
        translating = true
        let current = text
        Task {
            let result = await TranslationService.translate(text: current, from: from, to: to)
            await MainActor.run {
                if item.content == current {
                    translatedText = result
                }
                translating = false
            }
        }
    }

    static func checkIsCode(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if text.count > 50_000 { return false }
        let lines = text.components(separatedBy: .newlines)
        if lines.count > 2000 { return false }

        let patterns = [
            #"function\s+\w+"#,
            #"\b(class|interface|enum|struct)\b"#,
            #"\b(import|export)\b"#,
            #"\b(let|const|var)\b"#,
            #"\b(if|else|for|while|switch|case|return)\b[^{;]*[({;]"#,
            #"=>"#,
            #"#include\b|using\s+namespace\b|template\s*<"#,
            #"SELECT\s+.+\s+FROM\b|INSERT\s+INTO\b|UPDATE\b|DELETE\s+FROM\b"#,
            #"//|/\*|\*/"#,
            #"^\s*#!/m"#,
            #"^\s*<\w+[^>]*>.*<\/\w+>\s*$"#
        ]
        var score = 0
        for p in patterns {
            if text.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil {
                score += 1
                if score >= 2 { break }
            }
        }
        let isJsonLike = text.range(of: #"^\s*[\[{][\s\S]*[\]}]\s*$"#, options: .regularExpression) != nil &&
            text.range(of: #""\s*[\w$-]+\s*"\s*:"#, options: .regularExpression) != nil
        if isJsonLike { score += 2 }
        let symbols = text.filter { "{}();=<>[]".contains($0) }.count
        let density = Double(symbols) / Double(max(text.count, 1))
        let indented = lines.filter { $0.hasPrefix("  ") || $0.hasPrefix("\t") }.count
        if density > 0.02 { score += 1 }
        if Double(indented) / Double(max(lines.count, 1)) > 0.2 { score += 1 }
        return score >= 2
    }
}
