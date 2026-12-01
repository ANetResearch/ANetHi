import Foundation
import SQLite3

/// 手机本机的长期记忆库：SQLite（WAL）+ FTS5 全文索引 + 文件目录。
/// 只由主 App 单写；扩展不直接打开它，只往 Spool 写文件（避免挂起时持有文件锁被系统杀掉）。
public final class Vault: @unchecked Sendable {
    public let directory: URL
    public var filesDirectory: URL { directory.appendingPathComponent("files", isDirectory: true) }

    private var db: OpaquePointer?
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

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
        try exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON;")
        try migrate()
    }

    deinit { sqlite3_close(db) }

    // MARK: schema

    private func migrate() throws {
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
    }

    // MARK: write

    public func upsert(_ item: MemoryItem) throws {
        let json = String(decoding: try encoder.encode(item), as: UTF8.self)
        try withLock {
            try run("INSERT OR REPLACE INTO memories(id, captured_at, kind, json) VALUES(?,?,?,?)",
                    [.text(item.id), .real(item.capturedAt.timeIntervalSince1970), .text(item.kind.rawValue), .text(json)])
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
            try query("SELECT json FROM memories WHERE captured_at < ? ORDER BY captured_at DESC LIMIT ?",
                      [.real((before ?? .distantFuture).timeIntervalSince1970), .int(Int64(limit))])
        }
    }

    /// 全文检索。trigram 分词对中文友好（≥3 字符的片段）；更短的词退化为 LIKE。
    public func search(_ text: String, limit: Int = 30) throws -> [MemoryItem] {
        let terms = text.split(whereSeparator: { $0.isWhitespace || "，。？！,.?!".contains($0) }).map(String.init).filter { !$0.isEmpty }
        guard !terms.isEmpty else { return [] }
        return try withLock {
            if terms.allSatisfy({ $0.count >= 3 }) {
                let match = terms.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " OR ")
                return try query("""
                    SELECT m.json FROM memories_fts f JOIN memories m ON m.id = f.id
                    WHERE memories_fts MATCH ? ORDER BY bm25(memories_fts), m.captured_at DESC LIMIT ?
                    """, [.text(match), .int(Int64(limit))])
            }
            var sql = "SELECT m.json FROM memories_fts f JOIN memories m ON m.id = f.id WHERE "
            var args: [SQLValue] = []
            sql += terms.map { _ in "(f.title LIKE ? OR f.user_text LIKE ? OR f.content_text LIKE ? OR f.url LIKE ?)" }.joined(separator: " OR ")
            for t in terms { for _ in 0..<4 { args.append(.text("%\(t)%")) } }
            sql += " ORDER BY m.captured_at DESC LIMIT ?"
            args.append(.int(Int64(limit)))
            return try query(sql, args)
        }
    }

    public func count() throws -> Int {
        try withLock {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, "SELECT count(*) FROM memories", -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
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

    enum SQLValue { case text(String), int(Int64), real(Double) }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f
    }()

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    private func err() -> VaultError { .sqlite(String(cString: sqlite3_errmsg(db))) }

    private func exec(_ sql: String) throws {
        var msg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &msg) != SQLITE_OK {
            let m = msg.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(msg)
            throw VaultError.sqlite(m)
        }
    }

    private func bind(_ stmt: OpaquePointer?, _ args: [SQLValue]) throws {
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case .text(let s): sqlite3_bind_text(stmt, idx, s, -1, Self.transient)
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .real(let v): sqlite3_bind_double(stmt, idx, v)
            }
        }
    }

    private func run(_ sql: String, _ args: [SQLValue]) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw err() }
        try bind(stmt, args)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw err() }
    }

    private func query(_ sql: String, _ args: [SQLValue]) throws -> [MemoryItem] {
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
