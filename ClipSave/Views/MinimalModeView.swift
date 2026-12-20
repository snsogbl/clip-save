import SwiftUI
import AppKit

struct MinimalModeView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                WindowDragArea()
                HStack(spacing: 2) {
                    Spacer()
                    IconCircleButton(systemName: state.isAlwaysOnTop ? "pin.fill" : "pin",
                                     active: state.isAlwaysOnTop,
                                     size: 26,
                                     help: "置顶") {
                        state.toggleAlwaysOnTop()
                    }
                    IconCircleButton(systemName: "gearshape", size: 26, help: state.t("settings.title")) {
                        state.openSettings()
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .padding(.top, 1)
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(height: 36)

            Divider().opacity(0.45)

            HStack(spacing: 6) {
                Picker("", selection: Binding(get: { state.leftTab }, set: { tab in
                    state.switchTab(tab)
                })) {
                    Text(state.t("main.listTitle")).tag(LeftTab.all)
                    Text(state.t("main.favorite")).tag(LeftTab.fav)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .fixedSize()

                ClipSearchField(text: $state.searchKeyword,
                                placeholder: state.t("main.searchPlaceholder"),
                                focusToken: state.focusSearchToken,
                                width: nil,
                                height: 26,
                                onChange: { state.updateSearch($0) })
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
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
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(state.t("main.emptyState"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(Array(state.items.enumerated()), id: \.element.id) { index, item in
                            MinimalItemRow(item: item,
                                           index: index,
                                           showBadge: state.isCommandPressed && index < 9)
                                .id(item.id)
                                .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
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
                                .onAppear { state.loadThumbnailIfNeeded(for: item) }
                                .onTapGesture {
                                    state.selectItem(id: item.id)
                                }
                                .simultaneousGesture(TapGesture(count: 2).onEnded {
                                    state.handleDoubleClick(item)
                                })
                                .contextMenu {
                                    Button(state.t("main.copy")) { state.copyItem(id: item.id) }
                                    Button(state.t("main.send")) { state.sendItem(item) }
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
        .ignoresSafeArea(.container, edges: .top)
    }
}

struct MinimalItemRow: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem
    let index: Int
    let showBadge: Bool

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            if item.contentType == "Image" {
                imageContent
            } else {
                textContent
            }
        }
        .padding(.vertical, item.contentType == "Image" ? 4 : 4)
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) {
            if hovering {
                HStack(spacing: 2) {
                    actionButton("paperplane", help: state.t("main.send")) { state.sendItem(item) }
                    actionButton("doc.on.doc", help: state.t("main.copy")) { state.copyItem(id: item.id) }
                    actionButton("trash", help: state.t("main.delete")) { state.deleteItem(id: item.id) }
                    actionButton(item.isFavorite == 1 ? "star.fill" : "star",
                                 help: state.t("main.favorite"),
                                 tint: item.isFavorite == 1 ? .orange : .secondary) {
                        state.toggleFavorite(id: item.id)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.regularMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)
                )
                .padding(.trailing, 4)
            }
        }
        .onHover { hovering = $0 }
    }

    private var textContent: some View {
        HStack(spacing: 6) {
            Text(item.content)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if item.contentType == "Color" {
                Circle()
                    .fill(Color(nsColor: ColorUtils.parse(item.content)?.nsColor ?? .clear))
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
            }
            if item.isFavorite == 1 {
                Image(systemName: "star.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            }
            if showBadge && index < 9 && !hovering {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08)))
            }
        }
    }

    private var imageContent: some View {
        ZStack(alignment: .topTrailing) {
            Color.primary.opacity(0.05)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    if let thumb = state.thumbnails[item.id] {
                        Image(nsImage: thumb)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            if item.isFavorite == 1 && !hovering {
                Image(systemName: "star.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
                    .frame(width: 17, height: 17)
                    .background(Circle().fill(.regularMaterial))
                    .offset(x: -4, y: 4)
            }
        }
    }

    private func actionButton(_ systemName: String, help: String, tint: Color = .secondary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
