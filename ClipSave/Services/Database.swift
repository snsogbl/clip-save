import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

struct SaveClipboardResult {
    let id: String
    let inserted: Bool
}

final class Database {
    static let shared = Database()

    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var opened = false

    var databasePath: String {
        if let override = ProcessInfo.processInfo.environment["CLIPSAVE_DB_PATH"], !override.isEmpty {
            return override
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".clipsave/clipboard.db").path
    }

    private init() {}

    // MARK: - Open / migration

    @discardableResult
    func open() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if opened { return true }

        let path = databasePath
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        if sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            NSLog("ClipSave: failed to open database at \(path): \(String(cString: sqlite3_errmsg(db)))")
            return false
        }
        sqlite3_busy_timeout(db, 3000)
        opened = true
        createTables()
        migrateColumns()
        createScriptTable()
        initDefaultSettings()
        initDefaultTextRecordIfNeeded()
        return true
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        if db != nil {
            sqlite3_close(db)
            db = nil
            opened = false
        }
    }

    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        var err: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(db, sql, nil, nil, &err)
        if code != SQLITE_OK {
            if let err { NSLog("ClipSave SQL error: \(String(cString: err))"); sqlite3_free(err) }
            return false
        }
        return true
    }

    private func queryInt(_ sql: String, bind: ((OpaquePointer) -> Void)? = nil) -> Int {
        guard let db else { return 0 }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return 0
    }

    private func columnExists(table: String, column: String) -> Bool {
        guard let db else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM pragma_table_info('\(table)') WHERE name = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, column, -1, SQLITE_TRANSIENT)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return sqlite3_column_int64(stmt, 0) > 0
        }
        return false
    }

    private func createTables() {
        _ = exec("""
        CREATE TABLE IF NOT EXISTS clipboard_items (
            id TEXT PRIMARY KEY,
            content TEXT NOT NULL,
            content_type TEXT NOT NULL,
            image_data BLOB,
            file_paths TEXT,
            file_info TEXT,
            timestamp DATETIME NOT NULL,
            source TEXT,
            char_count INTEGER,
            word_count INTEGER,
            content_hash TEXT,
            is_favorite INTEGER DEFAULT 0,
            ocr_text TEXT,
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP
        );
        CREATE INDEX IF NOT EXISTS idx_timestamp ON clipboard_items(timestamp DESC);
        CREATE INDEX IF NOT EXISTS idx_content_type ON clipboard_items(content_type);
        CREATE TABLE IF NOT EXISTS app_settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
        );
        """)
    }

    private func migrateColumns() {
        if !columnExists(table: "clipboard_items", column: "content_hash") {
            _ = exec("ALTER TABLE clipboard_items ADD COLUMN content_hash TEXT")
        }
        _ = exec("CREATE INDEX IF NOT EXISTS idx_content_hash ON clipboard_items(content_hash, content_type)")
        if !columnExists(table: "clipboard_items", column: "ocr_text") {
            _ = exec("ALTER TABLE clipboard_items ADD COLUMN ocr_text TEXT")
        }
        if !columnExists(table: "clipboard_items", column: "is_favorite") {
            _ = exec("ALTER TABLE clipboard_items ADD COLUMN is_favorite INTEGER DEFAULT 0")
            _ = exec("CREATE INDEX IF NOT EXISTS idx_is_favorite ON clipboard_items(is_favorite)")
        }
    }

    private func createScriptTable() {
        _ = exec("""
        CREATE TABLE IF NOT EXISTS user_scripts (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            enabled INTEGER DEFAULT 1,
            trigger TEXT NOT NULL,
            content_types TEXT,
            keywords TEXT,
            script TEXT NOT NULL,
            description TEXT,
            sort_order INTEGER DEFAULT 0,
            plugin_id TEXT,
            plugin_version TEXT,
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
            updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
        );
        CREATE INDEX IF NOT EXISTS idx_script_trigger ON user_scripts(trigger);
        CREATE INDEX IF NOT EXISTS idx_script_enabled ON user_scripts(enabled);
        CREATE INDEX IF NOT EXISTS idx_script_sort_order ON user_scripts(sort_order);
        """)
        if !columnExists(table: "user_scripts", column: "plugin_id") {
            _ = exec("ALTER TABLE user_scripts ADD COLUMN plugin_id TEXT")
        }
        if !columnExists(table: "user_scripts", column: "plugin_version") {
            _ = exec("ALTER TABLE user_scripts ADD COLUMN plugin_version TEXT")
        }
        _ = exec("CREATE INDEX IF NOT EXISTS idx_script_plugin_id ON user_scripts(plugin_id)")
    }

    private func initDefaultSettings() {
        let count = queryInt("SELECT COUNT(*) FROM app_settings WHERE key = 'app_settings'")
        if count > 0 { return }
        let defaultJSON = "{\"autoClean\":true,\"retentionDays\":30,\"pageSize\":50,\"password\":\"\",\"hotkey\":\"Command+Option+c\",\"doubleClickPaste\":true}"
        _ = saveSetting("app_settings", value: defaultJSON)
    }

    private func initDefaultTextRecordIfNeeded() {
        let count = queryInt("SELECT COUNT(*) FROM clipboard_items")
        if count > 0 { return }
        let defaultText = "剪存：Command+Option+c 唤之即来 (所有数据只存本地,隐私安全有保障)"
        let now = Date()
        var item = ClipboardItem(
            id: "\(Int64(now.timeIntervalSince1970 * 1_000_000_000))",
            content: defaultText,
            contentType: "Text",
            contentHash: ClipboardContentHelper.sha256Hex(defaultText),
            imageData: nil,
            filePaths: "",
            fileInfo: "",
            timestamp: now,
            source: "系统初始化",
            charCount: defaultText.count,
            wordCount: ClipboardContentHelper.countWords(defaultText),
            isFavorite: 0,
            ocrText: ""
        )
        item.contentHash = ClipboardContentHelper.contentHash(for: item)
        _ = saveClipboardItem(item)
    }

    // MARK: - Clipboard items

    private func bindText(_ stmt: OpaquePointer, _ idx: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, idx, value, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func columnText(_ stmt: OpaquePointer, _ idx: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: ptr)
    }

    private func readItem(_ stmt: OpaquePointer, includesImage: Bool) -> ClipboardItem {
        let imageData: Data?
        if includesImage {
            let count = Int(sqlite3_column_bytes(stmt, 4))
            if sqlite3_column_type(stmt, 4) != SQLITE_NULL, count > 0, let bytes = sqlite3_column_blob(stmt, 4) {
                imageData = Data(bytes: bytes, count: count)
            } else {
                imageData = nil
            }
        } else {
            imageData = nil
        }
        let tsRaw = columnText(stmt, 7)
        return ClipboardItem(
            id: columnText(stmt, 0),
            content: columnText(stmt, 1),
            contentType: columnText(stmt, 2),
            contentHash: columnText(stmt, 3),
            imageData: imageData,
            filePaths: columnText(stmt, 5),
            fileInfo: columnText(stmt, 6),
            timestamp: ClipDate.parse(tsRaw),
            source: columnText(stmt, 8),
            charCount: Int(sqlite3_column_int64(stmt, 9)),
            wordCount: Int(sqlite3_column_int64(stmt, 10)),
            isFavorite: Int(sqlite3_column_int64(stmt, 11)),
            ocrText: columnText(stmt, 12)
        )
    }

    private let itemSelectColumns = "id, content, content_type, COALESCE(content_hash, ''), image_data, COALESCE(file_paths, ''), COALESCE(file_info, ''), timestamp, COALESCE(source, ''), COALESCE(char_count, 0), COALESCE(word_count, 0), COALESCE(is_favorite, 0), COALESCE(ocr_text, '')"

    @discardableResult
    func saveClipboardItem(_ item: ClipboardItem) -> SaveClipboardResult {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return SaveClipboardResult(id: item.id, inserted: false) }

        if !item.contentHash.isEmpty {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT id FROM clipboard_items WHERE content_hash = ? AND content_type = ? LIMIT 1", -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, item.contentHash)
                bindText(stmt, 2, item.contentType)
                if sqlite3_step(stmt) == SQLITE_ROW {
                    let existingID = columnText(stmt, 0)
                    var upd: OpaquePointer?
                    if sqlite3_prepare_v2(db, "UPDATE clipboard_items SET timestamp = ?, source = ? WHERE id = ?", -1, &upd, nil) == SQLITE_OK, let upd {
                        defer { sqlite3_finalize(upd) }
                        bindText(upd, 1, ClipDate.dbString(from: item.timestamp))
                        bindText(upd, 2, item.source)
                        bindText(upd, 3, existingID)
                        sqlite3_step(upd)
                    }
                    return SaveClipboardResult(id: existingID, inserted: false)
                }
            }
        }

        let sql = "INSERT INTO clipboard_items (id, content, content_type, content_hash, image_data, file_paths, file_info, timestamp, source, char_count, word_count, ocr_text) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            NSLog("ClipSave: insert prepare failed: \(String(cString: sqlite3_errmsg(db)))")
            return SaveClipboardResult(id: item.id, inserted: false)
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, item.id)
        bindText(stmt, 2, item.content)
        bindText(stmt, 3, item.contentType)
        bindText(stmt, 4, item.contentHash)
        if let image = item.imageData {
            _ = image.withUnsafeBytes { raw in
                sqlite3_bind_blob(stmt, 5, raw.baseAddress, Int32(image.count), SQLITE_TRANSIENT)
            }
        } else {
            sqlite3_bind_null(stmt, 5)
        }
        bindText(stmt, 6, item.filePaths)
        bindText(stmt, 7, item.fileInfo)
        bindText(stmt, 8, ClipDate.dbString(from: item.timestamp))
        bindText(stmt, 9, item.source)
        sqlite3_bind_int64(stmt, 10, Int64(item.charCount))
        sqlite3_bind_int64(stmt, 11, Int64(item.wordCount))
        bindText(stmt, 12, item.ocrText)
        if sqlite3_step(stmt) != SQLITE_DONE {
            NSLog("ClipSave: insert failed: \(String(cString: sqlite3_errmsg(db)))")
            return SaveClipboardResult(id: item.id, inserted: false)
        }
        return SaveClipboardResult(id: item.id, inserted: true)
    }

    func clipboardItem(id: String) -> ClipboardItem? {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return nil }
        let sql = "SELECT \(itemSelectColumns) FROM clipboard_items WHERE id = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readItem(stmt, includesImage: true)
    }

    func imageData(id: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT image_data FROM clipboard_items WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_ROW, sqlite3_column_type(stmt, 0) != SQLITE_NULL else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, 0))
        guard count > 0, let bytes = sqlite3_column_blob(stmt, 0) else { return nil }
        return Data(bytes: bytes, count: count)
    }

    func searchClipboardItems(isFavorite: Bool, keyword: String, filterType: String, limit: Int) -> [ClipboardItem] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var whereClauses: [String] = []
        var args: [String] = []
        if isFavorite { whereClauses.append("COALESCE(is_favorite, 0) = 1") }
        if !filterType.isEmpty {
            whereClauses.append("content_type = ?")
            args.append(filterType)
        }
        if !keyword.isEmpty {
            whereClauses.append("(content LIKE ? COLLATE NOCASE OR ocr_text LIKE ? COLLATE NOCASE)")
            let pattern = "%\(keyword)%"
            args.append(pattern)
            args.append(pattern)
        }
        let whereSQL = whereClauses.isEmpty ? "" : "WHERE " + whereClauses.joined(separator: " AND ")
        let sql = "SELECT \(itemSelectColumns) FROM clipboard_items \(whereSQL) ORDER BY timestamp DESC LIMIT ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        for (i, arg) in args.enumerated() { bindText(stmt, Int32(i + 1), arg) }
        sqlite3_bind_int64(stmt, Int32(args.count + 1), Int64(limit))
        var items: [ClipboardItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            items.append(readItem(stmt, includesImage: false))
        }
        return items
    }

    func clipboardItems(limit: Int) -> [ClipboardItem] {
        searchClipboardItems(isFavorite: false, keyword: "", filterType: "", limit: limit)
    }

    func deleteClipboardItem(id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM clipboard_items WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        sqlite3_step(stmt)
        return sqlite3_changes(db) > 0
    }

    func clearItemsOlderThan(days: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        let cutoff = ClipDate.cutoffString(for: Date().addingTimeInterval(-Double(days) * 86400))
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM clipboard_items WHERE COALESCE(is_favorite, 0) != 1 AND timestamp < ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, cutoff)
        sqlite3_step(stmt)
    }

    func clearAllItems() {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { return }
        _ = exec("DELETE FROM clipboard_items WHERE COALESCE(is_favorite, 0) != 1")
    }

    func updateOCRText(id: String, text: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE clipboard_items SET ocr_text = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, text)
        bindText(stmt, 2, id)
        sqlite3_step(stmt)
    }

    func existingOCRText(contentHash: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let db, !contentHash.isEmpty else { return "" }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(ocr_text, '') FROM clipboard_items WHERE content_hash = ? AND content_type = 'Image' AND ocr_text IS NOT NULL AND ocr_text != '' LIMIT 1", -1, &stmt, nil) == SQLITE_OK, let stmt else { return "" }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, contentHash)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return columnText(stmt, 0)
        }
        return ""
    }

    func toggleFavorite(id: String) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(is_favorite, 0) FROM clipboard_items WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let current = Int(sqlite3_column_int64(stmt, 0))
        let newVal = current == 1 ? 0 : 1
        var upd: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE clipboard_items SET is_favorite = ? WHERE id = ?", -1, &upd, nil) == SQLITE_OK, let upd else { return nil }
        defer { sqlite3_finalize(upd) }
        sqlite3_bind_int64(upd, 1, Int64(newVal))
        bindText(upd, 2, id)
        sqlite3_step(upd)
        return newVal
    }

    func statistics() -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        var stats: [String: Any] = [:]
        stats["total_count"] = queryInt("SELECT COUNT(*) FROM clipboard_items")
        let today = ClipDate.cutoffString(for: Date()).prefix(10)
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM clipboard_items WHERE DATE(timestamp) = ?", -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, String(today))
            if sqlite3_step(stmt) == SQLITE_ROW { stats["today_count"] = Int(sqlite3_column_int64(stmt, 0)) }
        }
        var typeStats: [String: Int] = [:]
        var tstmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT content_type, COUNT(*) FROM clipboard_items GROUP BY content_type", -1, &tstmt, nil) == SQLITE_OK, let tstmt {
            defer { sqlite3_finalize(tstmt) }
            while sqlite3_step(tstmt) == SQLITE_ROW {
                typeStats[columnText(tstmt, 0)] = Int(sqlite3_column_int64(tstmt, 1))
            }
        }
        stats["type_stats"] = typeStats
        return stats
    }

    // MARK: - Settings

    @discardableResult
    func saveSetting(_ key: String, value: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return false }
        let sql = "INSERT INTO app_settings (key, value, updated_at) VALUES (?, ?, datetime('now')) ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = datetime('now')"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        bindText(stmt, 2, value)
        return sqlite3_step(stmt) == SQLITE_DONE
    }

    func setting(_ key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM app_settings WHERE key = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        if sqlite3_step(stmt) == SQLITE_ROW { return columnText(stmt, 0) }
        return nil
    }

    // MARK: - Scripts

    private func readScript(_ stmt: OpaquePointer) -> UserScript {
        let contentTypesJSON = columnText(stmt, 4)
        let keywordsJSON = columnText(stmt, 5)
        let contentTypes = (try? JSONDecoder().decode([String].self, from: Data(contentTypesJSON.utf8))) ?? []
        let keywords = (try? JSONDecoder().decode([String].self, from: Data(keywordsJSON.utf8))) ?? []
        return UserScript(
            id: columnText(stmt, 0),
            name: columnText(stmt, 1),
            enabled: sqlite3_column_int64(stmt, 2) != 0,
            trigger: columnText(stmt, 3),
            contentTypes: contentTypes,
            keywords: keywords,
            script: columnText(stmt, 6),
            description: columnText(stmt, 7),
            sortOrder: Int(sqlite3_column_int64(stmt, 8)),
            pluginID: columnText(stmt, 9),
            pluginVersion: columnText(stmt, 10),
            createdAt: ClipDate.parse(columnText(stmt, 11)),
            updatedAt: ClipDate.parse(columnText(stmt, 12))
        )
    }

    private let scriptSelectColumns = "id, name, COALESCE(enabled, 1), trigger, COALESCE(content_types, '[]'), COALESCE(keywords, '[]'), script, COALESCE(description, ''), COALESCE(sort_order, 0), COALESCE(plugin_id, ''), COALESCE(plugin_version, ''), COALESCE(created_at, ''), COALESCE(updated_at, '')"

    func allScripts() -> [UserScript] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        let sql = "SELECT \(scriptSelectColumns) FROM user_scripts ORDER BY sort_order ASC, created_at ASC"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var result: [UserScript] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(readScript(stmt))
        }
        return result
    }

    func enabledScripts(trigger: String) -> [UserScript] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        let sql = "SELECT \(scriptSelectColumns) FROM user_scripts WHERE enabled = 1 AND trigger = ? ORDER BY sort_order ASC, created_at ASC"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, trigger)
        var result: [UserScript] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(readScript(stmt))
        }
        return result
    }

    func script(id: String) -> UserScript? {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return nil }
        let sql = "SELECT \(scriptSelectColumns) FROM user_scripts WHERE id = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        if sqlite3_step(stmt) == SQLITE_ROW { return readScript(stmt) }
        return nil
    }

    func scripts(ids: [String]) -> [UserScript] {
        lock.lock()
        defer { lock.unlock() }
        guard let db, !ids.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let sql = "SELECT \(scriptSelectColumns) FROM user_scripts WHERE id IN (\(placeholders))"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        for (i, id) in ids.enumerated() { bindText(stmt, Int32(i + 1), id) }
        var result: [UserScript] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(readScript(stmt))
        }
        return result
    }

    @discardableResult
    func saveScript(_ input: UserScript) -> UserScript {
        lock.lock()
        defer { lock.unlock() }
        var script = input
        if script.id.isEmpty {
            script.id = "\(Int64(Date().timeIntervalSince1970 * 1_000_000_000))"
            if script.sortOrder == 0 {
                let maxOrder = queryInt("SELECT COALESCE(MAX(sort_order), 0) FROM user_scripts")
                script.sortOrder = maxOrder + 1
            }
        }
        guard let db else { return script }
        let contentTypesJSON = (try? JSONEncoder().encode(script.contentTypes)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let keywordsJSON = (try? JSONEncoder().encode(script.keywords)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let sql = """
        INSERT INTO user_scripts (id, name, enabled, trigger, content_types, keywords, script, description, sort_order, plugin_id, plugin_version, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, datetime('now'))
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            enabled = excluded.enabled,
            trigger = excluded.trigger,
            content_types = excluded.content_types,
            keywords = excluded.keywords,
            script = excluded.script,
            description = excluded.description,
            sort_order = excluded.sort_order,
            plugin_id = excluded.plugin_id,
            plugin_version = excluded.plugin_version,
            updated_at = datetime('now')
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return script }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, script.id)
        bindText(stmt, 2, script.name)
        sqlite3_bind_int64(stmt, 3, script.enabled ? 1 : 0)
        bindText(stmt, 4, script.trigger)
        bindText(stmt, 5, contentTypesJSON)
        bindText(stmt, 6, keywordsJSON)
        bindText(stmt, 7, script.script)
        bindText(stmt, 8, script.description)
        sqlite3_bind_int64(stmt, 9, Int64(script.sortOrder))
        bindText(stmt, 10, script.pluginID)
        bindText(stmt, 11, script.pluginVersion)
        sqlite3_step(stmt)
        return script
    }

    @discardableResult
    func deleteScript(id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM user_scripts WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        sqlite3_step(stmt)
        return sqlite3_changes(db) > 0
    }

    func updateScriptOrder(id: String, order: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE user_scripts SET sort_order = ?, updated_at = datetime('now') WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(order))
        bindText(stmt, 2, id)
        sqlite3_step(stmt)
    }
}
