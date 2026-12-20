import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ScriptManagerView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var scripts: [UserScript] = []
    @State private var showEditor = false
    @State private var editingScriptID: String?
    @State private var showMarket = false
    @State private var httpEnabled: [String: Bool] = [:]
    @State private var httpURLs: [String: String] = [:]
    @State private var draggingID: String?
    @State private var didAutoOpenMarket = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                HStack(spacing: 8) {
                    Text(state.t("settings.scripts.title"))
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button {
                        showMarket = true
                    } label: {
                        Text(state.t("settings.scripts.scriptMarket"))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        if let url = URL(string: "https://github.com/snsogbl/clip-save/blob/main/scriptingExample/README.md") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Text(state.t("settings.scripts.findScripts"))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        editingScriptID = nil
                        showEditor = true
                    } label: {
                        Text(state.t("settings.scripts.newScript"))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        dismiss()
                    } label: {
                        Text(state.t("common.close"))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
            }
            .frame(height: 44)
            Divider().opacity(0.5)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(state.t("settings.scripts.order"))
                        .frame(width: 62, alignment: .leading)
                    Text(state.t("settings.scripts.name"))
                        .frame(width: 130, alignment: .leading)
                    Text(state.t("settings.scripts.description"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(state.t("settings.scripts.trigger"))
                        .frame(width: 110, alignment: .leading)
                    Text(state.t("settings.scripts.enabled"))
                        .frame(width: 60, alignment: .leading)
                    Text(state.t("settings.scripts.httpService"))
                        .frame(width: 128, alignment: .leading)
                    Text(state.t("common.actions"))
                        .frame(width: 112, alignment: .leading)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 8)

                if scripts.isEmpty {
                    VStack(spacing: 8) {
                        Spacer()
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text(state.t("scripts.noManualScripts"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(scripts.enumerated()), id: \.element.id) { index, script in
                                scriptRow(index: index, script: script)
                                    .background(index % 2 == 1 ? Color.primary.opacity(0.022) : Color.clear)
                                    .overlay(alignment: .top) {
                                        if draggingID == script.id {
                                            RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor.opacity(0.7), lineWidth: 1)
                                        }
                                    }
                                    .overlay(alignment: .bottom) { Divider().opacity(0.35) }
                                    .onDrop(of: [UTType.text], delegate: ScriptDropDelegate(target: script, scripts: $scripts, draggingID: $draggingID, onReorder: saveOrder))
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 1000, height: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showEditor) {
            ScriptEditorView(scriptID: editingScriptID)
                .environmentObject(state)
        }
        .sheet(isPresented: $showMarket) {
            ScriptMarketView()
                .environmentObject(state)
        }
        .onAppear { loadScripts() }
        .onChange(of: state.scriptsRevision) { _, _ in loadScripts() }
        .onChange(of: showEditor) { _, presented in
            if !presented { loadScripts() }
        }
        .onChange(of: showMarket) { _, presented in
            if !presented { loadScripts() }
        }
    }

    private func scriptRow(index: Int, script: UserScript) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.clipSecondary)
                    .frame(width: 20, height: 24)
                    .contentShape(Rectangle())
                    .onDrag {
                        draggingID = script.id
                        return NSItemProvider(object: script.id as NSString)
                    }
                Text("\(index + 1)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.clipSecondary)
            }
            .frame(width: 62, alignment: .leading)

            Text(script.name)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(width: 130, alignment: .leading)

            Text(script.description)
                .font(.system(size: 12))
                .foregroundStyle(.clipSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(script.trigger == "after_save" ? state.t("settings.scripts.triggerAfterSave") : (script.trigger == "manual" ? state.t("settings.scripts.triggerManual") : script.trigger))
                .font(.system(size: 12))
                .foregroundStyle(.clipLabel)
                .lineLimit(1)
                .frame(width: 110, alignment: .leading)

            Toggle("", isOn: Binding(get: { script.enabled }, set: { newValue in
                toggleEnabled(script, enabled: newValue)
            }))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .frame(width: 60, alignment: .leading)

            HStack(spacing: 4) {
                Toggle("", isOn: Binding(get: { httpEnabled[script.id] ?? false }, set: { newValue in
                    toggleHTTP(script, enabled: newValue)
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                if httpEnabled[script.id] == true, let url = httpURLs[script.id], !url.isEmpty {
                    Button {
                        state.copyText(url)
                        ToastPresenter.shared.show(state.t("settings.scripts.httpServiceURLCopied"))
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(.clipAccent)
                    }
                    .buttonStyle(.plain)
                    .help(url)
                }
            }
            .frame(width: 128, alignment: .leading)

            HStack(spacing: 4) {
                Button {
                    editingScriptID = script.id
                    showEditor = true
                } label: {
                    Text(state.t("common.edit"))
                }
                .buttonStyle(SoftButtonStyle(compact: true))

                Button {
                    deleteScript(script)
                } label: {
                    Text(state.t("common.delete"))
                }
                .buttonStyle(SoftButtonStyle(danger: true, compact: true))
            }
            .frame(width: 112, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func loadScripts() {
        scripts = state.allScripts()
        var enabledMap: [String: Bool] = [:]
        var urlMap: [String: String] = [:]
        for script in scripts {
            let isOn = ScriptHTTPServer.shared.isEnabled(scriptID: script.id)
            enabledMap[script.id] = isOn
            if isOn, let url = ScriptHTTPServer.shared.url(for: script.id) {
                urlMap[script.id] = url
            }
        }
        httpEnabled = enabledMap
        httpURLs = urlMap
        if !didAutoOpenMarket {
            didAutoOpenMarket = true
            if scripts.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    showMarket = true
                }
            }
        }
    }

    private func toggleEnabled(_ script: UserScript, enabled: Bool) {
        var updated = script
        updated.enabled = enabled
        Database.shared.saveScript(updated)
        if let idx = scripts.firstIndex(where: { $0.id == script.id }) {
            scripts[idx].enabled = enabled
        }
        ToastPresenter.shared.show(enabled ? state.t("settings.scripts.enabledSuccess") : state.t("settings.scripts.disabledSuccess"))
        state.notifyScriptsChanged()
    }

    private func toggleHTTP(_ script: UserScript, enabled: Bool) {
        if enabled {
            if let error = ScriptHTTPServer.shared.enable(scriptID: script.id) {
                ToastPresenter.shared.show("\(state.t("settings.scripts.httpServiceError")): \(error)", isError: true)
                httpEnabled[script.id] = false
                return
            }
            httpEnabled[script.id] = true
            httpURLs[script.id] = ScriptHTTPServer.shared.url(for: script.id) ?? ""
            ToastPresenter.shared.show(state.t("settings.scripts.httpServiceEnabled"))
        } else {
            ScriptHTTPServer.shared.disable(scriptID: script.id)
            httpEnabled[script.id] = false
            httpURLs[script.id] = ""
            ToastPresenter.shared.show(state.t("settings.scripts.httpServiceDisabled"))
        }
    }

    private func deleteScript(_ script: UserScript) {
        state.confirm(title: state.t("settings.scripts.deleteTitle"),
                      message: state.tn("settings.scripts.deleteConfirm", ["name": script.name]),
                      confirmText: state.t("common.delete"),
                      cancelText: state.t("common.cancel")) {
            ScriptHTTPServer.shared.removeScript(scriptID: script.id)
            _ = Database.shared.deleteScript(id: script.id)
            ToastPresenter.shared.show(state.t("settings.scripts.deleteSuccess"))
            loadScripts()
            state.notifyScriptsChanged()
        }
    }

    private func saveOrder() {
        let updates = scripts.enumerated().compactMap { index, script -> (String, Int)? in
            let newOrder = index + 1
            if script.sortOrder != newOrder {
                scripts[index].sortOrder = newOrder
                return (script.id, newOrder)
            }
            return nil
        }
        for (id, order) in updates {
            Database.shared.updateScriptOrder(id: id, order: order)
        }
        if !updates.isEmpty {
            ToastPresenter.shared.show(state.t("settings.scripts.orderUpdated"))
            state.notifyScriptsChanged()
        }
    }
}

struct ScriptDropDelegate: DropDelegate {
    let target: UserScript
    @Binding var scripts: [UserScript]
    @Binding var draggingID: String?
    let onReorder: () -> Void

    func dropEntered(info: DropInfo) {
        guard let draggingID, draggingID != target.id,
              let from = scripts.firstIndex(where: { $0.id == draggingID }),
              let to = scripts.firstIndex(where: { $0.id == target.id }) else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            scripts.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        onReorder()
        return true
    }
}

// MARK: - Script Editor

struct ScriptEditorView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    let scriptID: String?

    @State private var name = ""
    @State private var descriptionText = ""
    @State private var enabled = true
    @State private var trigger = "manual"
    @State private var contentTypes: Set<String> = []
    @State private var keywordsText = ""
    @State private var scriptText = ""
    @State private var sortOrder = 0
    @State private var pluginID = ""
    @State private var pluginVersion = ""
    @State private var createdAt: Date?
    @State private var errorMessage = ""

    private let allTypes = ["Text", "Image", "File", "URL", "Color", "JSON"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(scriptID == nil ? state.t("settings.scripts.newScript") : state.t("settings.scripts.editScript"))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text(state.t("common.close"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Divider().opacity(0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    formRow(state.t("settings.scripts.name"), required: true) {
                        TextField(state.t("settings.scripts.namePlaceholder"), text: $name)
                            .textFieldStyle(.roundedBorder)
                    }

                    formRow(state.t("settings.scripts.description")) {
                        TextField(state.t("settings.scripts.descriptionPlaceholder"), text: $descriptionText, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(2...4)
                    }

                    formRow(state.t("settings.scripts.enabled")) {
                        Toggle("", isOn: $enabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    formRow(state.t("settings.scripts.trigger"), required: true) {
                        Picker("", selection: $trigger) {
                            Text(state.t("settings.scripts.triggerManual")).tag("manual")
                            Text(state.t("settings.scripts.triggerAfterSave") + state.t("settings.scripts.triggerAfterSaveDesc")).tag("after_save")
                        }
                        .labelsHidden()
                        .frame(maxWidth: 420)
                    }

                    formRow(state.t("settings.scripts.contentTypes")) {
                        VStack(alignment: .leading, spacing: 5) {
                            FlowLayout(spacing: 6) {
                                ForEach(allTypes, id: \.self) { type in
                                    Button {
                                        if contentTypes.contains(type) { contentTypes.remove(type) } else { contentTypes.insert(type) }
                                    } label: {
                                        Text(type)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(contentTypes.contains(type) ? Color.white : Color.primary)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3)
                                            .background(RoundedRectangle(cornerRadius: 5).fill(contentTypes.contains(type) ? Color.accentColor : Color.primary.opacity(0.06)))
                                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: .separatorColor).opacity(contentTypes.contains(type) ? 0 : 0.6), lineWidth: 0.5))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            Text(state.t("settings.scripts.contentTypesHint"))
                                .font(.system(size: 11))
                                .foregroundStyle(.clipSecondary)
                        }
                    }

                    formRow(state.t("settings.scripts.keywords")) {
                        VStack(alignment: .leading, spacing: 5) {
                            TextField(state.t("settings.scripts.keywordsPlaceholder"), text: $keywordsText, axis: .vertical)
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(2...3)
                            Text(state.t("settings.scripts.keywordsHint"))
                                .font(.system(size: 11))
                                .foregroundStyle(.clipSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    formRow(state.t("settings.scripts.script"), required: true) {
                        CodeTextView(text: $scriptText)
                            .frame(minHeight: 320)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.clipSeparator.opacity(0.7), lineWidth: 1))
                    }

                    if !errorMessage.isEmpty {
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(.clipDanger)
                            .padding(.leading, 108)
                    }
                }
                .padding(.vertical, 4)
                .padding(.trailing, 6)
            }

            Divider().opacity(0.5)
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text(state.t("common.cancel"))
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                Button {
                    save()
                } label: {
                    Text(state.t("common.save"))
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 820, height: 700)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { load() }
    }

    private func formRow<Content: View>(_ label: String, required: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 8) {
            HStack(spacing: 2) {
                Text(label)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                if required {
                    Text("*").foregroundStyle(.clipDanger)
                }
            }
            .frame(width: 100, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func load() {
        if let scriptID, let script = Database.shared.script(id: scriptID) {
            name = script.name
            descriptionText = script.description
            enabled = script.enabled
            trigger = script.trigger
            contentTypes = Set(script.contentTypes)
            keywordsText = script.keywords.joined(separator: ", ")
            scriptText = script.script
            sortOrder = script.sortOrder
            pluginID = script.pluginID
            pluginVersion = script.pluginVersion
            createdAt = script.createdAt
        } else if scriptID == nil {
            scriptText = """
            // 示例脚本JavaScript代码
            // item.Content - 剪贴板内容
            // item.ContentType - 内容类型 (Text, Image, File, URL, Color, JSON)
            // item.Timestamp - 时间戳
            // item.Source - 来源应用

            if (item.ContentType === 'Text') {
              // 返回结果
              return item.Content + ' 执行完成';
            } else {
              return '不支持的类型';
            }
            """
        }
    }

    private func save() {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errorMessage = "请输入脚本名称"
            return
        }
        if scriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errorMessage = "请输入脚本代码"
            return
        }
        let keywords = keywordsText
            .replacingOccurrences(of: "，", with: ",")
            .components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let script = UserScript(
            id: scriptID ?? "",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: enabled,
            trigger: trigger,
            contentTypes: allTypes.filter { contentTypes.contains($0) },
            keywords: keywords,
            script: scriptText,
            description: descriptionText,
            sortOrder: sortOrder,
            pluginID: pluginID,
            pluginVersion: pluginVersion,
            createdAt: createdAt ?? Date(),
            updatedAt: Date()
        )
        _ = Database.shared.saveScript(script)
        ToastPresenter.shared.show(scriptID == nil ? "脚本已创建" : "脚本已更新")
        state.notifyScriptsChanged()
        dismiss()
    }
}

struct CodeTextView: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor.textBackgroundColor

        let textView = ScriptCodeNSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 320))
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.isRichText = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textColor = NSColor.labelColor
        textView.backgroundColor = NSColor.textBackgroundColor
        textView.insertionPointColor = NSColor.labelColor
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.delegate = context.coordinator
        textView.string = text
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = nsView.documentView as? NSTextView else { return }
        if textView.string != text {
            let ranges = textView.selectedRanges
            textView.string = text
            textView.selectedRanges = ranges
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        init(_ parent: CodeTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}

final class ScriptCodeNSTextView: NSTextView {
    override func insertTab(_ sender: Any?) {
        insertText("  ", replacementRange: selectedRange())
    }
}

// MARK: - Online Script Market

struct ScriptMarketView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var plugins: [PluginInfo] = []
    @State private var loading = false
    @State private var searchKeyword = ""
    @State private var selectedCategory = ""
    @State private var selectedTags: Set<String> = []
    @State private var installing: Set<String> = []
    @State private var updating: Set<String> = []
    @State private var installed: [String: String] = [:]
    @State private var didLoad = false

    private let pluginsURL = "https://clip-save-plugins.pages.dev/plugins.json"
    private let columns = [GridItem(.adaptive(minimum: 390, maximum: 520), spacing: 14)]

    private var categories: [String] {
        Array(Set(plugins.map { $0.category }.filter { !$0.isEmpty })).sorted()
    }

    private var allTags: [String] {
        Array(Set(plugins.flatMap { $0.tags })).sorted()
    }

    private var filteredPlugins: [PluginInfo] {
        var result = plugins
        let keyword = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !keyword.isEmpty {
            result = result.filter { p in
                p.name.lowercased().contains(keyword) ||
                p.description.lowercased().contains(keyword) ||
                p.author.lowercased().contains(keyword) ||
                p.tags.contains { $0.lowercased().contains(keyword) }
            }
        }
        if !selectedCategory.isEmpty {
            result = result.filter { $0.category == selectedCategory }
        }
        if !selectedTags.isEmpty {
            result = result.filter { p in
                !selectedTags.isDisjoint(with: Set(p.tags))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                HStack {
                    Text(state.t("settings.scripts.scriptMarket"))
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Text(state.t("common.close"))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
            }
            .frame(height: 44)

            HStack(spacing: 8) {
                NativeSearchFieldRepresentable(text: $searchKeyword,
                                               placeholder: state.t("settings.scripts.searchPlaceholder"),
                                               focusToken: UUID(),
                                               controlSize: .regular,
                                               onChange: { searchKeyword = $0 })
                    .frame(maxWidth: .infinity)

                Picker("", selection: $selectedCategory) {
                    Text(state.t("settings.scripts.allCategories")).tag("")
                    ForEach(categories, id: \.self) { cat in
                        Text(cat).tag(cat)
                    }
                }
                .labelsHidden()
                .frame(width: 160)

                Menu {
                    ForEach(allTags, id: \.self) { tag in
                        Button {
                            toggleTag(tag)
                        } label: {
                            HStack {
                                Text(tag)
                                if selectedTags.contains(tag) { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    if !selectedTags.isEmpty {
                        Divider()
                        Button("Clear") { selectedTags.removeAll() }
                    }
                } label: {
                    Text(selectedTags.isEmpty ? state.t("settings.scripts.tagFilter") : "\(state.t("settings.scripts.tagFilter")) (\(selectedTags.count))")
                        .font(.system(size: 12.5))
                        .lineLimit(1)
                }
                .frame(width: 175)

                Button {
                    loadPlugins()
                    checkInstalled()
                } label: {
                    Text(state.t("common.refresh"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(loading)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            if !filteredPlugins.isEmpty {
                Text(state.tn("settings.scripts.totalPlugins", ["total": "\(filteredPlugins.count)", "all": "\(plugins.count)"]))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
            }

            Divider().opacity(0.5).padding(.horizontal, 14)

            if loading && plugins.isEmpty {
                VStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else if filteredPlugins.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.clipTertiary)
                    Text(state.t("settings.scripts.noPluginsFound"))
                        .font(.system(size: 13))
                        .foregroundStyle(.clipSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                        ForEach(filteredPlugins) { plugin in
                            pluginCard(plugin)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(width: 1080, height: 720)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if !didLoad {
                didLoad = true
                checkInstalled()
                loadPlugins()
            }
        }
        .onChange(of: state.scriptsRevision) { _, _ in checkInstalled() }
    }

    private func pluginCard(_ plugin: PluginInfo) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(plugin.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        FlowTag(text: "v\(plugin.version)",
                                tint: hasUpdate(plugin) ? .clipWarning : .clipSecondary,
                                background: (hasUpdate(plugin) ? Color.clipWarning : Color.primary).opacity(0.10))
                        if let version = installed[plugin.id], !version.isEmpty {
                            Text("(\(state.t("settings.scripts.installedVersion")): v\(version))")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.clipSecondary)
                        }
                    }
                }
                Spacer()
                actionButton(for: plugin)
            }

            Text(plugin.description)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 14) {
                Label(plugin.author, systemImage: "person")
                Label(plugin.category, systemImage: "folder")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.clipSecondary)

            if !plugin.tags.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(plugin.tags, id: \.self) { tag in
                        FlowTag(text: tag,
                                tint: selectedTags.contains(tag) ? .white : .clipLabel,
                                background: selectedTags.contains(tag) ? Color.clipAccent : Color.primary.opacity(0.06)) {
                            toggleTag(tag)
                        }
                    }
                }
            }

            if !plugin.contentTypes.isEmpty {
                Divider().opacity(0.5)
                HStack(spacing: 5) {
                    Text("\(state.t("settings.scripts.supportedTypes")):")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.clipSecondary)
                    FlowLayout(spacing: 4) {
                        ForEach(plugin.contentTypes, id: \.self) { type in
                            FlowTag(text: type, tint: .clipSecondary, background: Color.primary.opacity(0.05))
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5))
    }

    @ViewBuilder
    private func actionButton(for plugin: PluginInfo) -> some View {
        if let installedVersion = installed[plugin.id], hasUpdate(plugin) {
            Button {
                updatePlugin(plugin, currentVersion: installedVersion)
            } label: {
                Text(updating.contains(plugin.id) ? "..." : state.t("settings.scripts.update"))
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.small)
            .disabled(updating.contains(plugin.id))
        } else if installed[plugin.id] != nil {
            Label(state.t("settings.scripts.installed"), systemImage: "checkmark")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        } else {
            Button {
                installPlugin(plugin)
            } label: {
                Text(installing.contains(plugin.id) ? "..." : state.t("settings.scripts.install"))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(installing.contains(plugin.id))
        }
    }

    private func toggleTag(_ tag: String) {
        if selectedTags.contains(tag) { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
    }

    private func compareVersions(_ v1: String, _ v2: String) -> Int {
        if v1.isEmpty || v2.isEmpty { return 0 }
        let p1 = v1.split(separator: ".").map { Int($0) ?? 0 }
        let p2 = v2.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(p1.count, p2.count)
        for i in 0..<count {
            let n1 = i < p1.count ? p1[i] : 0
            let n2 = i < p2.count ? p2[i] : 0
            if n1 > n2 { return 1 }
            if n1 < n2 { return -1 }
        }
        return 0
    }

    private func hasUpdate(_ plugin: PluginInfo) -> Bool {
        guard let installedVersion = installed[plugin.id], !installedVersion.isEmpty else { return false }
        return compareVersions(plugin.version, installedVersion) > 0
    }

    private func checkInstalled() {
        var map: [String: String] = [:]
        for script in state.allScripts() where !script.pluginID.isEmpty {
            map[script.pluginID] = script.pluginVersion
        }
        installed = map
    }

    private func loadPlugins() {
        guard let url = URL(string: pluginsURL) else { return }
        loading = true
        Task {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw NSError(domain: "ClipSave", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
                }
                let decoded = try JSONDecoder().decode(PluginsResponse.self, from: data)
                await MainActor.run {
                    plugins = decoded.plugins
                    loading = false
                }
            } catch {
                await MainActor.run {
                    loading = false
                    ToastPresenter.shared.show(state.tn("settings.scripts.loadPluginsError", ["error": error.localizedDescription]), isError: true)
                }
            }
        }
    }

    private func downloadScript(_ urlString: String) async throws -> String {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "ClipSave", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid URL"])
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "ClipSave", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        guard let content = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "ClipSave", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法解码脚本内容"])
        }
        return content
    }

    private func installPlugin(_ plugin: PluginInfo) {
        state.confirm(title: state.t("settings.scripts.installTitle"),
                      message: state.tn("settings.scripts.installConfirm", ["name": plugin.name]),
                      confirmText: state.t("settings.scripts.install"),
                      cancelText: state.t("common.cancel")) {
            installing.insert(plugin.id)
            Task {
                do {
                    let code = try await downloadScript(plugin.scriptUrl)
                    let script = UserScript(
                        id: "",
                        name: plugin.name,
                        enabled: true,
                        trigger: plugin.trigger.isEmpty ? "manual" : plugin.trigger,
                        contentTypes: plugin.contentTypes,
                        keywords: plugin.keywords,
                        script: code,
                        description: plugin.description,
                        sortOrder: 0,
                        pluginID: plugin.id,
                        pluginVersion: plugin.version
                    )
                    _ = Database.shared.saveScript(script)
                    await MainActor.run {
                        installed[plugin.id] = plugin.version
                        installing.remove(plugin.id)
                        ToastPresenter.shared.show(state.tn("settings.scripts.installSuccess", ["name": plugin.name]))
                        state.notifyScriptsChanged()
                    }
                } catch {
                    await MainActor.run {
                        installing.remove(plugin.id)
                        ToastPresenter.shared.show(state.tn("settings.scripts.installError", ["error": error.localizedDescription]), isError: true)
                    }
                }
            }
        }
    }

    private func updatePlugin(_ plugin: PluginInfo, currentVersion: String) {
        state.confirm(title: state.t("settings.scripts.updateTitle"),
                      message: state.tn("settings.scripts.updateConfirm", [
                        "name": plugin.name,
                        "currentVersion": currentVersion,
                        "newVersion": plugin.version
                      ]),
                      confirmText: state.t("settings.scripts.update"),
                      cancelText: state.t("common.cancel")) {
            guard let existing = state.allScripts().first(where: { $0.pluginID == plugin.id }) else {
                ToastPresenter.shared.show(state.t("settings.scripts.notInstalled"), isError: true)
                return
            }
            updating.insert(plugin.id)
            Task {
                do {
                    let code = try await downloadScript(plugin.scriptUrl)
                    var updated = existing
                    updated.name = plugin.name
                    updated.trigger = plugin.trigger.isEmpty ? "manual" : plugin.trigger
                    updated.contentTypes = plugin.contentTypes
                    updated.keywords = plugin.keywords
                    updated.script = code
                    updated.description = plugin.description
                    updated.pluginID = plugin.id
                    updated.pluginVersion = plugin.version
                    _ = Database.shared.saveScript(updated)
                    await MainActor.run {
                        installed[plugin.id] = plugin.version
                        updating.remove(plugin.id)
                        ToastPresenter.shared.show(state.tn("settings.scripts.updateSuccess", ["name": plugin.name, "version": plugin.version]))
                        state.notifyScriptsChanged()
                    }
                } catch {
                    await MainActor.run {
                        updating.remove(plugin.id)
                        ToastPresenter.shared.show(state.tn("settings.scripts.updateError", ["error": error.localizedDescription]), isError: true)
                    }
                }
            }
        }
    }
}
