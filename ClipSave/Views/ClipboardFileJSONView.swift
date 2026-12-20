import SwiftUI

struct ClipboardFileView: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(item.fileInfos) { info in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: info.isDir ? "folder.fill" : "doc.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.clipBlue)
                            .frame(width: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(info.name)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(.clipLabel)
                                .lineLimit(2)
                            HStack(spacing: 8) {
                                if !info.isDir {
                                    Text(info.formattedSize)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.clipSecondary)
                                }
                                if !info.exists {
                                    Text(state.t("components.file.fileNotExists"))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.clipDanger)
                                }
                            }
                        }
                        Spacer()
                    }
                    Text(info.path)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.clipSecondary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
                    if info.exists {
                        Button {
                            state.openFileInFinder(path: info.path)
                        } label: {
                            Label(state.t("components.file.openInFinder"), systemImage: "folder")
                        }
                        .buttonStyle(SoftButtonStyle(compact: true))
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Divider().opacity(0.35) }
            }
            if item.fileInfos.isEmpty {
                Text(item.content)
                    .font(.system(size: 14))
                    .foregroundStyle(.clipLabel)
            }
        }
    }
}

struct ClipboardJSONView: View {
    @EnvironmentObject private var state: AppState
    let item: ClipboardItem

    @State private var text = ""
    @State private var treeMode = false

    private var tree: [JSONNode] {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return [] }
        return JSONNode.makeChildren(from: obj, key: nil, path: "root")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    formatJSON(pretty: true)
                } label: {
                    Text("Format")
                }
                .buttonStyle(SoftButtonStyle(compact: true))

                Button {
                    formatJSON(pretty: false)
                } label: {
                    Text("Compact")
                }
                .buttonStyle(SoftButtonStyle(compact: true))

                Picker("", selection: $treeMode) {
                    Text("Text").tag(false)
                    Text("Tree").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 120)

                Spacer()

                Button {
                    state.copyText(text)
                } label: {
                    Label(state.t("main.copy"), systemImage: "doc.on.doc")
                }
                .buttonStyle(SoftButtonStyle(compact: true))
            }

            if treeMode {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(tree) { node in
                            JSONNodeView(node: node, depth: 0)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 360, maxHeight: 520)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.025)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.clipSeparator.opacity(0.55), lineWidth: 1))
            } else {
                TextEditor(text: Binding(get: { text }, set: { newValue in
                    text = newValue
                    state.setJSONEdit(itemID: item.id, text: newValue)
                }))
                .font(.system(size: 12.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 360, maxHeight: 520)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.clipField))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.clipSeparator.opacity(0.55), lineWidth: 1))
            }

            HStack(spacing: 8) {
                Text("JSON")
                    .font(.system(size: 11))
                    .foregroundStyle(.clipSecondary)
                Spacer()
                Text("\(text.count) chars · \(text.components(separatedBy: "\n").count) lines")
                    .font(.system(size: 11))
                    .foregroundStyle(.clipSecondary)
            }
        }
        .onAppear {
            if text.isEmpty { text = state.jsonText(for: item) }
        }
    }

    private func formatJSON(pretty: Bool) {
        guard let data = text.data(using: .utf8) else { return }
        do {
            let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            let options: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys] : []
            let formatted = try JSONSerialization.data(withJSONObject: obj, options: options)
            if let str = String(data: formatted, encoding: .utf8) {
                text = str
                state.setJSONEdit(itemID: item.id, text: str)
            }
        } catch {
            ToastPresenter.shared.show("JSON: \(error.localizedDescription)", isError: true)
        }
    }
}

struct JSONNode: Identifiable {
    let id: String
    let key: String?
    let value: String?
    let children: [JSONNode]?
    let isArray: Bool

    static func makeChildren(from value: Any, key: String?, path: String) -> [JSONNode] {
        if let dict = value as? [String: Any] {
            return dict.keys.sorted().map { k in
                let child = dict[k] ?? NSNull()
                return makeNode(value: child, key: k, path: path + "." + k)
            }
        }
        if let arr = value as? [Any] {
            return arr.enumerated().map { idx, child in
                makeNode(value: child, key: "[\(idx)]", path: path + "[\(idx)]")
            }
        }
        return [makeNode(value: value, key: key, path: path)]
    }

    static func makeNode(value: Any, key: String?, path: String) -> JSONNode {
        if let dict = value as? [String: Any] {
            return JSONNode(id: path, key: key, value: nil,
                            children: makeChildren(from: dict, key: key, path: path), isArray: false)
        }
        if let arr = value as? [Any] {
            return JSONNode(id: path, key: key, value: nil,
                            children: makeChildren(from: arr, key: key, path: path), isArray: true)
        }
        let display: String
        if value is NSNull {
            display = "null"
        } else if let s = value as? String {
            display = "\"\(s)\""
        } else if let n = value as? NSNumber {
            display = "\(n)"
        } else {
            display = String(describing: value)
        }
        return JSONNode(id: path, key: key, value: display, children: nil, isArray: false)
    }
}

struct JSONNodeView: View {
    let node: JSONNode
    let depth: Int
    @State private var expanded = true

    var body: some View {
        if let children = node.children {
            VStack(alignment: .leading, spacing: 3) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.clipSecondary)
                            .frame(width: 12)
                        Text(node.key ?? (node.isArray ? "[...]" : "{...}"))
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.clipLabel)
                        Text(node.isArray ? "[\(children.count)]" : "{\(children.count)}")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.clipSecondary)
                    }
                }
                .buttonStyle(.plain)
                if expanded {
                    ForEach(children) { child in
                        JSONNodeView(node: child, depth: depth + 1)
                            .padding(.leading, 14)
                    }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 4) {
                Text(node.key.map { "\($0):" } ?? "")
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.clipBlue)
                Text(node.value ?? "")
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(node.value == "null" ? .clipSecondary : .clipLabel)
                    .textSelection(.enabled)
            }
        }
    }
}
