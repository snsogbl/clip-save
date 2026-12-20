import SwiftUI
import AppKit

struct ClipboardColorView: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem

    @State private var currentColor: String = ""

    private var parsed: ColorValues? {
        ColorUtils.parse(currentColor.isEmpty ? item.content : currentColor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Spacer()
                ZStack {
                    Circle()
                        .fill(Color(nsColor: parsed?.nsColor ?? .lightGray))
                        .frame(width: 100, height: 100)
                        .overlay(Circle().stroke(Color.clipSeparator, lineWidth: 3))
                        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                    ColorWellView(colorString: Binding(get: { currentColor.isEmpty ? item.content : currentColor },
                                                       set: { currentColor = $0 }))
                        .frame(width: 100, height: 100)
                        .clipShape(Circle())
                        .opacity(0.015)
                }
                .help(state.t("components.color.clickToSelect"))
                Spacer()
            }
            .padding(.top, 4)

            VStack(spacing: 0) {
                valueRow(label: state.t("components.color.originalValue"),
                         value: currentColor.isEmpty ? item.content : currentColor,
                         copyValue: currentColor.isEmpty ? item.content : currentColor)
                if let parsed {
                    valueRow(label: state.t("components.color.rgb"),
                             value: parsed.rgbString,
                             copyValue: parsed.rgbString)
                    valueRow(label: state.t("components.color.hex"),
                             value: parsed.hexString,
                             copyValue: parsed.hexString)
                    if parsed.hasExplicitAlpha, let alpha = parsed.a {
                        let percent = "\(Int((alpha * 100).rounded()))%"
                        valueRow(label: state.t("components.color.alpha"),
                                 value: percent,
                                 copyValue: percent)
                    }
                }
            }
        }
        .onAppear {
            if currentColor.isEmpty { currentColor = item.content }
        }
    }

    private func valueRow(label: String, value: String, copyValue: String) -> some View {
        Button {
            state.copyText(copyValue)
        } label: {
            HStack(spacing: 12) {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 86, alignment: .leading)
                Text(value)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                Spacer()
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { Divider().opacity(0.35) }
        }
        .buttonStyle(.plain)
    }
}

struct ColorWellView: NSViewRepresentable {
    @Binding var colorString: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        well.isBordered = false
        well.target = context.coordinator
        well.action = #selector(Coordinator.colorChanged(_:))
        if let parsed = ColorUtils.parse(colorString) {
            well.color = parsed.nsColor
        }
        return well
    }

    func updateNSView(_ nsView: NSColorWell, context: Context) {
        context.coordinator.parent = self
        if let parsed = ColorUtils.parse(colorString) {
            if nsView.color.usingColorSpace(.sRGB) != parsed.nsColor.usingColorSpace(.sRGB) {
                nsView.color = parsed.nsColor
            }
        }
    }

    final class Coordinator: NSObject {
        var parent: ColorWellView
        init(_ parent: ColorWellView) { self.parent = parent }

        @objc func colorChanged(_ sender: NSColorWell) {
            let color = sender.color.usingColorSpace(.sRGB) ?? sender.color
            let r = Int(round(color.redComponent * 255))
            let g = Int(round(color.greenComponent * 255))
            let b = Int(round(color.blueComponent * 255))
            if color.alphaComponent < 0.999 {
                let a = Int(round(color.alphaComponent * 255))
                parent.colorString = String(format: "#%02X%02X%02X%02X", r, g, b, a)
            } else {
                parent.colorString = String(format: "#%02X%02X%02X", r, g, b)
            }
        }
    }
}
