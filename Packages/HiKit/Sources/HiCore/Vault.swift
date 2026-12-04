import Foundation
import SQLite3

/// 手机本机的长期记忆库：SQLite（WAL）+ FTS5 全文索引 + 文件目录。
/// 只由主 App 单写；扩展不直接打开它，只往 Spool 写文件（避免挂起时持有文件锁被系统杀掉）。
public final class Vault: @unchecked Sendable {
    public let directory: URL
    public var filesDirectory: URL { directory.appendingPathComponent("files", isDirectory: true) }

    var db: OpaquePointer?
    private let lock = NSLock()
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    public enum VaultError: Error, CustomStringConvertible {
        case sqlite(String)
        public var description: String { if case .sqlite(let m) = self { return m }; return "vault" }
    }

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("files"), withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("vault.sqlite").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw VaultError.sqlite("open failed: \(path)")
        }
        // busy_timeout: the cards painter (`CardPainterSession`) opens its own connection to this file and may write while the app does.
        try exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;")
        try migrate()
    }

    deinit { sqlite3_close(db) }

    // MARK: schema

    /// 当前 schema 版本。v1 = 迁移前的 memories/memories_fts/kv（user_version 0）；v2 = 便笺流（design ux-v2 §9.2）。
    public static let schemaVersion = 2

    private func migrate() throws {
        // v1：幂等建表（旧库已有则跳过；新库从这里开始）。
        try exec("""
        CREATE TABLE IF NOT EXISTS memories(
            id TEXT PRIMARY KEY,
            captured_at REAL NOT NULL,
            kind TEXT NOT NULL,
            json TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS memories_time ON memories(captured_at DESC);
        CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
            id UNINDEXED, title, user_text, content_text, url,
            tokenize = 'trigram'
        );
        CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, v TEXT NOT NULL);
        """)
        let current = try userVersion()
        if current < 2 { try migrateV2() }
        try exec(Self.cardsSchema)
    }

    /// Watercolor cards (doc 31 section 3.3): additive and idempotent, no `user_version` change. `turn_ids` is a JSON array (T3 only);
    /// `image_path` is relative to `filesDirectory`; `version` grows with every new picture; `source_run` = the task run that painted it.
    static let cardsSchema = """
    CREATE TABLE IF NOT EXISTS cards(
      id TEXT PRIMARY KEY, item_id TEXT NOT NULL, title TEXT NOT NULL, kind TEXT NOT NULL, palette TEXT NOT NULL,
      scene TEXT NOT NULL, lang TEXT NOT NULL, state TEXT NOT NULL, failure TEXT, image_path TEXT,
      version INTEGER NOT NULL DEFAULT 0, retries INTEGER NOT NULL DEFAULT 0, bytes INTEGER NOT NULL DEFAULT 0,
      turn_ids TEXT, source_run TEXT,
      created_at REAL NOT NULL, updated_at REAL NOT NULL, removed_at REAL);
    CREATE INDEX IF NOT EXISTS cards_created ON cards(created_at);
    CREATE INDEX IF NOT EXISTS cards_item ON cards(item_id);
    CREATE INDEX IF NOT EXISTS cards_run ON cards(source_run);
    """

    func userVersion() throws -> Int {
        try withLock { try select("PRAGMA user_version", []) { Int($0.int(0)) }.first ?? 0 }
    }

    /// v2：只加不改，v1 数据原样保留。整个迁移在一个事务里，失败回滚、user_version 不动。
    private func migrateV2() throws {
        try exec("BEGIN IMMEDIATE")
        do {
            let cols = try select("PRAGMA table_info(memories)", []) { $0.text(1) }
            if !cols.contains("deleted_at") { try exec("ALTER TABLE memories ADD COLUMN deleted_at REAL") }
            try exec("""
            CREATE INDEX IF NOT EXISTS memories_deleted ON memories(deleted_at) WHERE deleted_at IS NOT NULL;

            CREATE TABLE IF NOT EXISTS annotations(
                id TEXT PRIMARY KEY, memory_id TEXT, entry_ref TEXT NOT NULL,
                kind TEXT NOT NULL, text TEXT NOT NULL, original TEXT,
                state TEXT NOT NULL, created_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS annotations_ref ON annotations(entry_ref);

            CREATE TABLE IF NOT EXISTS asks(
                id TEXT PRIMARY KEY, question TEXT NOT NULL, range_from REAL, range_to REAL,
                answer TEXT NOT NULL DEFAULT '', citation_ids TEXT NOT NULL DEFAULT '[]',
                redacted_count INTEGER NOT NULL DEFAULT 0, used_count INTEGER NOT NULL DEFAULT 0,
                blocked_count INTEGER NOT NULL DEFAULT 0, model TEXT NOT NULL DEFAULT '',
                state TEXT NOT NULL, superseded_by TEXT, failure TEXT, deleted_at REAL, created_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS asks_time ON asks(created_at);

            CREATE TABLE IF NOT EXISTS tasks(
                id TEXT PRIMARY KEY, source_memory_id TEXT, title TEXT NOT NULL, agent TEXT,
                trust INTEGER NOT NULL DEFAULT 1, due_at REAL, state TEXT NOT NULL,
                steps TEXT NOT NULL DEFAULT '[]', result_memory_id TEXT, deleted_at REAL,
                created_at REAL NOT NULL, updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS tasks_time ON tasks(created_at);
            CREATE INDEX IF NOT EXISTS tasks_state ON tasks(state);

            CREATE TABLE IF NOT EXISTS approvals(
                id TEXT PRIMARY KEY, task_id TEXT NOT NULL, summary TEXT NOT NULL, risk INTEGER NOT NULL DEFAULT 1,
                kind TEXT NOT NULL DEFAULT 'normal', payload TEXT NOT NULL DEFAULT '{}', memory_refs TEXT NOT NULL DEFAULT '[]',
                state TEXT NOT NULL, scope TEXT NOT NULL DEFAULT 'once', decided_at REAL, expires_at REAL NOT NULL,
                created_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS approvals_state ON approvals(state);
            CREATE INDEX IF NOT EXISTS approvals_time ON approvals(created_at);

            CREATE TABLE IF NOT EXISTS setting_events(
                id TEXT PRIMARY KEY, key TEXT NOT NULL, from_value TEXT NOT NULL, to_value TEXT NOT NULL,
                created_at REAL NOT NULL, undone INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS setting_events_time ON setting_events(created_at);

            CREATE TABLE IF NOT EXISTS stream_marks(
                id TEXT PRIMARY KEY, kind TEXT NOT NULL, key TEXT NOT NULL, state TEXT NOT NULL,
                payload TEXT NOT NULL DEFAULT '', created_at REAL NOT NULL
            );
            CREATE UNIQUE INDEX IF NOT EXISTS stream_marks_key ON stream_marks(kind, key);

            CREATE TABLE IF NOT EXISTS pins(entry_ref TEXT PRIMARY KEY, pinned_at REAL NOT NULL);

            -- Ask 问答/任务/批注的全文索引（memories_fts 已覆盖正文/转写/OCR/链接）。ref 指向可跳转的条 id。
            CREATE VIRTUAL TABLE IF NOT EXISTS stream_fts USING fts5(
                ref UNINDEXED, owner UNINDEXED, text, tokenize = 'trigram'
            );
            PRAGMA user_version = 2;
            """)
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// 时间有序的前缀 ID：`ask_` `task_` `appr_` `set_` `mark_` `ann_`。
    public static func newID(_ prefix: String, date: Date = Date()) -> String {
        let ms = UInt64(date.timeIntervalSince1970 * 1000)
        let rand = UInt64.random(in: 0..<(1 << 40))
        return prefix + "_" + String(ms, radix: 36).leftPadded(to: 9) + String(rand, radix: 36).leftPadded(to: 8)
    }

    // MARK: write

    public func upsert(_ item: MemoryItem) throws {
        let json = String(decoding: try encoder.encode(item), as: UTF8.self)
        try withLock {
            try run("INSERT OR REPLACE INTO memories(id, captured_at, kind, json, deleted_at) VALUES(?,?,?,?,?)",
                    [.text(item.id), .real(item.capturedAt.timeIntervalSince1970), .text(item.kind.rawValue), .text(json),
                     item.deletedAt.map { .real($0.timeIntervalSince1970) } ?? .null])
            try run("DELETE FROM memories_fts WHERE id = ?", [.text(item.id)])
            try run("INSERT INTO memories_fts(id, title, user_text, content_text, url) VALUES(?,?,?,?,?)",
                    [.text(item.id), .text(item.title), .text(item.userText ?? ""), .text(item.contentText ?? ""), .text(item.url ?? "")])
        }
    }

    public func delete(id: String) throws {
        guard let item = try get(id: id) else { return }
        try withLock {
            try run("DELETE FROM memories WHERE id = ?", [.text(id)])
            try run("DELETE FROM memories_fts WHERE id = ?", [.text(id)])
        }
        for a in item.assets { try? FileManager.default.removeItem(at: filesDirectory.appendingPathComponent(a.path)) }
    }

    /// 把文件移入 Vault 文件目录，返回相对路径。
    public func importFile(_ src: URL, preferredName: String? = nil, move: Bool = true) throws -> (path: String, bytes: Int64) {
        let day = Self.dayFormatter.string(from: Date())
        let dir = filesDirectory.appendingPathComponent(day, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = (preferredName ?? src.lastPathComponent).replacingOccurrences(of: "/", with: "_")
        var dst = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: dst.path) {
            dst = dir.appendingPathComponent(UUID().uuidString.prefix(8) + "-" + name)
        }
        if move { try FileManager.default.moveItem(at: src, to: dst) } else { try FileManager.default.copyItem(at: src, to: dst) }
        let size = (try? FileManager.default.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.int64Value ?? 0
        return (day + "/" + dst.lastPathComponent, size)
    }

    public func url(for asset: MemoryItem.Asset) -> URL { filesDirectory.appendingPathComponent(asset.path) }

    // MARK: read

    public func get(id: String) throws -> MemoryItem? {
        try withLock { try query("SELECT json FROM memories WHERE id = ?", [.text(id)]).first }
    }

    public func recent(limit: Int = 200, before: Date? = nil) throws -> [MemoryItem] {
        try withLock {
            try query("SELECT json FROM memories WHERE captured_at < ? AND deleted_at IS NULL ORDER BY captured_at DESC LIMIT ?",
                      [.real((before ?? .distantFuture).timeIntervalSince1970), .int(Int64(limit))])
        }
    }

    /// 全文检索。trigram 分词对中文友好（≥3 字符的片段）；更短的词退化为 LIKE。
    public func search(_ text: String, limit: Int = 30, range: ClosedRange<Date>? = nil) throws -> [MemoryItem] {
        let rangeSQL = range == nil ? "" : " AND m.captured_at BETWEEN ? AND ?"
        let rangeArgs: [SQLValue] = range.map { [.real($0.lowerBound.timeIntervalSince1970), .real($0.upperBound.timeIntervalSince1970)] } ?? []
        let terms = text.split(whereSeparator: { $0.isWhitespace || "，。？！,.?!".contains($0) }).map(String.init).filter { !$0.isEmpty }
        guard !terms.isEmpty else { return [] }
        return try withLock {
            if terms.allSatisfy({ $0.count >= 3 }) {
                let match = terms.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " OR ")
                return try query("""
                    SELECT m.json FROM memories_fts f JOIN memories m ON m.id = f.id
                    WHERE memories_fts MATCH ? AND m.deleted_at IS NULL\(rangeSQL) ORDER BY bm25(memories_fts), m.captured_at DESC LIMIT ?
                    """, [.text(match)] + rangeArgs + [.int(Int64(limit))])
            }
            var sql = "SELECT m.json FROM memories_fts f JOIN memories m ON m.id = f.id WHERE m.deleted_at IS NULL\(rangeSQL) AND ("
            var args: [SQLValue] = rangeArgs
            sql += terms.map { _ in "(f.title LIKE ? OR f.user_text LIKE ? OR f.content_text LIKE ? OR f.url LIKE ?)" }.joined(separator: " OR ")
            for t in terms { for _ in 0..<4 { args.append(.text("%\(t)%")) } }
            sql += ") ORDER BY m.captured_at DESC LIMIT ?"
            args.append(.int(Int64(limit)))
            return try query(sql, args)
        }
    }

    public func count() throws -> Int {
        try withLock {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, "SELECT count(*) FROM memories WHERE deleted_at IS NULL", -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int64(stmt, 0))
        }
    }

    // MARK: kv（水位线等小状态）

    public func setValue(_ v: String, for k: String) throws {
        try withLock { try run("INSERT OR REPLACE INTO kv(k, v) VALUES(?,?)", [.text(k), .text(v)]) }
    }

    public func value(for k: String) throws -> String? {
        try withLock {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, "SELECT v FROM kv WHERE k = ?", -1, &stmt, nil) == SQLITE_OK else { throw err() }
            try bind(stmt, [.text(k)])
            guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
            return String(cString: c)
        }
    }

    // MARK: sqlite plumbing

    enum SQLValue { case text(String), int(Int64), real(Double), null }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f
    }()

    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    func err() -> VaultError { .sqlite(String(cString: sqlite3_errmsg(db))) }

    func exec(_ sql: String) throws {
        var msg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &msg) != SQLITE_OK {
            let m = msg.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(msg)
            throw VaultError.sqlite(m)
        }
    }

    func bind(_ stmt: OpaquePointer?, _ args: [SQLValue]) throws {
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case .text(let s): sqlite3_bind_text(stmt, idx, s, -1, Self.transient)
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .real(let v): sqlite3_bind_double(stmt, idx, v)
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }
    }

    func run(_ sql: String, _ args: [SQLValue]) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw err() }
        try bind(stmt, args)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw err() }
    }

    func query(_ sql: String, _ args: [SQLValue]) throws -> [MemoryItem] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw err() }
        try bind(stmt, args)
        var out: [MemoryItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let c = sqlite3_column_text(stmt, 0) else { continue }
            if let item = try? decoder.decode(MemoryItem.self, from: Data(String(cString: c).utf8)) { out.append(item) }
        }
        return out
    }
}
