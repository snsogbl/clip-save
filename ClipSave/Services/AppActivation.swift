import AppKit
import CoreGraphics
import Carbon.HIToolbox
import Foundation
import ServiceManagement

@MainActor
final class PreviousAppTracker {
    static let shared = PreviousAppTracker()

    private var previousAppPID: pid_t = 0
    private var observer: NSObjectProtocol?

    private init() {
        let center = NSWorkspace.shared.notificationCenter
        observer = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                      object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let currentPID = ProcessInfo.processInfo.processIdentifier
            if app.processIdentifier != currentPID {
                self?.previousAppPID = app.processIdentifier
            }
        }
    }

    func recordFrontmostIfOther() {
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        if front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousAppPID = front.processIdentifier
        }
    }

    var previousPID: pid_t {
        guard previousAppPID != 0 else { return 0 }
        if let app = NSRunningApplication(processIdentifier: previousAppPID), !app.isTerminated {
            return previousAppPID
        }
        previousAppPID = 0
        return 0
    }

    @discardableResult
    func activatePreviousApp() -> Bool {
        let pid = previousPID
        guard pid != 0, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            return false
        }
        return app.activate(options: [.activateIgnoringOtherApps])
    }

    func sendCmdV() {
        let keyV = CGKeyCode(kVK_ANSI_V)
        if let down = CGEvent(keyboardEventSource: nil, virtualKey: keyV, keyDown: true) {
            down.flags = .maskCommand
            down.post(tap: .cghidEventTap)
        }
        usleep(15_000)
        if let up = CGEvent(keyboardEventSource: nil, virtualKey: keyV, keyDown: false) {
            up.flags = .maskCommand
            up.post(tap: .cghidEventTap)
        }
    }

    func pasteToPreviousApp(reactivateSelf: Bool) {
        let pid = previousPID
        if pid != 0, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            app.activate(options: [.activateIgnoringOtherApps])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.sendCmdV()
                if reactivateSelf {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        PreviousAppTracker.activateSelf()
                    }
                }
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.sendCmdV()
            }
        }
    }

    static func activateSelf() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
    }
}

enum CrashLogger {
    static func install() {
        NSSetUncaughtExceptionHandler { exception in
            let stack = exception.callStackSymbols.joined(separator: "\n")
            let message = "\(Date())\nname: \(exception.name.rawValue)\nreason: \(exception.reason ?? "")\n\(stack)\n\n"
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            let dir = base.appendingPathComponent("ClipSave", isDirectory: true)
            let url = dir.appendingPathComponent("crash.log")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = message.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: url.path), let handle = try? FileHandle(forWritingTo: url) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                } else {
                    try? data.write(to: url)
                }
            }
        }
    }
}


// MARK: - Launch at Login

enum LoginItemManager {
    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    static var isEnabledOrPending: Bool {
        let s = status
        return s == .enabled || s == .requiresApproval
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) throws -> SMAppService.Status {
        let service = SMAppService.mainApp
        if enabled {
            switch service.status {
            case .enabled, .requiresApproval:
                return service.status
            default:
                try service.register()
                return service.status
            }
        } else {
            switch service.status {
            case .notRegistered, .notFound:
                return service.status
            default:
                try service.unregister()
                return service.status
            }
        }
    }
}
