import Foundation

/// harness.sqlite DDL (Doc12 s4, s5.3, s6.1). `Harness/harness.sqlite` in Application Support, WAL, synchronous=FULL.
enum HarnessSchema {
    static let version = 1
    static let ddl = """
    CREATE TABLE IF NOT EXISTS h_meta(k TEXT PRIMARY KEY, v TEXT);
    CREATE TABLE IF NOT EXISTS h_session(
      id TEXT PRIMARY KEY, created_at REAL NOT NULL, header TEXT NOT NULL,
      leaf_id TEXT, model TEXT NOT NULL, thinking TEXT NOT NULL, trust INTEGER NOT NULL DEFAULT 1);
    CREATE TABLE IF NOT EXISTS h_entry(
      session_id TEXT NOT NULL, seq INTEGER NOT NULL, id TEXT NOT NULL, parent_id TEXT,
      type TEXT NOT NULL, ts REAL NOT NULL, body TEXT NOT NULL,
      wire TEXT, wire_ver INTEGER,
      PRIMARY KEY(session_id, seq), UNIQUE(session_id, id));
    CREATE INDEX IF NOT EXISTS h_entry_parent ON h_entry(session_id, parent_id);
    CREATE TABLE IF NOT EXISTS h_run(
      id TEXT PRIMARY KEY, session_id TEXT NOT NULL, request_id TEXT UNIQUE,
      origin TEXT NOT NULL, state TEXT NOT NULL, phase TEXT NOT NULL,
      attempt INTEGER NOT NULL DEFAULT 0, restarts INTEGER NOT NULL DEFAULT 0, quiesced INTEGER NOT NULL DEFAULT 0,
      trust_cap INTEGER NOT NULL, started_at REAL NOT NULL, updated_at REAL NOT NULL,
      tainted INTEGER NOT NULL DEFAULT 0, outcome TEXT, goal TEXT NOT NULL DEFAULT '', failure TEXT);
    CREATE TABLE IF NOT EXISTS h_tool_call(
      run_id TEXT NOT NULL, tool_call_id TEXT NOT NULL, name TEXT NOT NULL, args TEXT NOT NULL,
      replay TEXT NOT NULL, idem_key TEXT NOT NULL, phase TEXT NOT NULL,
      checkpoint TEXT, result_entry_id TEXT, restarts INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY(run_id, tool_call_id));
    CREATE TABLE IF NOT EXISTS h_signal(key TEXT PRIMARY KEY, kind TEXT NOT NULL, value TEXT, delivered_at REAL, expires_at REAL);
    CREATE TABLE IF NOT EXISTS h_wake(id TEXT PRIMARY KEY, run_id TEXT, at REAL NOT NULL, reason TEXT NOT NULL, armed INTEGER NOT NULL DEFAULT 0, fired_at REAL);
    CREATE TABLE IF NOT EXISTS h_queue(
      id TEXT PRIMARY KEY, session_id TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN('steer','followUp')),
      seq INTEGER NOT NULL, message TEXT NOT NULL, request_id TEXT UNIQUE, enqueued_at REAL NOT NULL, delivered_entry_id TEXT);
    CREATE TABLE IF NOT EXISTS h_control(run_id TEXT PRIMARY KEY, paused INTEGER NOT NULL DEFAULT 0, paused_at REAL, resumed_at REAL, turns INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE IF NOT EXISTS h_redaction(session_id TEXT NOT NULL, placeholder TEXT NOT NULL, kind TEXT NOT NULL, original TEXT NOT NULL,
      PRIMARY KEY(session_id, placeholder));
    """
}

/// The shared database of the kernel: one connection, schema created on open.
public final class HarnessDatabase: @unchecked Sendable {
    public let db: SQLiteDB
    public init(url: URL?) throws {
        if let url { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        db = try SQLiteDB(url: url)
        try db.exec(HarnessSchema.ddl)
        try db.run("INSERT OR IGNORE INTO h_meta(k, v) VALUES('schema', ?)", [.text(String(HarnessSchema.version))])
    }
}
