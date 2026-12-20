import Foundation
import CryptoKit
import AppKit

// MARK: - File Info

struct FileInfoItem: Codable, Equatable, Identifiable {
    var id: String { path }
    var name: String
    var path: String
    var size: Int64
    var isDir: Bool
    var exists: Bool
    var extensionName: String

    enum CodingKeys: String, CodingKey {
        case name, path, size, isDir = "is_dir", exists, extensionName = "extension"
    }

    init(name: String, path: String, size: Int64, isDir: Bool, exists: Bool, extensionName: String) {
        self.name = name
        self.path = path
        self.size = size
        self.isDir = isDir
        self.exists = exists
        self.extensionName = extensionName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        isDir = try c.decodeIfPresent(Bool.self, forKey: .isDir) ?? false
        exists = try c.decodeIfPresent(Bool.self, forKey: .exists) ?? false
        extensionName = try c.decodeIfPresent(String.self, forKey: .extensionName) ?? ""
    }

    var formattedSize: String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(size)
        var idx = 0
        while value >= 1024 && idx < units.count - 1 {
            value /= 1024
            idx += 1
        }
        if idx == 0 { return "\(Int64(size)) \(units[idx])" }
        return String(format: "%.1f %@", value, units[idx])
    }
}

// MARK: - Clipboard Item

struct ClipboardItem: Identifiable, Equatable {
    var id: String
    var content: String
    var contentType: String
    var contentHash: String
    var imageData: Data?
    var filePaths: String
    var fileInfo: String
    var timestamp: Date
    var source: String
    var charCount: Int
    var wordCount: Int
    var isFavorite: Int
    var ocrText: String

    var fileInfos: [FileInfoItem] {
        guard !fileInfo.isEmpty, let data = fileInfo.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([FileInfoItem].self, from: data)) ?? []
    }

    var filePathsList: [String] {
        guard !filePaths.isEmpty, let data = filePaths.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    /// Item object passed to JavaScript scripts, matching the old Wails model shape.
    func scriptDictionary(includeImageData: Bool = false) -> [String: Any] {
        var dict: [String: Any] = [
            "ID": id,
            "Content": content,
            "ContentType": contentType,
            "ContentHash": contentHash,
            "ImageData": includeImageData ? (imageData.map { Array($0) } ?? []) : [],
            "FilePaths": filePaths,
            "FileInfo": fileInfo,
            "Timestamp": ISO8601DateFormatter().string(from: timestamp),
            "Source": source,
            "CharCount": charCount,
            "WordCount": wordCount,
            "IsFavorite": isFavorite,
            "OCRText": ocrText
        ]
        dict["Timestamp"] = ISO8601DateFormatter().string(from: timestamp)
        return dict
    }
}

// MARK: - User Script

struct UserScript: Identifiable, Equatable, Codable {
    var id: String
    var name: String
    var enabled: Bool
    var trigger: String
    var contentTypes: [String]
    var keywords: [String]
    var script: String
    var description: String
    var sortOrder: Int
    var pluginID: String
    var pluginVersion: String
    var createdAt: Date
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, trigger, contentTypes, keywords, script, description
        case sortOrder, pluginID, pluginVersion, createdAt, updatedAt
    }

    init(id: String = "", name: String = "", enabled: Bool = true, trigger: String = "manual",
         contentTypes: [String] = [], keywords: [String] = [], script: String = "",
         description: String = "", sortOrder: Int = 0, pluginID: String = "",
         pluginVersion: String = "", createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.trigger = trigger
        self.contentTypes = contentTypes
        self.keywords = keywords
        self.script = script
        self.description = description
        self.sortOrder = sortOrder
        self.pluginID = pluginID
        self.pluginVersion = pluginVersion
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Identifier used by the local HTTP service (same rule as the old Go implementation).
    var httpIdentifier: String {
        if !pluginID.isEmpty { return pluginID }
        let chars = Array(id)
        if chars.count >= 15 {
            return String(chars[6..<14])
        }
        if chars.count > 6 {
            return String(chars[6...])
        }
        return id
    }
}

// MARK: - Script Result

struct ScriptResult: Equatable {
    var error: String?
    var returnValue: Any?
    var timestamp: Date = Date()
    var scriptName: String?
    var status: ScriptStatus = .completed

    static func == (lhs: ScriptResult, rhs: ScriptResult) -> Bool {
        lhs.error == rhs.error && lhs.scriptName == rhs.scriptName &&
        lhs.status == rhs.status && lhs.timestamp == rhs.timestamp &&
        String(describing: lhs.returnValue) == String(describing: rhs.returnValue)
    }

    var formattedReturnValue: String {
        guard let value = returnValue else { return "" }
        if value is NSNull { return "null" }
        if let s = value as? String { return s }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(describing: value)
    }
}

enum ScriptStatus: String {
    case executing
    case streaming
    case completed
    case error
}

// MARK: - Online Plugin

struct PluginInfo: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var description: String
    var author: String
    var version: String
    var category: String
    var tags: [String]
    var scriptUrl: String
    var icon: String
    var trigger: String
    var contentTypes: [String]
    var keywords: [String]

    enum CodingKeys: String, CodingKey {
        case id, name, description, author, version, category, tags, scriptUrl, icon, trigger, contentTypes, keywords
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        scriptUrl = try c.decodeIfPresent(String.self, forKey: .scriptUrl) ?? ""
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? ""
        trigger = try c.decodeIfPresent(String.self, forKey: .trigger) ?? "manual"
        contentTypes = try c.decodeIfPresent([String].self, forKey: .contentTypes) ?? []
        keywords = try c.decodeIfPresent([String].self, forKey: .keywords) ?? []
    }
}

struct PluginsResponse: Codable {
    var version: String
    var lastUpdated: String?
    var plugins: [PluginInfo]
}

// MARK: - App Settings

struct AppSettingsData: Codable, Equatable {
    var autoClean: Bool = true
    var retentionDays: Int = 30
    var pageSize: Int = 50
    var password: String = ""
    var hotkey: String = "Command+Option+c"
    var backgroundMode: Bool = false
    var doubleClickPaste: Bool = true
    var autoStart: Bool = false
    var language: String = "zh-CN"

    init() {}

    enum CodingKeys: String, CodingKey {
        case autoClean, retentionDays, pageSize, password, hotkey, backgroundMode, doubleClickPaste, autoStart, language
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoClean = try c.decodeIfPresent(Bool.self, forKey: .autoClean) ?? true
        retentionDays = try c.decodeIfPresent(Int.self, forKey: .retentionDays) ?? 30
        pageSize = try c.decodeIfPresent(Int.self, forKey: .pageSize) ?? 50
        password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? "Command+Option+c"
        if hotkey.isEmpty { hotkey = "Command+Option+c" }
        backgroundMode = try c.decodeIfPresent(Bool.self, forKey: .backgroundMode) ?? false
        doubleClickPaste = try c.decodeIfPresent(Bool.self, forKey: .doubleClickPaste) ?? true
        autoStart = try c.decodeIfPresent(Bool.self, forKey: .autoStart) ?? false
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "zh-CN"
    }
}

// MARK: - Content helpers

enum ClipboardContentHelper {
    static let supportedTypes = ["Text", "Image", "File", "URL", "Color", "JSON"]

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    static func filePathsHash(_ pathsJSON: String) -> String {
        guard !pathsJSON.isEmpty else { return "" }
        guard let data = pathsJSON.data(using: .utf8),
              let paths = try? JSONDecoder().decode([String].self, from: data) else {
            return sha256Hex(pathsJSON)
        }
        let sorted = paths.sorted()
        if let encoded = try? JSONSerialization.data(withJSONObject: sorted, options: [.withoutEscapingSlashes]),
           let str = String(data: encoded, encoding: .utf8) {
            return sha256Hex(str)
        }
        return sha256Hex(pathsJSON)
    }

    static func contentHash(for item: ClipboardItem) -> String {
        switch item.contentType {
        case "Image":
            guard let data = item.imageData, !data.isEmpty else { return "" }
            return sha256Hex(data)
        case "File":
            return filePathsHash(item.filePaths)
        default:
            return sha256Hex(item.content)
        }
    }

    static func detectContentType(_ content: String) -> String {
        if content.isEmpty { return "Text" }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Text" }

        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) ||
            (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
            if let data = trimmed.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return "JSON"
            }
        }

        if trimmed.count > 4 && (trimmed.hasPrefix("http") || trimmed.hasPrefix("www")) {
            return "URL"
        }
        if isColorFormat(trimmed) { return "Color" }
        return "Text"
    }

    static func isColorFormat(_ content: String) -> Bool {
        let patterns = [
            "^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$",
            "^rgb\\s*\\(\\s*\\d{1,3}\\s*,\\s*\\d{1,3}\\s*,\\s*\\d{1,3}\\s*\\)$",
            "^rgba\\s*\\(\\s*\\d{1,3}\\s*,\\s*\\d{1,3}\\s*,\\s*\\d{1,3}\\s*,\\s*[0-9.]+\\s*\\)$",
            "^hsl\\s*\\(\\s*\\d{1,3}\\s*,\\s*\\d{1,3}%\\s*,\\s*\\d{1,3}%\\s*\\)$",
            "^hsla\\s*\\(\\s*\\d{1,3}\\s*,\\s*\\d{1,3}%\\s*,\\s*\\d{1,3}%\\s*,\\s*[0-9.]+\\s*\\)$"
        ]
        for p in patterns {
            if content.range(of: p, options: .regularExpression) != nil { return true }
        }
        return false
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0x2A700...0x2B73F,
             0x2B740...0x2B81F, 0x2B820...0x2CEAF, 0xF900...0xFAFF, 0x2F800...0x2FA1F,
             0x3040...0x309F, 0x30A0...0x30FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    static func isWordCharacter(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "_" || scalar == "-" { return true }
        if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) { return true }
        return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    static func countWords(_ content: String) -> Int {
        if content.isEmpty { return 0 }
        var count = 0
        var inWord = false
        for scalar in content.unicodeScalars {
            if isCJK(scalar) {
                if inWord { count += 1; inWord = false }
                count += 1
            } else if isWordCharacter(scalar) {
                inWord = true
            } else {
                if inWord { count += 1; inWord = false }
            }
        }
        if inWord { count += 1 }
        return count
    }

    static func formatFileSize(_ size: Int64) -> String {
        let unit: Int64 = 1024
        if size < unit { return "\(size) B" }
        var div = Double(unit)
        var exp = 0
        var n = Double(size) / Double(unit)
        while n >= Double(unit) {
            div *= Double(unit)
            exp += 1
            n /= Double(unit)
        }
        let units = Array("KMGTPE")
        let idx = min(exp, units.count - 1)
        return String(format: "%.1f ", Double(size) / div) + String(units[idx]) + "B"
    }

    static func makeFileInfo(path: String) -> FileInfoItem {
        let name = (path as NSString).lastPathComponent
        let ext = (path as NSString).pathExtension.lowercased()
        var info = FileInfoItem(name: name, path: path, size: 0, isDir: false, exists: false, extensionName: ext)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir) {
            info.exists = true
            info.isDir = isDir.boolValue
            if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
               let size = attrs[.size] as? NSNumber {
                info.size = size.int64Value
            }
            if info.isDir { info.extensionName = "" }
        }
        return info
    }

    static func makeDisplayDescription(for filePaths: [String], infos: [FileInfoItem]) -> String {
        var total: Int64 = 0
        for info in infos { total += info.size }
        if filePaths.count == 1, let info = infos.first {
            if info.isDir { return "📁 \(info.name)" }
            return "📄 \(info.name) (\(formatFileSize(info.size)))"
        }
        return "📦 \(filePaths.count) 个文件/文件夹 (\(formatFileSize(total)))"
    }
}

// MARK: - Date parsing/formatting for Go-compatible SQLite timestamps

enum ClipDate {
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let formatters: [DateFormatter] = {
        let patterns = [
            "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX",
            "yyyy-MM-dd HH:mm:ss.SSSSSSZZZZZ",
            "yyyy-MM-dd HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd HH:mm:ss.SSS Z",
            "yyyy-MM-dd HH:mm:ssZ",
            "yyyy-MM-dd HH:mm:ss Z",
            "yyyy-MM-dd HH:mm:ss.SSSSSSSSSZ",
            "yyyy-MM-dd HH:mm:ss.SSSSSSSSS Z",
            "yyyy-MM-dd HH:mm:ss.SSS",
            "yyyy-MM-dd HH:mm:ss"
        ]
        return patterns.map { pattern in
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = pattern
            return f
        }
    }()

    static func parse(_ raw: String) -> Date {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return Date() }
        if let d = isoFractional.date(from: trimmed.replacingOccurrences(of: " ", with: "T", options: .literal, range: trimmed.range(of: " "))) {
            return d
        }
        if let d = iso.date(from: trimmed) { return d }
        // Try replacing first space with T
        if let spaceIdx = trimmed.firstIndex(of: " ") {
            var isoStr = trimmed
            isoStr.replaceSubrange(spaceIdx...spaceIdx, with: "T")
            if let d = isoFractional.date(from: isoStr) { return d }
            if let d = iso.date(from: isoStr) { return d }
        }
        for f in formatters {
            if let d = f.date(from: trimmed) { return d }
        }
        return Date()
    }

    private static let dbFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX"
        return f
    }()

    private static let cutoffFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func dbString(from date: Date) -> String {
        dbFormatter.string(from: date)
    }

    static func cutoffString(for date: Date) -> String {
        cutoffFormatter.string(from: date)
    }
}

// MARK: - Password hashing

enum PasswordHasher {
    static func hash(_ password: String) -> String {
        ClipboardContentHelper.sha256Hex(password)
    }
}

// MARK: - Script trigger matching

enum ScriptMatcher {
    static func shouldTrigger(script: UserScript, item: ClipboardItem) -> Bool {
        guard script.enabled else { return false }
        if !script.contentTypes.isEmpty && !script.contentTypes.contains(item.contentType) {
            return false
        }
        if !script.keywords.isEmpty {
            let content = item.content
            let lowerContent = content.lowercased()
            var matched = false
            for keyword in script.keywords {
                if keyword.hasPrefix("/") && keyword.count > 1 {
                    let regexStr = String(keyword.dropFirst())
                    if let lastSlash = regexStr.lastIndex(of: "/") {
                        let pattern = String(regexStr[..<lastSlash])
                        let flags = String(regexStr[regexStr.index(after: lastSlash)...])
                        if pattern.isEmpty {
                            if lowerContent.contains(keyword.lowercased()) { matched = true; break }
                            continue
                        }
                        var options: NSRegularExpression.Options = []
                        if flags.contains("i") { options.insert(.caseInsensitive) }
                        if flags.contains("m") { options.insert(.anchorsMatchLines) }
                        if flags.contains("s") { options.insert(.dotMatchesLineSeparators) }
                        if let regex = try? NSRegularExpression(pattern: pattern, options: options) {
                            let range = NSRange(content.startIndex..<content.endIndex, in: content)
                            if regex.firstMatch(in: content, options: [], range: range) != nil {
                                matched = true
                                break
                            }
                        } else if lowerContent.contains(keyword.lowercased()) {
                            matched = true
                            break
                        }
                    } else if lowerContent.contains(keyword.lowercased()) {
                        matched = true
                        break
                    }
                } else if lowerContent.contains(keyword.lowercased()) {
                    matched = true
                    break
                }
            }
            if !matched { return false }
        }
        return true
    }
}

// MARK: - Misc utilities

extension String {
    func truncated(_ maxLength: Int) -> String {
        if count <= maxLength { return self }
        let end = index(startIndex, offsetBy: maxLength)
        return String(self[..<end]) + "..."
    }

    var isBlank: Bool {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

func formatRelativeTime(_ date: Date, language: String = "zh-CN") -> String {
    let now = Date()
    let diff = max(0, now.timeIntervalSince(date))
    let minutes = Int(diff / 60)
    let hours = Int(diff / 3600)
    let days = Int(diff / 86400)
    if language.hasPrefix("zh") {
        if minutes < 60 { return "\(minutes)分钟前" }
        if hours < 24 { return "\(hours)小时前" }
        if days < 7 { return "\(days)天前" }
    } else if language.hasPrefix("fr") {
        if minutes < 60 { return "il y a \(minutes) min" }
        if hours < 24 { return "il y a \(hours) h" }
        if days < 7 { return "il y a \(days) j" }
    } else if language.hasPrefix("ar") {
        if minutes < 60 { return "منذ \(minutes) دقيقة" }
        if hours < 24 { return "منذ \(hours) ساعة" }
        if days < 7 { return "منذ \(days) يوم" }
    } else {
        if minutes < 60 { return "\(minutes)m ago" }
        if hours < 24 { return "\(hours)h ago" }
        if days < 7 { return "\(days)d ago" }
    }
    let f = DateFormatter()
    f.locale = Locale(identifier: language)
    f.dateFormat = "MM-dd HH:mm"
    return f.string(from: date)
}
