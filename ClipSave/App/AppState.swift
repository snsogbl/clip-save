import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Carbon.HIToolbox

enum LeftTab: String {
    case all
    case fav
}

@MainActor
final class AppState: NSObject, ObservableObject {
    static let shared = AppState()

    // MARK: - Published state

    @Published var settings = AppSettingsData() {
        didSet {
            guard oldValue != settings else { return }
            settingsDidChange(from: oldValue)
        }
    }
    @Published var language = "zh-CN"
    @Published var locked = false

    @Published var items: [ClipboardItem] = []
    @Published var currentItem: ClipboardItem?
    @Published var leftTab: LeftTab = .all
    @Published var filterType: String = ""
    @Published var searchKeyword: String = ""
    @Published var loading = false

    @Published var showSettings = false
    @Published var showScriptSelector = false

    @Published var scriptResults: [String: ScriptResult] = [:]
    @Published var jsonEdits: [String: String] = [:]

    @Published var isAlwaysOnTop = false
    @Published var isSayPlaying = false
    @Published var isCommandPressed = false
    @Published var focusSearchToken = UUID()

    @Published var thumbnails: [String: NSImage] = [:]
    @Published var scriptsRevision = 0

    // MARK: - Private

    private let db = Database.shared
    private var streamBuffers: [String: String] = [:]
    private var searchWorkItem: DispatchWorkItem?
    private var autoCleanTimer: Timer?
    private var started = false

    private override init() {
        super.init()
        _ = db.open()
        loadSettings()
        language = settings.language
        locked = !settings.password.isEmpty
        setupCallbacks()
    }

    // MARK: - Localization

    func t(_ key: String) -> String {
        Localization.shared.string(key, language: language)
    }

    func t(_ key: String, _ positional: String...) -> String {
        Localization.shared.string(key, language: language, positional: positional)
    }

    func tn(_ key: String, _ named: [String: String]) -> String {
        Localization.shared.string(key, language: language, named: named)
    }

    // MARK: - Startup

    func startServices() {
        guard !started else { return }
        started = true

        applyActivationPolicy()
        syncLoginItemState()
        _ = HotkeyManager.shared.register(hotkeyString: settings.hotkey)
        HotkeyManager.shared.onHotkey = { [weak self] in
            self?.showWindow()
        }

        SpeechService.shared.onStarted = { [weak self] in self?.isSayPlaying = true }
        SpeechService.shared.onFinished = { [weak self] in self?.isSayPlaying = false }
        SpeechService.shared.onStopped = { [weak self] in self?.isSayPlaying = false }

        ScriptEngine.shared.streamHandler = { [weak self] type, detail in
            self?.handleStreamEvent(type: type, detail: detail)
        }

        ClipboardMonitor.shared.start()
        autoCleanIfNeeded()
        loadItems()

        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.autoCleanIfNeeded() }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoCleanTimer = timer

        UpdateChecker.shared.isBusyProvider = { [weak self] in
            guard let self else { return false }
            return self.scriptResults.values.contains { $0.status == .executing || $0.status == .streaming }
        }
        UpdateChecker.shared.scheduleAutomaticCheckIfNeeded()
    }

    func shutdown() {
        autoCleanTimer?.invalidate()
        autoCleanTimer = nil
        ClipboardMonitor.shared.stop()
        HotkeyManager.shared.unregister()
        SpeechService.shared.stop()
        db.close()
    }

    private func setupCallbacks() {
        ClipboardMonitor.shared.onChanged = { [weak self] in
            Task { @MainActor in self?.refreshAfterClipboardChange() }
        }
        ClipboardMonitor.shared.onItemSaved = { [weak self] item in
            Task { @MainActor in self?.runAfterSaveScripts(for: item) }
        }
        ClipboardMonitor.shared.onOCRUpdated = { [weak self] id, text in
            Task { @MainActor in self?.ocrDidUpdate(id: id, text: text) }
        }
    }

    private func loadSettings() {
        if let raw = db.setting("app_settings"), let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AppSettingsData.self, from: data) {
            settings = decoded
        } else {
            settings = AppSettingsData()
            persistSettings()
        }
    }

    private func persistSettings() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(settings), let str = String(data: data, encoding: .utf8) {
            db.saveSetting("app_settings", value: str)
        }
    }

    private func settingsDidChange(from old: AppSettingsData) {
        persistSettings()
        if old.language != settings.language {
            language = settings.language
            NotificationCenter.default.post(name: Notification.Name("ClipSaveLanguageChanged"), object: nil)
        }
        if old.backgroundMode != settings.backgroundMode {
            applyActivationPolicy()
        }
        if old.pageSize != settings.pageSize || old.autoClean != settings.autoClean || old.retentionDays != settings.retentionDays {
            autoCleanIfNeeded()
            loadItems()
        }
    }

    private func applyActivationPolicy() {
        guard NSApp != nil else { return }
        NSApp.setActivationPolicy(settings.backgroundMode ? .accessory : .regular)
        if settings.backgroundMode, let window = WindowManager.shared.window, window.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            window.orderFrontRegardless()
        }
    }

    // MARK: - Lock / password

    func unlock(password: String) -> Bool {
        guard !settings.password.isEmpty else {
            locked = false
            return true
        }
        if PasswordHasher.hash(password) == settings.password {
            locked = false
            ToastPresenter.shared.show(t("login.unlockSuccess"))
            loadItems()
            focusSearchToken = UUID()
            return true
        }
        return false
    }

    func lockApp() {
        guard !settings.password.isEmpty else { return }
        locked = true
        showSettings = false
        showScriptSelector = false
    }

    // MARK: - Loading and selection

    func loadItems(selectFirst: Bool = true) {
        guard !locked else { return }
        if items.isEmpty { loading = true }
        let result = db.searchClipboardItems(isFavorite: leftTab == .fav,
                                             keyword: searchKeyword,
                                             filterType: filterType,
                                             limit: max(10, settings.pageSize))
        items = result
        loading = false
        if selectFirst, let first = result.first {
            selectItem(first)
            return
        }
        if let current = currentItem, let match = result.first(where: { $0.id == current.id }) {
            if current.contentType == "Image" {
                if let oldData = current.imageData {
                    var updated = match
                    updated.imageData = oldData
                    currentItem = updated
                } else {
                    loadFullItem(id: match.id)
                }
            } else {
                currentItem = match
            }
        } else if result.isEmpty {
            currentItem = nil
        } else if currentItem == nil {
            selectItem(result[0])
        }
    }

    private func refreshAfterClipboardChange() {
        guard !locked else { return }
        let result = db.searchClipboardItems(isFavorite: leftTab == .fav,
                                             keyword: searchKeyword,
                                             filterType: filterType,
                                             limit: max(10, settings.pageSize))
        let changed = result.count != items.count || (result.first?.id != items.first?.id)
        if changed {
            items = result
        }
        if let current = currentItem, let match = result.first(where: { $0.id == current.id }) {
            if current.contentType == "Image" {
                if current.imageData == nil {
                    loadFullItem(id: match.id)
                } else {
                    var updated = match
                    updated.imageData = current.imageData
                    if updated != current { currentItem = updated }
                }
            } else if match != current {
                currentItem = match
            }
        } else if currentItem == nil, let first = result.first {
            selectItem(first)
        } else if let current = currentItem, !result.contains(where: { $0.id == current.id }) {
            if let first = result.first { selectItem(first) } else { currentItem = nil }
        }
    }

    private func ocrDidUpdate(id: String, text: String) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].ocrText = text
        }
        if var current = currentItem, current.id == id {
            current.ocrText = text
            currentItem = current
        }
    }

    private func loadFullItem(id: String) {
        guard let full = db.clipboardItem(id: id) else { return }
        if currentItem?.id == id {
            currentItem = full
        }
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].ocrText = full.ocrText
            items[idx].isFavorite = full.isFavorite
        }
    }

    func selectItem(_ item: ClipboardItem) {
        if let old = currentItem, old.id != item.id {
            scriptResults.removeValue(forKey: old.id)
        }
        if item.contentType == "Image" {
            if let full = db.clipboardItem(id: item.id) {
                currentItem = full
            } else {
                currentItem = item
            }
        } else {
            currentItem = item
        }
    }

    func selectItem(id: String) {
        if let item = items.first(where: { $0.id == id }) {
            selectItem(item)
        }
    }

    func selectNext() {
        guard !items.isEmpty else { return }
        guard let current = currentItem, let idx = items.firstIndex(where: { $0.id == current.id }) else {
            selectItem(items[0])
            return
        }
        let next = min(items.count - 1, idx + 1)
        selectItem(items[next])
    }

    func selectPrev() {
        guard !items.isEmpty else { return }
        guard let current = currentItem, let idx = items.firstIndex(where: { $0.id == current.id }) else {
            selectItem(items[0])
            return
        }
        let prev = max(0, idx - 1)
        selectItem(items[prev])
    }

    func selectByIndex(_ index: Int) {
        guard index >= 0, index < items.count else { return }
        selectItem(items[index])
    }

    func switchTab(_ tab: LeftTab) {
        guard leftTab != tab else {
            focusSearchToken = UUID()
            return
        }
        leftTab = tab
        loadItems()
    }

    func setFilterType(_ type: String) {
        filterType = type
        loadItems()
    }

    func updateSearch(_ keyword: String) {
        searchKeyword = keyword
        searchWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.loadItems() }
        }
        searchWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func onViewModeChanged(isWide: Bool) {
        if isWide, let current = currentItem, current.contentType == "Image", current.imageData == nil {
            loadFullItem(id: current.id)
        }
    }

    // MARK: - Thumbnails

    func loadThumbnailIfNeeded(for item: ClipboardItem) {
        guard item.contentType == "Image" else { return }
        if thumbnails[item.id] != nil { return }
        let id = item.id
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let data = Database.shared.imageData(id: id), let image = NSImage(data: data) else { return }
            let thumb = Self.downsample(image: image, maxWidth: 360)
            DispatchQueue.main.async {
                guard let self else { return }
                if self.thumbnails.count > 120 { self.thumbnails.removeAll() }
                self.thumbnails[id] = thumb
            }
        }
    }

    private static func downsample(image: NSImage, maxWidth: CGFloat) -> NSImage {
        let size = image.size
        guard size.width > maxWidth, size.width > 0 else { return image }
        let ratio = maxWidth / size.width
        let newSize = NSSize(width: maxWidth, height: max(1, size.height * ratio))
        let out = NSImage(size: newSize)
        out.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: newSize))
        out.unlockFocus()
        return out
    }

    func imageData(for item: ClipboardItem) -> Data? {
        if let data = item.imageData { return data }
        return db.imageData(id: item.id)
    }

    // MARK: - Clipboard operations

    private func writeTextToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    func copyItem(id: String, showToast: Bool = true) {
        guard let item = db.clipboardItem(id: id) else {
            if showToast { ToastPresenter.shared.show(t("message.copyError", "未找到项目"), isError: true) }
            return
        }
        switch item.contentType {
        case "Image":
            if let data = item.imageData, let image = NSImage(data: data) {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([image])
                if let png = ClipboardMonitor.encodePNGImage(image: image) {
                    pb.setData(png, forType: .png)
                }
            }
        case "File":
            let paths = item.filePathsList
            if !paths.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects(paths.map { NSURL(fileURLWithPath: $0) })
            }
        case "JSON":
            let text = jsonEdits[id] ?? item.content
            writeTextToPasteboard(text)
        default:
            writeTextToPasteboard(item.content)
        }
        if showToast { ToastPresenter.shared.show(t("message.copySuccess")) }
    }

    func copyCurrent() {
        guard let current = currentItem else { return }
        copyItem(id: current.id)
    }

    func copyText(_ text: String, showToast: Bool = true) {
        writeTextToPasteboard(text)
        if showToast { ToastPresenter.shared.show(t("message.copySuccess")) }
    }

    func copyImageData(_ data: Data, successKey: String, errorKey: String) {
        guard let image = NSImage(data: data) else {
            ToastPresenter.shared.show(t(errorKey), isError: true)
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([image])
        if let png = ClipboardMonitor.encodePNGImage(image: image) {
            pb.setData(png, forType: .png)
        }
        ToastPresenter.shared.show(t(successKey))
    }

    func toggleFavorite(id: String) {
        guard let newVal = db.toggleFavorite(id: id) else {
            ToastPresenter.shared.show(t("message.favoriteError"), isError: true)
            return
        }
        if var current = currentItem, current.id == id {
            current.isFavorite = newVal
            currentItem = current
        }
        if let idx = items.firstIndex(where: { $0.id == id }) {
            if leftTab == .fav && newVal == 0 {
                let wasCurrent = currentItem?.id == id
                let next = items.indices.contains(idx + 1) ? items[idx + 1] : (idx > 0 ? items[idx - 1] : nil)
                items.remove(at: idx)
                if wasCurrent {
                    if let next { selectItem(next) } else { currentItem = nil }
                }
            } else {
                items[idx].isFavorite = newVal
            }
        }
        ToastPresenter.shared.show(newVal == 1 ? t("message.favoriteAdded") : t("message.favoriteRemoved"))
    }

    func toggleFavoriteCurrent() {
        guard let current = currentItem else { return }
        toggleFavorite(id: current.id)
    }

    func deleteItem(id: String) {
        confirm(title: t("message.deleteConfirmTitle"),
                message: t("message.deleteConfirm"),
                confirmText: t("message.deleteConfirmBtn"),
                cancelText: t("message.deleteCancelBtn")) { [weak self] in
            self?.performDelete(id: id)
        }
    }

    func deleteCurrent() {
        guard let current = currentItem else { return }
        deleteItem(id: current.id)
    }

    private func performDelete(id: String) {
        let index = items.firstIndex(where: { $0.id == id })
        _ = db.deleteClipboardItem(id: id)
        jsonEdits.removeValue(forKey: id)
        scriptResults.removeValue(forKey: id)
        items.removeAll { $0.id == id }
        if currentItem?.id == id {
            if let idx = index {
                let next = items.indices.contains(idx) ? items[idx] : (idx > 0 ? items[idx - 1] : nil)
                if let next { selectItem(next) } else { currentItem = nil }
            } else {
                currentItem = nil
            }
        }
        ToastPresenter.shared.show(t("message.deleteSuccess"))
    }

    func clearAllItems() {
        confirm(title: t("message.clearConfirmTitle"),
                message: t("message.clearConfirm"),
                confirmText: t("message.clearConfirmBtn"),
                cancelText: t("message.clearCancelBtn")) { [weak self] in
            guard let self else { return }
            self.db.clearAllItems()
            self.currentItem = nil
            self.loadItems()
            ToastPresenter.shared.show(self.t("message.clearSuccess"))
        }
    }

    private func autoCleanIfNeeded() {
        guard settings.autoClean else { return }
        let days = settings.retentionDays > 0 ? settings.retentionDays : 30
        db.clearItemsOlderThan(days: days)
    }

    // MARK: - Paste / send

    func handleDoubleClick(_ item: ClipboardItem) {
        guard settings.doubleClickPaste else { return }
        autoPaste(item: item)
    }

    func autoPasteCurrent() {
        guard let current = currentItem else { return }
        autoPaste(item: current)
    }

    func autoPaste(item: ClipboardItem) {
        if currentItem?.id != item.id { selectItem(item) }
        copyItem(id: item.id, showToast: false)
        if isAlwaysOnTop {
            PreviousAppTracker.shared.pasteToPreviousApp(reactivateSelf: true)
        } else {
            WindowManager.shared.hideWindow()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                let tracker = PreviousAppTracker.shared
                if tracker.activatePreviousApp() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        tracker.sendCmdV()
                    }
                } else {
                    tracker.sendCmdV()
                }
            }
        }
    }

    func sendItem(_ item: ClipboardItem) {
        if currentItem?.id != item.id { selectItem(item) }
        copyItem(id: item.id, showToast: false)
        let tracker = PreviousAppTracker.shared
        if isAlwaysOnTop {
            tracker.pasteToPreviousApp(reactivateSelf: true)
        } else {
            tracker.activatePreviousApp()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                tracker.sendCmdV()
            }
        }
    }

    func pasteByIndex(_ index: Int) {
        guard index >= 0, index < items.count else { return }
        autoPaste(item: items[index])
    }

    // MARK: - File / URL

    func openFileInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            ToastPresenter.shared.show(t("message.openFinderSuccess"))
        } else {
            ToastPresenter.shared.show(t("message.openFinderError", "文件不存在"), isError: true)
        }
    }

    func openURL(_ urlString: String) {
        let decoded = urlString.removingPercentEncoding ?? urlString
        var target = decoded
        if target.hasPrefix("www.") { target = "https://" + target }
        guard let url = URL(string: target) else {
            ToastPresenter.shared.show(t("message.openUrlError", urlString), isError: true)
            return
        }
        if NSWorkspace.shared.open(url) {
            ToastPresenter.shared.show(t("message.openUrlSuccess"))
        } else {
            ToastPresenter.shared.show(t("message.openUrlError", urlString), isError: true)
        }
    }

    // MARK: - Speech & translation

    func playCurrent() {
        guard let current = currentItem else { return }
        if current.contentType == "Image" {
            let text = current.ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                ToastPresenter.shared.show(t("components.text.playEmpty"), isError: true)
                return
            }
            SpeechService.shared.speak(text)
        } else if current.contentType == "Text" {
            let text = current.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                ToastPresenter.shared.show(t("components.text.playEmpty"), isError: true)
                return
            }
            SpeechService.shared.speak(current.content)
        } else {
            ToastPresenter.shared.show(t("components.text.playEmpty"), isError: true)
        }
    }

    func stopSpeech() {
        SpeechService.shared.stop()
    }

    @Published var translateRequestToken = UUID()

    func translateCurrent() {
        guard let current = currentItem, current.contentType == "Text" else { return }
        translateRequestToken = UUID()
    }

    // MARK: - Save image

    func savePNG(data: Data, suggestedName: String, successKey: String, errorKey: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                Task { @MainActor in ToastPresenter.shared.show(self?.t(successKey) ?? "Saved") }
            } catch {
                Task { @MainActor in ToastPresenter.shared.show(self?.t(errorKey) ?? error.localizedDescription, isError: true) }
            }
        }
        if let window = WindowManager.shared.window, window.isVisible {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }

    // MARK: - Scripts

    func manualScripts() -> [UserScript] {
        db.enabledScripts(trigger: "manual")
    }

    func allScripts() -> [UserScript] {
        db.allScripts()
    }

    func scriptByID(_ id: String) -> UserScript? {
        db.script(id: id)
    }

    func notifyScriptsChanged() {
        scriptsRevision += 1
    }

    func runManualScript(_ script: UserScript, for item: ClipboardItem) {
        guard ScriptMatcher.shouldTrigger(script: script, item: item) else {
            ToastPresenter.shared.show(tn("scripts.filterNotMatch", ["name": script.name]), isError: true)
            return
        }
        showScriptSelector = false
        scriptResults[item.id] = ScriptResult(error: nil, returnValue: nil, timestamp: Date(), scriptName: script.name, status: .executing)
        let fullItem = db.clipboardItem(id: item.id) ?? item
        ScriptEngine.shared.execute(script: script, item: fullItem) { [weak self] result in
            guard let self else { return }
            var finalResult = result
            if let streamed = self.streamBuffers[item.id], !streamed.isEmpty, result.error == nil {
                finalResult.returnValue = streamed
            }
            self.streamBuffers.removeValue(forKey: item.id)
            finalResult.scriptName = script.name
            finalResult.status = finalResult.error == nil ? .completed : .error
            self.scriptResults[item.id] = finalResult
            let msg = script.name + " " + (finalResult.error == nil ? self.t("scripts.executeSuccess") : self.t("scripts.executeError"))
            ToastPresenter.shared.show(msg, isError: finalResult.error != nil)
        }
    }

    private func runAfterSaveScripts(for item: ClipboardItem) {
        let scripts = db.enabledScripts(trigger: "after_save").filter { ScriptMatcher.shouldTrigger(script: $0, item: item) }
        guard !scripts.isEmpty else { return }
        let fullItem = db.clipboardItem(id: item.id) ?? item
        runAfterSaveSequentially(scripts: scripts, index: 0, item: fullItem)
    }

    private func runAfterSaveSequentially(scripts: [UserScript], index: Int, item: ClipboardItem) {
        guard index < scripts.count else { return }
        let script = scripts[index]
        ScriptEngine.shared.execute(script: script, item: item) { [weak self] _ in
            self?.runAfterSaveSequentially(scripts: scripts, index: index + 1, item: item)
        }
    }

    private func handleStreamEvent(type: String, detail: [String: Any]) {
        let itemID = (detail["itemId"] as? String) ?? currentItem?.id ?? ""
        guard !itemID.isEmpty else { return }
        switch type {
        case "script-stream-start":
            streamBuffers[itemID] = ""
            if var existing = scriptResults[itemID] {
                existing.status = .streaming
                scriptResults[itemID] = existing
            } else {
                scriptResults[itemID] = ScriptResult(error: nil, returnValue: "", timestamp: Date(),
                                                      scriptName: detail["__runner"] as? String, status: .streaming)
            }
        case "script-stream-chunk":
            let chunk = detail["chunk"] as? String ?? ""
            let current = (streamBuffers[itemID] ?? "") + chunk
            streamBuffers[itemID] = current
            var result = scriptResults[itemID] ?? ScriptResult(error: nil, returnValue: "", timestamp: Date(),
                                                               scriptName: detail["__runner"] as? String, status: .streaming)
            result.returnValue = current
            result.status = .streaming
            scriptResults[itemID] = result
        case "script-stream-end":
            if var result = scriptResults[itemID] {
                result.status = .completed
                result.returnValue = streamBuffers[itemID] ?? result.returnValue
                scriptResults[itemID] = result
            }
        default:
            break
        }
    }

    func setJSONEdit(itemID: String, text: String) {
        jsonEdits[itemID] = text
    }

    func jsonText(for item: ClipboardItem) -> String {
        if let edit = jsonEdits[item.id] { return edit }
        guard let data = item.content.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: pretty, encoding: .utf8) else {
            return item.content
        }
        return str
    }

    // MARK: - Launch at login

    func syncLoginItemState() {
        let actual = LoginItemManager.isEnabledOrPending
        if settings.autoStart != actual {
            settings.autoStart = actual
        }
    }

    func setAutoStart(_ enabled: Bool) {
        do {
            let status = try LoginItemManager.setEnabled(enabled)
            let isOn = status == .enabled || status == .requiresApproval
            settings.autoStart = isOn
            if status == .requiresApproval {
                ToastPresenter.shared.show(t("settings.autoStartNeedsApproval"))
            } else {
                ToastPresenter.shared.show(t(isOn ? "settings.autoStartEnabled" : "settings.autoStartDisabled"))
            }
        } catch {
            ToastPresenter.shared.show("\(t("settings.autoStartError")): \(error.localizedDescription)", isError: true)
            syncLoginItemState()
        }
    }

    // MARK: - Hotkey

    func setHotkey(_ raw: String) -> String? {
        guard let spec = HotkeySpec.parse(raw) else {
            return "快捷键格式无效"
        }
        let primary: UInt32 = UInt32(cmdKey | optionKey | controlKey)
        if spec.modifiers & primary == 0 {
            return "快捷键必须包含 Control、Command、Option 之一"
        }
        // system conflicts (same logic as old frontend)
        let systemHotkeys = [
            "Command+Q", "Command+W", "Command+C", "Command+V", "Command+X", "Command+Z",
            "Command+A", "Command+S", "Command+N", "Command+O", "Command+P", "Command+F",
            "Command+H", "Command+M", "Command+T", "Command+R", "Command+D", "Command+L",
            "Control+C", "Control+X", "Control+Z", "Control+A", "Control+S", "Control+N",
            "Control+O", "Control+P", "Control+F", "Control+H", "Control+R", "Control+T",
            "Control+W", "Control+Q", "Control+Shift+Z", "Control+Y",
            "Command+Shift+3", "Command+Shift+4", "Command+Shift+5",
            "Command+Space", "Control+Space", "Command+Tab", "Control+Tab"
        ]
        if let parsedNew = HotkeySpec.parse(raw) {
            for sys in systemHotkeys {
                if let parsedSys = HotkeySpec.parse(sys),
                   parsedSys.keyCode == parsedNew.keyCode && parsedSys.modifiers == parsedNew.modifiers {
                    return t("settings.systemShortcutConflict", "此快捷键与系统快捷键冲突，请选择其他组合")
                }
            }
        }
        if let err = HotkeyManager.shared.register(hotkeyString: raw) {
            return err
        }
        settings.hotkey = raw
        ToastPresenter.shared.show(t("settings.hotkeyUpdated", "快捷键已更新"))
        return nil
    }

    // MARK: - Window / app actions

    func showWindow() {
        WindowManager.shared.showWindow()
    }

    func hideWindow() {
        WindowManager.shared.hideWindow()
    }

    func windowDidShow() {
        refreshAfterClipboardChange()
        if !items.isEmpty {
            selectItem(items[0])
        }
        focusSearchToken = UUID()
    }

    func toggleAlwaysOnTop() {
        isAlwaysOnTop.toggle()
        WindowManager.shared.setAlwaysOnTop(isAlwaysOnTop)
        ToastPresenter.shared.show(t(isAlwaysOnTop ? "message.windowTopped" : "message.windowUnTopped"))
    }

    func showAbout() {
        let alert = NSAlert()
        alert.messageText = t("app.name")
        alert.informativeText = "\(t("app.description"))\n版本 \(t("app.version"))"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    func openSettings() {
        showSettings = true
    }

    func openScriptSelector() {
        guard currentItem != nil else { return }
        showScriptSelector = true
    }

    @objc func menuShowWindow() { showWindow() }
    @objc func menuHideWindow() { hideWindow() }
    @objc func menuShowAbout() { showAbout() }
    @objc func menuShowSettings() { openSettings() }
    @objc func menuSwitchAll() { if !locked { switchTab(.all) } }
    @objc func menuSwitchFav() { if !locked { switchTab(.fav) } }
    @objc func menuPrev() { if !locked { selectPrev() } }
    @objc func menuNext() { if !locked { selectNext() } }
    @objc func menuSearch() { focusSearchToken = UUID() }
    @objc func menuCopyCurrent() { if !locked { copyCurrent() } }
    @objc func menuDeleteCurrent() { if !locked { deleteCurrent() } }
    @objc func menuFavoriteCurrent() { if !locked { toggleFavoriteCurrent() } }
    @objc func menuRunScript() { if !locked { openScriptSelector() } }
    @objc func menuPlayCurrent() { if !locked { playCurrent() } }
    @objc func menuTranslateCurrent() { if !locked { translateCurrent() } }
    @objc func menuEnterCurrent() { if !locked { autoPasteCurrent() } }

    // MARK: - Alerts

    func confirm(title: String, message: String, confirmText: String, cancelText: String, onConfirm: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: confirmText)
        alert.addButton(withTitle: cancelText)
        if let window = WindowManager.shared.window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn { onConfirm() }
            }
        } else {
            let response = alert.runModal()
            if response == .alertFirstButtonReturn { onConfirm() }
        }
    }
}

extension ClipboardMonitor {
    static func encodePNGImage(image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
