import SwiftUI
import AppKit

struct ScriptSelectorView: View {
    @EnvironmentObject private var state: AppState
    @State private var scripts: [UserScript] = []
    @State private var showManager = false
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                HStack {
                    Text(state.t("scripts.selectScript"))
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button {
                        showManager = true
                    } label: {
                        Label(state.t("settings.scripts.manage"), systemImage: "gearshape")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button {
                        state.showScriptSelector = false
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

            if scripts.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(state.t("scripts.noManualScripts"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(scripts.enumerated()), id: \.element.id) { index, script in
                            Button {
                                if let item = state.currentItem {
                                    state.runManualScript(script, for: item)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "puzzlepiece.extension")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(script.name)
                                            .font(.system(size: 13))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if !script.description.isEmpty {
                                            Text(script.description)
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if state.isCommandPressed && index < 9 {
                                        Text("\(index + 1)")
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.07)))
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().opacity(0.4).padding(.leading, 40)
                        }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
        .frame(width: 440, height: 420)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showManager) {
            ScriptManagerView()
                .environmentObject(state)
        }
        .onAppear {
            reload()
            installKeyMonitor()
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            state.isCommandPressed = false
        }
        .onChange(of: showManager) { _, presented in
            if !presented { reload() }
        }
        .onChange(of: state.scriptsRevision) { _, _ in reload() }
    }

    private func reload() {
        scripts = state.manualScripts()
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
            if event.type == .flagsChanged {
                state.isCommandPressed = event.modifierFlags.contains(.command)
                return event
            }
            if event.type == .keyUp {
                state.isCommandPressed = event.modifierFlags.contains(.command)
                return event
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags == [.command] {
                state.isCommandPressed = true
                let chars = event.charactersIgnoringModifiers ?? ""
                if let num = Int(chars), num >= 1, num <= 9, num - 1 < scripts.count, !showManager {
                    let script = scripts[num - 1]
                    if let item = state.currentItem {
                        state.isCommandPressed = false
                        DispatchQueue.main.async {
                            state.runManualScript(script, for: item)
                        }
                    }
                    return nil
                }
            } else {
                state.isCommandPressed = false
            }
            return event
        }
    }
}
