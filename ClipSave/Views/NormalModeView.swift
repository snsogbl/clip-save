import SwiftUI
import AppKit

struct NormalModeView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider().opacity(0.55)
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 280)
                Divider().opacity(0.45)
                detailPanel
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: .top)
    }

    // MARK: - Native-style unified toolbar

    private var topBar: some View {
        ZStack {
            WindowDragArea()

            HStack(spacing: 6) {
                Text(state.t("app.title"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.leading, 74)

                Spacer(minLength: 8)

                IconCircleButton(systemName: state.isAlwaysOnTop ? "pin.fill" : "pin",
                                 active: state.isAlwaysOnTop,
                                 tint: .secondary,
                                 help: "置顶") {
                    state.toggleAlwaysOnTop()
                }

                Menu {
                    ForEach(Localization.supportedLanguages, id: \.self) { lang in
                        Button {
                            state.settings.language = lang
                            ToastPresenter.shared.show(state.t("message.settingsSaved"))
                        } label: {
                            HStack {
                                Text(Localization.languageDisplayName(lang))
                                if state.language == lang { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "globe")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(state.t("settings.language"))

                filterPicker

                ClipSearchField(text: $state.searchKeyword,
                                placeholder: state.t("main.searchPlaceholder"),
                                focusToken: state.focusSearchToken,
                                width: 220,
                                height: 28,
                                onChange: { state.updateSearch($0) })

                IconCircleButton(systemName: "gearshape", help: state.t("settings.title")) {
                    state.openSettings()
                }
            }
            .frame(height: 28)
            .padding(.horizontal, 12)
            .padding(.top, 2)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(height: 38)
    }

    private var filterPicker: some View {
        Menu {
            Button { state.setFilterType("") } label: {
                filterMenuLabel(state.t("main.filterAll"), selected: state.filterType.isEmpty)
            }
            Divider()
            ForEach([("Text", "main.filterText"), ("Image", "main.filterImage"),
                     ("File", "main.filterFile"), ("URL", "main.filterUrl"),
                     ("Color", "main.filterColor"), ("JSON", "main.filterJSON")], id: \.0) { type, key in
                Button { state.setFilterType(type) } label: {
                    filterMenuLabel(state.t(key), selected: state.filterType == type)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(filterTitle(state.filterType))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(state.t("main.filterAll"))
    }

    private func filterMenuLabel(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title)
            if selected { Image(systemName: "checkmark") }
        }
    }

    private func filterTitle(_ type: String) -> String {
        switch type {
        case "Text": return state.t("main.filterText")
        case "Image": return state.t("main.filterImage")
        case "File": return state.t("main.filterFile")
        case "URL": return state.t("main.filterUrl")
        case "Color": return state.t("main.filterColor")
        case "JSON": return state.t("main.filterJSON")
        default: return state.t("main.filterAll")
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { state.leftTab }, set: { tab in
                state.switchTab(tab)
            })) {
                Label(state.t("main.listTitle"), systemImage: "list.bullet").tag(LeftTab.all)
                Label(state.t("main.favorite"), systemImage: "star").tag(LeftTab.fav)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)

            if state.loading && state.items.isEmpty {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(state.t("main.loading"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(state.t("main.emptyState"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(Array(state.items.enumerated()), id: \.element.id) { index, item in
                            NativeHistoryRow(item: item,
                                             index: index,
                                             showBadge: state.isCommandPressed && index < 9,
                                             isSelected: state.currentItem?.id == item.id)
                                .id(item.id)
                                .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                                .listRowBackground(
                                    Group {
                                        if state.currentItem?.id == item.id {
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(Color.accentColor.opacity(0.17))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .stroke(Color.white.opacity(0.28), lineWidth: 0.5)
                                                )
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                        } else {
                                            Color.clear
                                        }
                                    }
                                )
                                .listRowSeparator(.hidden)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    state.selectItem(id: item.id)
                                }
                                .simultaneousGesture(TapGesture(count: 2).onEnded {
                                    state.handleDoubleClick(item)
                                })
                                .contextMenu {
                                    Button(state.t("main.copy")) { state.copyItem(id: item.id) }
                                    Button(state.t("scripts.runScript")) {
                                        state.selectItem(item)
                                        state.openScriptSelector()
                                    }
                                    Button(item.isFavorite == 1 ? state.t("main.unfavorite") : state.t("main.favorite")) {
                                        state.toggleFavorite(id: item.id)
                                    }
                                    Divider()
                                    Button(state.t("main.delete"), role: .destructive) { state.deleteItem(id: item.id) }
                                }
                        }
                    }
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                    .onChange(of: state.currentItem?.id) { _, newID in
                        guard let newID else { return }
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Detail

    private var detailPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let item = state.currentItem {
                ClipboardTitleView(item: item)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                Divider().opacity(0.45)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        GroupPanel(padding: 16, corner: 0) {
                            ContentDetailView(item: item)
                        }
                        Divider().opacity(0.4)
                        InfoPanelView(item: item)
                        if let result = state.scriptResults[item.id] {
                            Divider().opacity(0.4)
                            ScriptResultView(itemID: item.id, result: result)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(state.t("main.welcome"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct NativeHistoryRow: View {
    let item: ClipboardItem
    let index: Int
    let showBadge: Bool
    var isSelected: Bool = false
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.content)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 5) {
                    Text(item.contentType)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Text(formatRelativeTime(item.timestamp, language: state.language))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if item.contentType == "Color" {
                Circle()
                    .fill(Color(nsColor: ColorUtils.parse(item.content)?.nsColor ?? .clear))
                    .frame(width: 15, height: 15)
                    .overlay(Circle().stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
            }
            if item.isFavorite == 1 {
                Image(systemName: "star.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
            if showBadge && index < 9 {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 14, minHeight: 14)
                    .padding(.horizontal, 2)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08)))
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }

    private var iconName: String {
        switch item.contentType {
        case "Text": return "doc.text"
        case "URL": return "link"
        case "File": return "folder"
        case "Color": return "paintbrush"
        case "Image": return "photo"
        case "JSON": return "curlybraces"
        default: return "doc"
        }
    }
}

struct ClipboardTitleView: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(displayContent)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text("\(state.t("main.source")) \(item.source.isEmpty ? "Unknown" : item.source)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button {
                    state.copyItem(id: item.id)
                } label: {
                    Label(state.t("main.copy"), systemImage: "doc.on.doc")
                }
                .buttonStyle(SoftButtonStyle(compact: true))

                Button {
                    state.toggleFavorite(id: item.id)
                } label: {
                    Label(item.isFavorite == 1 ? state.t("main.unfavorite") : state.t("main.favorite"),
                          systemImage: item.isFavorite == 1 ? "star.fill" : "star")
                }
                .buttonStyle(SoftButtonStyle(active: item.isFavorite == 1, compact: true))

                Button {
                    state.openScriptSelector()
                } label: {
                    Label(state.t("scripts.runScript"), systemImage: "play.circle")
                }
                .buttonStyle(SoftButtonStyle(compact: true))

                Button {
                    state.deleteItem(id: item.id)
                } label: {
                    Label(state.t("main.delete"), systemImage: "trash")
                }
                .buttonStyle(SoftButtonStyle(danger: true, compact: true))
            }
            .fixedSize()
        }
    }

    private var displayContent: String {
        if item.content.count > 30 {
            return String(item.content.prefix(27)) + "..."
        }
        return item.content
    }
}

struct InfoPanelView: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem

    var body: some View {
        GroupPanel(padding: 0, corner: 0) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                row(state.t("main.source"), item.source)
                row(state.t("main.contentType"), item.contentType)
                if item.contentType == "File" {
                    row(state.t("main.fileCount"), "\(item.wordCount)")
                } else {
                    row(state.t("main.charCount"), "\(item.charCount)")
                    row(state.t("main.wordCount"), "\(item.wordCount)")
                }
                row(state.t("main.createTime"), formattedDate)
            }
        }
    }

    private var formattedDate: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: state.language)
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f.string(from: item.timestamp)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
    }
}
