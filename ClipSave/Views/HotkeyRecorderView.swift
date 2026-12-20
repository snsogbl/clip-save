import SwiftUI
import AppKit
import Carbon.HIToolbox

/// 快捷键录制器：使用局部 NSEvent 监听，确保菜单快捷键（⌘C/⌘W 等）也能被录制，
/// 同时不会触发菜单或丢失按键；按 Esc 取消，5 秒无操作自动结束。
struct HotkeyCaptureView: NSViewRepresentable {
    let isRecording: Bool
    let onKey: (String) -> Void
    let onCancel: () -> Void
    let onInvalid: (String) -> Void
    let onModifiers: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
        if isRecording {
            context.coordinator.startIfNeeded()
        } else {
            context.coordinator.stop()
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator {
        var parent: HotkeyCaptureView?
        private var monitor: Any?
        private var timeoutWork: DispatchWorkItem?

        func startIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                guard let self else { return event }
                if event.type == .flagsChanged {
                    let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
                    let parts = HotkeySpec.modifiersString(from: flags).rawParts
                    let display = parts.map { part -> String in
                        switch part {
                        case "Control": return "⌃"
                        case "Option": return "⌥"
                        case "Shift": return "⇧"
                        case "Command": return "⌘"
                        default: return ""
                        }
                    }.joined()
                    self.parent?.onModifiers(display)
                    return nil
                }
                if event.keyCode == 53 { // Esc 取消
                    self.stop()
                    self.parent?.onCancel()
                    return nil
                }
                let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
                let (_, carbon) = HotkeySpec.modifiersString(from: flags)
                let primary: UInt32 = UInt32(cmdKey | optionKey | controlKey)
                guard carbon & primary != 0 else {
                    NSSound.beep()
                    self.stop()
                    self.parent?.onInvalid("快捷键必须包含 Control、Command、Option 中的至少一个修饰键")
                    return nil
                }
                let raw = HotkeySpec.rawString(keyCode: UInt32(event.keyCode), modifiers: carbon)
                guard HotkeySpec.parse(raw) != nil else {
                    NSSound.beep()
                    self.stop()
                    self.parent?.onInvalid("不支持的主键")
                    return nil
                }
                self.stop()
                self.parent?.onKey(raw)
                return nil
            }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.stop()
                self.parent?.onCancel()
            }
            timeoutWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            timeoutWork?.cancel()
            timeoutWork = nil
        }
    }
}
