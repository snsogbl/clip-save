import SwiftUI
import AppKit

extension Color {
    static let clipBackground = Color(nsColor: .windowBackgroundColor)
    static let clipCard = Color(nsColor: .controlBackgroundColor)
    static let clipField = Color(nsColor: .textBackgroundColor)
    static let clipSeparator = Color(nsColor: .separatorColor)
    static let clipSecondary = Color(nsColor: .secondaryLabelColor)
    static let clipTertiary = Color(nsColor: .tertiaryLabelColor)
    static let clipLabel = Color(nsColor: .labelColor)
    static let clipAccent = Color(nsColor: .controlAccentColor)
    static let clipDanger = Color(nsColor: .systemRed)
    static let clipWarning = Color(nsColor: .systemOrange)
    static let clipBlue = Color(nsColor: .systemBlue)
    static let clipSuccess = Color(nsColor: .systemGreen)
}

extension ShapeStyle where Self == Color {
    static var clipBackground: Color { Color.clipBackground }
    static var clipCard: Color { Color.clipCard }
    static var clipField: Color { Color.clipField }
    static var clipSeparator: Color { Color.clipSeparator }
    static var clipSecondary: Color { Color.clipSecondary }
    static var clipTertiary: Color { Color.clipTertiary }
    static var clipLabel: Color { Color.clipLabel }
    static var clipAccent: Color { Color.clipAccent }
    static var clipDanger: Color { Color.clipDanger }
    static var clipWarning: Color { Color.clipWarning }
    static var clipBlue: Color { Color.clipBlue }
    static var clipSuccess: Color { Color.clipSuccess }
}

// MARK: - Native Materials

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blendingMode: NSVisualEffectView.BlendingMode = .withinWindow
    var state: NSVisualEffectView.State = .followsWindowActiveState

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

/// 透明拖拽区域，让自定义顶栏保持原生窗口可拖动行为
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}
}

final class DragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

// MARK: - Native Search Field

struct NativeSearchFieldRepresentable: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusToken: UUID
    var controlSize: NSControl.ControlSize = .regular
    let onChange: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.controlSize = controlSize
        field.font = NSFont.systemFont(ofSize: controlSize == .small ? 12 : 13)
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.bezelStyle = .roundedBezel
        field.focusRingType = .default
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.fieldAction(_:))
        field.stringValue = text
        context.coordinator.lastFocusToken = focusToken
        let captured = field
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak captured] in
            guard let captured, captured.window != nil else { return }
            captured.window?.makeFirstResponder(captured)
        }
        return field
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
        context.coordinator.parent = self
        // 中文输入法组词期间不要回写 stringValue，否则会打断 marked text，出现输入第二个字母第一个消失
        let isComposing = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if !isComposing && nsView.stringValue != text {
            nsView.stringValue = text
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { [weak nsView] in
                guard let nsView else { return }
                nsView.window?.makeFirstResponder(nsView)
            }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: NativeSearchFieldRepresentable
        var lastFocusToken = UUID()

        init(_ parent: NativeSearchFieldRepresentable) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField else { return }
            // 输入法还在组词（marked text）时先不更新搜索条件，等候选词上屏后再触发搜索
            if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
                return
            }
            propagate(field.stringValue, field: field)
        }

        @objc func fieldAction(_ sender: NSSearchField) {
            if let editor = sender.currentEditor() as? NSTextView, editor.hasMarkedText() {
                return
            }
            propagate(sender.stringValue, field: sender)
        }

        private func propagate(_ value: String, field: NSSearchField) {
            if parent.text != value {
                parent.text = value
                let callback = parent.onChange
                DispatchQueue.main.async { callback(value) }
            }
        }
    }
}

struct ClipSearchField: View {
    @Binding var text: String
    let placeholder: String
    let focusToken: UUID
    var width: CGFloat? = nil
    var height: CGFloat = 28
    var onChange: (String) -> Void = { _ in }

    var body: some View {
        NativeSearchFieldRepresentable(text: $text,
                                       placeholder: placeholder,
                                       focusToken: focusToken,
                                       controlSize: height <= 26 ? .small : .regular,
                                       onChange: onChange)
            .frame(width: width, height: height)
    }
}

// MARK: - Native-style Controls

/// 贴近 macOS 原生 bordered / borderedProminent 按钮的通用样式
struct SoftButtonStyle: ButtonStyle {
    var active: Bool = false
    var danger: Bool = false
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: active ? .semibold : .regular))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 3.5 : 5)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.clipAccent.opacity(configuration.isPressed ? 0.8 : 1))
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.regularMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0.0))
                        )
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.5)
            )
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }

    private var foregroundColor: Color {
        if active { return .white }
        if danger { return .clipDanger }
        return .primary
    }

    private var baseBackground: Color {
        if active { return .clipAccent }
        if danger { return Color.clipCard }
        return Color(nsColor: .controlBackgroundColor)
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        if active { return isPressed ? Color.clipAccent.opacity(0.8) : .clipAccent }
        if isPressed { return Color.primary.opacity(0.10) }
        return baseBackground
    }

    private var borderColor: Color {
        if active { return Color.clear }
        return Color.primary.opacity(0.12)
    }
}

struct IconCircleButton: View {
    let systemName: String
    var active: Bool = false
    var tint: Color = .clipSecondary
    var size: CGFloat = 28
    var help: String = ""
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(active ? Color.accentColor : (hovering ? Color.primary : tint))
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(hovering ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

extension View {
    /// 原生面板样式：轻量边框 + 系统控件背景，无厚重阴影
    func clipCard(padding: CGFloat = 12, corner: CGFloat = 10) -> some View {
        self
            .padding(padding)
    }
}

struct GroupPanel<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var padding: CGFloat = 12
    var corner: CGFloat = 10

    init(padding: CGFloat = 12, corner: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.content = content
        self.padding = padding
        self.corner = corner
    }

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsSectionCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5)
            )
        }
    }
}

struct SettingRow<Leading: View, Trailing: View>: View {
    let leading: Leading
    let trailing: Trailing
    var showDivider: Bool = true

    init(showDivider: Bool = true, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.leading = leading()
        self.trailing = trailing()
        self.showDivider = showDivider
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                leading
                Spacer(minLength: 12)
                trailing
            }
            .padding(.vertical, 8)
            if showDivider {
                Divider().opacity(0.45)
            }
        }
    }
}

struct SettingTitle: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(title)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.primary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct TypeBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.055)))
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxWidth, maxX), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct FlowTag: View {
    let text: String
    var tint: Color = .secondary
    var background: Color = Color.primary.opacity(0.06)
    var onClick: (() -> Void)? = nil

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(background))
            .contentShape(Rectangle())
            .onTapGesture { onClick?() }
    }
}
