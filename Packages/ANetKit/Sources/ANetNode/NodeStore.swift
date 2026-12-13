import Foundation
import SQLite3
import ANetWire

/// One SQLite value.
enum V: Equatable, ExpressibleByIntegerLiteral, ExpressibleByStringLiteral, ExpressibleByNilLiteral {
    case null, int(Int64), text(String), blob([UInt8])
    init(integerLiteral value: Int64) { self = .int(value) }
    init(stringLiteral value: String) { self = .text(value) }
    init(nilLiteral: ()) { self = .null }
    static func u(_ x: UInt64) -> V { .int(Int64(clamping: x)) }
    static func opt(_ s: String?) -> V { s.map { .text($0) } ?? .null }
    static func opt(_ b: [UInt8]?) -> V { b.map { .blob($0) } ?? .null }
    static func opt(_ u: UInt64?) -> V { u.map { .int(Int64(clamping: $0)) } ?? .null }
}

struct Row {
    let cols: [V]
    func int(_ i: Int) -> Int64 { if case .int(let v) = cols[i] { return v }; return 0 }
    func uint(_ i: Int) -> UInt64 { UInt64(max(0, int(i))) }
    func text(_ i: Int) -> String { if case .text(let v) = cols[i] { return v }; return "" }
    func blob(_ i: Int) -> [UInt8] { if case .blob(let v) = cols[i] { return v }; return [] }
    func optInt(_ i: Int) -> Int64? { if case .int(let v) = cols[i] { return v }; return nil }
    func optUInt(_ i: Int) -> UInt64? { optInt(i).map { UInt64(max(0, $0)) } }
    func optText(_ i: Int) -> String? { if case .text(let v) = cols[i] { return v }; return nil }
    func optBlob(_ i: Int) -> [UInt8]? { if case .blob(let v) = cols[i] { return v }; return nil }
}

struct StoreError: Error, CustomStringConvertible { let message: String; var description: String { message } }

/// Thin SQLite3 wrapper. All calls are serialised by one recursive lock, so the hub client may persist a timestamp floor from its own
/// actor while the node actor is between statements. A transaction holds the lock for its whole body: never `await` inside one.
final class SQLiteDB: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    let path: String

    init(path: String) throws {
        self.path = path
        var h: OpaquePointer?
        let rc = sqlite3_open_v2(path, &h, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK, let h else {
            let msg = h.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            if let h { sqlite3_close(h) }
            throw StoreError(message: "sqlite open \(rc): \(msg)")
        }
        db = h
        sqlite3_busy_timeout(h, 5000)
    }

    deinit { if let db { sqlite3_close(db) } }

    private func fail(_ what: String) -> StoreError { StoreError(message: "\(what): \(db.map { String(cString: sqlite3_errmsg($0)) } ?? "closed")") }

    private func bind(_ st: OpaquePointer?, _ args: [V]) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32
            switch a {
            case .null: rc = sqlite3_bind_null(st, idx)
            case .int(let v): rc = sqlite3_bind_int64(st, idx, v)
            case .text(let s): rc = sqlite3_bind_text(st, idx, s, -1, transient)
            case .blob(let b): rc = b.withUnsafeBytes { sqlite3_bind_blob(st, idx, $0.baseAddress ?? UnsafeRawPointer(bitPattern: 1), Int32(b.count), transient) }
            }
            guard rc == SQLITE_OK else { throw fail("bind") }
        }
    }

    @discardableResult
    func exec(_ sql: String, _ args: [V] = []) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw fail("prepare \(sql.prefix(60))") }
        defer { sqlite3_finalize(st) }
        try bind(st, args)
        var rc = sqlite3_step(st)
        while rc == SQLITE_ROW { rc = sqlite3_step(st) }
        guard rc == SQLITE_DONE else { throw fail("step \(sql.prefix(60))") }
        return Int(sqlite3_changes(db))
    }

    func query(_ sql: String, _ args: [V] = []) throws -> [Row] {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw fail("prepare \(sql.prefix(60))") }
        defer { sqlite3_finalize(st) }
        try bind(st, args)
        var out: [Row] = []
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw fail("step \(sql.prefix(60))") }
            var cols: [V] = []
            for i in 0..<sqlite3_column_count(st) {
                switch sqlite3_column_type(st, i) {
                case SQLITE_INTEGER: cols.append(.int(sqlite3_column_int64(st, i)))
                case SQLITE_TEXT: cols.append(.text(String(cString: sqlite3_column_text(st, i))))
                case SQLITE_BLOB:
                    let n = Int(sqlite3_column_bytes(st, i))
                    if n == 0 { cols.append(.blob([])) } else if let p = sqlite3_column_blob(st, i) { cols.append(.blob(Array(UnsafeRawBufferPointer(start: p, count: n)))) } else { cols.append(.blob([])) }
                default: cols.append(.null)
                }
            }
            out.append(Row(cols: cols))
        }
        return out
    }

    func scalar(_ sql: String, _ args: [V] = []) throws -> Int64 { try query(sql, args).first?.int(0) ?? 0 }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE")
        do {
            let r = try body()
            try exec("COMMIT")
            return r
        } catch {
            _ = try? exec("ROLLBACK")
            throw error
        }
    }
}

/// `node.sqlite` (spec 1.5): protocol state, inbox, outbox. WAL, synchronous FULL, one writer (the node actor; the hub client writes only
/// the timestamp floor, through the lock above).
/// A stored KEL row that does not decode: corruption, not emptiness.
struct KELDecodeFailure: Error {}

final class NodeStore: @unchecked Sendable {
    let db: SQLiteDB
    static let schemaVersion = 3

    /// Opens (creating the file when `create` is true). Never deletes or recreates a schema in response to an error (spec 1.5a item 2).
    init(url: URL, create: Bool = true) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        db = try SQLiteDB(path: url.path)
        try db.exec("PRAGMA journal_mode=WAL")
        try db.exec("PRAGMA synchronous=FULL")
        try db.exec("PRAGMA foreign_keys=OFF")
        try migrate()
        Self.repairProtection(url)
    }

    /// The db, `-wal` and `-shm` files carry `completeUntilFirstUserAuthentication` (spec 1.5a item 3). Enforced on iOS only.
    static func repairProtection(_ url: URL) {
        #if os(iOS)
        for suffix in ["", "-wal", "-shm"] {
            let p = url.path + suffix
            guard FileManager.default.fileExists(atPath: p) else { continue }
            let cur = (try? FileManager.default.attributesOfItem(atPath: p))?[.protectionKey] as? FileProtectionType
            if cur != .completeUntilFirstUserAuthentication {
                try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: p)
            }
        }
        #endif
    }

    private func migrate() throws {
        let v = try db.scalar("PRAGMA user_version")
        if v >= Int64(Self.schemaVersion) { return }
        try db.transaction {
            if v < 1 { for ddl in Self.ddl { try db.exec(ddl) } }
            if v < 2 { for ddl in Self.ddl2 { try db.exec(ddl) } }
            if v < 3 { for ddl in Self.ddl3 { try db.exec(ddl) } }
            try db.exec("PRAGMA user_version=\(Self.schemaVersion)")
        }
    }

    /// Schema 2 (connectivity v2, K1): per peer, the learned-capability gate (section 4.2.3), the newest PeerCred (4.2.4, kept, unused
    /// until K2) and the home and standby hubs of the newest valid grant (key 3 and key 8, for failover sends, 3.3.4); per outbox row,
    /// the position of the failover round robin.
    static let ddl2: [String] = [
        """
        CREATE TABLE IF NOT EXISTS peer_grant(aid TEXT PRIMARY KEY, gate TEXT NOT NULL DEFAULT 'unknown', probe_confirmed_at INTEGER NOT NULL DEFAULT 0,
          no_since INTEGER NOT NULL DEFAULT 0, home TEXT, mbox TEXT, grant_ts INTEGER NOT NULL DEFAULT 0, peercred BLOB, peercred_ts INTEGER, peercred_exp INTEGER,
          updated_at INTEGER NOT NULL)
        """,
        "ALTER TABLE outbox ADD COLUMN home_rr INTEGER NOT NULL DEFAULT 0",
    ]

    /// Schema 3 (connectivity v2, K1 standby round): inbox rows fetched from a standby hub (3.3.6) keep their hub (`src`, its AID;
    /// "" is the home hub) and the id that hub gave them (`src_id`). Their `hub_id`, the local key every other table refers to, comes
    /// from a negative counter that never repeats, so that ids of different hubs never meet. One row per standby hub.
    static let ddl3: [String] = [
        "ALTER TABLE inbox ADD COLUMN src TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE inbox ADD COLUMN src_id INTEGER",
        "CREATE UNIQUE INDEX IF NOT EXISTS inbox_src ON inbox(src, src_id) WHERE src != ''",
        """
        CREATE TABLE IF NOT EXISTS standby(hub_aid TEXT PRIMARY KEY, api TEXT NOT NULL, chosen_at INTEGER NOT NULL, registered_at INTEGER NOT NULL DEFAULT 0,
          exp INTEGER NOT NULL DEFAULT 0, next_repost INTEGER NOT NULL DEFAULT 0, kel_seq INTEGER NOT NULL DEFAULT 0, keys_seq INTEGER NOT NULL DEFAULT 0,
          kel_pushed INTEGER NOT NULL DEFAULT 0, down_since INTEGER NOT NULL DEFAULT 0, last_error TEXT)
        """,
    ]

    static let ddl: [String] = [
        "CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, v BLOB)",
        "CREATE TABLE IF NOT EXISTS kel(seq INTEGER PRIMARY KEY, event BLOB NOT NULL, sig BLOB NOT NULL, id TEXT NOT NULL)",
        """
        CREATE TABLE IF NOT EXISTS peer(aid TEXT PRIMARY KEY, name TEXT NOT NULL, role TEXT NOT NULL, pairing TEXT NOT NULL, kel BLOB, keyset BLOB,
          keyset_seq INTEGER NOT NULL DEFAULT 0, added_at INTEGER NOT NULL, last_seen_at INTEGER, keys_checked_at INTEGER NOT NULL DEFAULT 0)
        """,
        """
        CREATE TABLE IF NOT EXISTS inbox(hub_id INTEGER PRIMARY KEY, envelope BLOB NOT NULL, accepted_at INTEGER NOT NULL, state TEXT NOT NULL,
          t_attempts INTEGER NOT NULL DEFAULT 0, outcome TEXT, ack_handle BLOB, dack BLOB)
        """,
        "CREATE TABLE IF NOT EXISTS replay(from_aid TEXT NOT NULL, mid BLOB NOT NULL, exp INTEGER NOT NULL, PRIMARY KEY(from_aid, mid))",
        """
        CREATE TABLE IF NOT EXISTS interaction(ix TEXT PRIMARY KEY, peer_aid TEXT NOT NULL, role TEXT NOT NULL, task_id TEXT, state TEXT NOT NULL,
          request_cid TEXT, nonce TEXT, rsalt BLOB, review_pub BLOB, task_doc BLOB, text TEXT, hub_id INTEGER, created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL, handed_at INTEGER, responded_kind TEXT, kind TEXT)
        """,
        "CREATE INDEX IF NOT EXISTS interaction_task ON interaction(task_id)",
        "CREATE TABLE IF NOT EXISTS message(ix TEXT NOT NULL, mid BLOB NOT NULL, dir TEXT NOT NULL, kind TEXT NOT NULL, body BLOB NOT NULL, ts INTEGER NOT NULL, PRIMARY KEY(ix, mid, dir))",
        """
        CREATE TABLE IF NOT EXISTS outbox(id INTEGER PRIMARY KEY AUTOINCREMENT, ix TEXT NOT NULL, to_aid TEXT NOT NULL, mid BLOB NOT NULL, kind TEXT NOT NULL,
          envelope BLOB NOT NULL, ack_key BLOB NOT NULL, handle BLOB, rid BLOB, state TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
          next_at INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, sealed_at INTEGER NOT NULL, reseals INTEGER NOT NULL DEFAULT 0, last_error TEXT,
          UNIQUE(ix, mid))
        """,
        "CREATE TABLE IF NOT EXISTS outbox_ver(id INTEGER PRIMARY KEY AUTOINCREMENT, outbox_id INTEGER NOT NULL, ack_key BLOB NOT NULL, rid BLOB, via_hub TEXT)",
        """
        CREATE TABLE IF NOT EXISTS held(ix TEXT PRIMARY KEY, from_aid TEXT NOT NULL, mid BLOB NOT NULL, ts INTEGER NOT NULL, exp INTEGER NOT NULL,
          key_state_seq INTEGER NOT NULL, body BLOB NOT NULL, kel BLOB NOT NULL, keys BLOB, ack_key BLOB NOT NULL, arrival INTEGER NOT NULL, created_at INTEGER NOT NULL)
        """,
    ]

    // MARK: kv

    func kvGet(_ k: String) -> [UInt8]? { (try? db.query("SELECT v FROM kv WHERE k=?", [.text(k)]))?.first?.optBlob(0) }
    func kvText(_ k: String) -> String? { kvGet(k).flatMap { String(bytes: $0, encoding: .utf8) } }
    func kvInt(_ k: String) -> UInt64? { kvText(k).flatMap { UInt64($0) } }
    func kvSet(_ k: String, _ v: [UInt8]) throws { try db.exec("INSERT INTO kv(k,v) VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v", [.text(k), .blob(v)]) }
    func kvSet(_ k: String, _ v: String) throws { try kvSet(k, Array(v.utf8)) }
    func kvSet(_ k: String, _ v: UInt64) throws { try kvSet(k, String(v)) }
    func kvDelete(_ k: String) throws { try db.exec("DELETE FROM kv WHERE k=?", [.text(k)]) }
    func kvDelete(prefix: String) throws { try db.exec("DELETE FROM kv WHERE k LIKE ?", [.text(prefix + "%")]) }

    // MARK: own KEL

    /// The own KEL. A query error and an undecodable row both throw: only a successful read that yields zero rows is an empty KEL (spec 1.5a item 4).
    func readKEL() throws -> [SignedEvent] {
        let rows = try db.query("SELECT event FROM kel ORDER BY seq")
        do { return try rows.flatMap { try KELCodec.unmarshal($0.blob(0)) } } catch { throw KELDecodeFailure() }
    }
    /// Convenience for callers that only look (signing, registration). Identity decisions use `readKEL`.
    func ownKEL() -> [SignedEvent] { (try? readKEL()) ?? [] }
    func appendKEL(_ e: SignedEvent) throws {
        try db.exec("INSERT OR REPLACE INTO kel(seq,event,sig,id) VALUES(?,?,?,?)", [.u(e.event.seq), .blob(try KELCodec.marshal([e])), .blob(e.sig), .text(e.eventID)])
    }

    // MARK: wipe (explicit identity reset only)

    func wipeAll() throws {
        try db.transaction {
            for t in ["kv", "kel", "peer", "inbox", "replay", "interaction", "message", "outbox", "outbox_ver", "held", "peer_grant", "standby"] { try db.exec("DELETE FROM \(t)") }
        }
    }
}
