import AppKit
import SwiftUI
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    private var languageObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        CrashLogger.install()
        let state = AppState.shared
        WindowManager.shared.createWindow()
        buildMainMenu()
        languageObserver = NotificationCenter.default.addObserver(forName: Notification.Name("ClipSaveLanguageChanged"),
                                                                   object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.buildMainMenu() }
        }
        state.startServices()
        WindowManager.shared.showWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowManager.shared.showWindow()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        WindowManager.shared.prepareForTerminate()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.shutdown()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - Main menu

    private func buildMainMenu() {
        let state = AppState.shared
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu(title: state.t("app.name"))
        appItem.submenu = appMenu

        appMenu.addItem(makeItem("About \(state.t("app.name"))", action: #selector(AppState.menuShowAbout), target: state, key: "b"))
        if #available(macOS 14.0, *) {} // no-op
        let hideItem = makeItem("Hide \(state.t("app.name"))", action: #selector(AppState.menuHideWindow), target: state, key: "h")
        appMenu.addItem(hideItem)
        let showItem = makeItem("Show \(state.t("app.name"))", action: #selector(AppState.menuShowWindow), target: state, key: "o")
        appMenu.addItem(showItem)
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem("Settings \(state.t("app.name"))", action: #selector(AppState.menuShowSettings), target: state, key: ","))
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit \(state.t("app.name"))", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.target = NSApp
        appMenu.addItem(quitItem)

        // Edit menu (standard responder actions)
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(makeResponderItem("Undo", action: Selector(("undo:")), key: "z"))
        let redo = makeResponderItem("Redo", action: Selector(("redo:")), key: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(makeResponderItem("Cut", action: #selector(NSText.cut(_:)), key: "x"))
        editMenu.addItem(makeResponderItem("Copy", action: #selector(NSText.copy(_:)), key: "c"))
        editMenu.addItem(makeResponderItem("Paste", action: #selector(NSText.paste(_:)), key: "v"))
        editMenu.addItem(makeResponderItem("Select All", action: #selector(NSText.selectAll(_:)), key: "a"))
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem(state.t("menu.search"), action: #selector(AppState.menuSearch), target: state, key: "f"))

        // Display menu
        let displayItem = NSMenuItem()
        mainMenu.addItem(displayItem)
        let displayMenu = NSMenu(title: state.t("menu.display"))
        displayItem.submenu = displayMenu

        displayMenu.addItem(makeItem(state.t("menu.showWindow"), action: #selector(AppState.menuShowWindow), target: state, key: "0"))
        displayMenu.addItem(.separator())
        let listItem = makeItem(state.t("menu.list"), action: #selector(AppState.menuSwitchAll), target: state, key: String(UnicodeScalar(NSLeftArrowFunctionKey)!))
        displayMenu.addItem(listItem)
        let favItem = makeItem(state.t("menu.favorite"), action: #selector(AppState.menuSwitchFav), target: state, key: String(UnicodeScalar(NSRightArrowFunctionKey)!))
        displayMenu.addItem(favItem)
        displayMenu.addItem(.separator())
        displayMenu.addItem(makeItem(state.t("menu.prev"), action: #selector(AppState.menuPrev), target: state, key: String(UnicodeScalar(NSUpArrowFunctionKey)!)))
        displayMenu.addItem(makeItem(state.t("menu.next"), action: #selector(AppState.menuNext), target: state, key: String(UnicodeScalar(NSDownArrowFunctionKey)!)))
        displayMenu.addItem(.separator())
        displayMenu.addItem(makeItem(state.t("menu.copyCurrent"), action: #selector(AppState.menuCopyCurrent), target: state, key: "\r"))
        displayMenu.addItem(makeItem(state.t("menu.deleteCurrent"), action: #selector(AppState.menuDeleteCurrent), target: state, key: "\u{8}"))
        displayMenu.addItem(makeItem(state.t("menu.favoriteCurrent"), action: #selector(AppState.menuFavoriteCurrent), target: state, key: "d"))
        displayMenu.addItem(makeItem(state.t("menu.runScript"), action: #selector(AppState.menuRunScript), target: state, key: "r"))
        displayMenu.addItem(makeItem(state.t("menu.playCurrent"), action: #selector(AppState.menuPlayCurrent), target: state, key: "p"))
        displayMenu.addItem(makeItem(state.t("menu.translateCurrent"), action: #selector(AppState.menuTranslateCurrent), target: state, key: "t"))

        NSApp.mainMenu = mainMenu
    }

    private func makeItem(_ title: String, action: Selector, target: AnyObject, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        item.keyEquivalentModifierMask = [.command]
        return item
    }

    private func makeResponderItem(_ title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = nil
        item.keyEquivalentModifierMask = [.command]
        return item
    }
}
