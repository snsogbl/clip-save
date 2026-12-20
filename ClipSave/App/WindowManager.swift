import AppKit
import SwiftUI

@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    static let shared = WindowManager()

    var window: NSWindow?
    private var hostingController: NSViewController?
    private var forceQuit = false
    private var userAlwaysOnTop = false
    private var keyMonitor: Any?
    private var temporaryFloatWork: DispatchWorkItem?
    private var didSetup = false

    private override init() {
        super.init()
    }

    func createWindow() {
        guard window == nil else { return }
        let state = AppState.shared
        let root = RootView().environmentObject(state)
        let hosting = NSHostingController(rootView: root)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        win.title = "剪存"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = false
        win.minSize = NSSize(width: 360, height: 360)
        let contentRect = NSRect(x: 0, y: 0, width: 1280, height: 800)
        let hostingView = hosting.view
        hostingView.frame = contentRect
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingController = hosting
        win.contentView = Self.makeGlassContainer(content: hostingView, frame: contentRect)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.collectionBehavior = [.moveToActiveSpace]
        win.setContentSize(NSSize(width: 1280, height: 800))
        win.center()
        win.setFrameAutosaveName("ClipSaveMainWindow")
        window = win
        installKeyMonitor()
    }

    /// macOS 26+ uses NSGlassEffectView (Liquid Glass); older systems fall back to NSVisualEffectView.
    private static func makeGlassContainer(content: NSView, frame: NSRect) -> NSView {
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: frame)
            glass.autoresizingMask = [.width, .height]
            glass.setValue(CGFloat(12), forKey: "cornerRadius")
            glass.setValue(true, forKey: "clipsToBounds")
            content.frame = glass.bounds
            glass.setValue(content, forKey: "contentView")
            return glass
        }
        let effect = NSVisualEffectView(frame: frame)
        effect.material = .underWindowBackground
        effect.blendingMode = .behindWindow
        effect.state = .followsWindowActiveState
        effect.autoresizingMask = [.width, .height]
        effect.addSubview(content)
        return effect
    }

    func showWindow() {
        guard let window else { return }
        PreviousAppTracker.shared.recordFrontmostIfOther()
        let wasHidden = !window.isVisible
        if #available(macOS 14.0, *) {
            NSApp.activate()
        }
        NSApp.activate(ignoringOtherApps: true)
        if wasHidden {
            centerIfNeeded(window)
        }
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        if !userAlwaysOnTop {
            window.level = .floating
            temporaryFloatWork?.cancel()
            let work = DispatchWorkItem { [weak self, weak window] in
                guard let self, let window, !self.userAlwaysOnTop else { return }
                window.level = .normal
            }
            temporaryFloatWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
        if wasHidden {
            let state = AppState.shared
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                state.windowDidShow()
            }
        }
    }

    private func centerIfNeeded(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let screen else { return }
        let screenFrame = screen.frame
        let frame = window.frame
        let center = NSPoint(x: screenFrame.midX, y: screenFrame.midY)
        let currentCenter = NSPoint(x: frame.midX, y: frame.midY)
        if !screenFrame.contains(currentCenter) || !window.isOnActiveSpace {
            let x = center.x - frame.width / 2
            let y = center.y - frame.height / 2
            window.setFrameOrigin(NSPoint(x: max(screenFrame.minX, min(x, screenFrame.maxX - frame.width)),
                                          y: max(screenFrame.minY, min(y, screenFrame.maxY - frame.height))))
        }
    }

    func hideWindow() {
        window?.orderOut(nil)
    }

    func setAlwaysOnTop(_ on: Bool) {
        userAlwaysOnTop = on
        window?.level = on ? .floating : .normal
    }

    func prepareForTerminate() {
        forceQuit = true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if forceQuit { return true }
        hideWindow()
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // no-op
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalEvent(event)
        }
    }

    private func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        let state = AppState.shared
        guard let window, NSApp.keyWindow === window else {
            state.isCommandPressed = event.modifierFlags.contains(.command)
            return event
        }
        // Do not intercept keys while a sheet / modal is attached
        if window.attachedSheet != nil {
            state.isCommandPressed = false
            return event
        }
        if state.locked {
            state.isCommandPressed = false
            return event
        }

        if event.type == .flagsChanged {
            state.isCommandPressed = event.modifierFlags.contains(.command)
            return event
        }
        if event.type == .keyUp {
            state.isCommandPressed = event.modifierFlags.contains(.command)
            return event
        }

        // keyDown
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.contains(.command) { state.isCommandPressed = true }

        if event.keyCode == 53 { // Esc
            if !state.isCommandPressed && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                state.hideWindow()
                return nil
            }
        }

        guard flags.contains(.command), !flags.contains(.option), !flags.contains(.control) else {
            if !flags.contains(.command) { state.isCommandPressed = false }
            return event
        }

        let chars = event.charactersIgnoringModifiers ?? ""
        if flags == [.command] {
            if event.keyCode == 51 || event.keyCode == 117 { // Backspace/forward delete
                state.deleteCurrent()
                return nil
            }
            switch chars.lowercased() {
            case "w":
                state.hideWindow()
                return nil
            case "f":
                state.focusSearchToken = UUID()
                return nil
            case "1", "2", "3", "4", "5", "6", "7", "8", "9":
                if let num = Int(chars) { state.pasteByIndex(num - 1) }
                return nil
            default:
                break
            }
            switch event.keyCode {
            case 126: state.selectPrev(); return nil       // Up
            case 125: state.selectNext(); return nil       // Down
            case 123: state.switchTab(.all); return nil    // Left
            case 124: state.switchTab(.fav); return nil    // Right
            case 36, 76: state.autoPasteCurrent(); return nil // Return / Enter
            default: break
            }
        }
        return event
    }
}
