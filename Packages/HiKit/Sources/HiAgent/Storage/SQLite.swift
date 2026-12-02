import Foundation
import SQLite3

/// Minimal SQLite wrapper for harness.sqlite. One connection, serialized by a recursive lock so that the session store, journal
/// and signal store can share transactions (Doc12 s6.2: the toolResult entry and `settle` commit together).
public enum SQLValue: Sendable, Equatable {
    case null, int(Int64), double(Double), text(String), blob(Data)
    public var int: Int64? { if case .int(let i) = self { i } else { nil } }
    public var text: String? { if case .text(let s) = self { s } else { nil } }
    public var double: Double? { switch self { case .double(let d): d; case .int(let i): Double(i); default: nil } }
    public var isNull: Bool { if case .null = self { true } else { false } }
}

public struct SQLiteError: Error, CustomStringConvertible, Sendable {
    public var code: Int32; public var message: String; public var sql: String
    public var description: String { "sqlite \(code): \(message) [\(sql.prefix(80))]" }
}

public final class SQLiteDB: @unchecked Sendable {
    private var db: OpaquePointer?
    private var closed = false
    private let lock = NSRecursiveLock()
    private var depth = 0
    public let path: String

    /// `url == nil` opens a private in-memory database.
    public init(url: URL?, synchronousFull: Bool = true) throws {
        path = url?.path ?? ":memory:"
        var h: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &h, flags, nil) == SQLITE_OK, let h else {
            let m = h.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(h)
            throw SQLiteError(code: SQLITE_CANTOPEN, message: m, sql: "open")
        }
        db = h
        sqlite3_busy_timeout(h, 5000)
        try exec("PRAGMA journal_mode=WAL")
        try exec("PRAGMA synchronous=\(synchronousFull ? "FULL" : "NORMAL")")
        try exec("PRAGMA foreign_keys=ON")
    }

    deinit { if !closed { sqlite3_close(db) } }

    /// Simulates a process kill: the connection is closed without a checkpoint and every later call throws. Crash-injection tests use it.
    public func kill() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        sqlite3_close_v2(db)
        db = nil
    }
    public var isClosed: Bool { lock.withLock { closed } }
    private func checkOpen(_ sql: String) throws { if closed { throw SQLiteError(code: SQLITE_MISUSE, message: "database closed", sql: sql) } }

    public func exec(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        try checkOpen(sql)
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            let m = err.map { String(cString: $0) } ?? "error"
            sqlite3_free(err)
            throw SQLiteError(code: rc, message: m, sql: sql)
        }
    }

    @discardableResult
    public func run(_ sql: String, _ binds: [SQLValue] = []) throws -> Int {
        try withStmt(sql, binds) { stmt in
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw self.err(rc, sql) }
            return Int(sqlite3_changes(self.db))
        }
    }

    public func query(_ sql: String, _ binds: [SQLValue] = []) throws -> [[SQLValue]] {
        try withStmt(sql, binds) { stmt in
            var rows: [[SQLValue]] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else { throw self.err(rc, sql) }
                let n = sqlite3_column_count(stmt)
                var row: [SQLValue] = []
                for i in 0..<n {
                    switch sqlite3_column_type(stmt, i) {
                    case SQLITE_INTEGER: row.append(.int(sqlite3_column_int64(stmt, i)))
                    case SQLITE_FLOAT: row.append(.double(sqlite3_column_double(stmt, i)))
                    case SQLITE_TEXT: row.append(.text(String(cString: sqlite3_column_text(stmt, i))))
                    case SQLITE_BLOB:
                        let len = Int(sqlite3_column_bytes(stmt, i))
                        row.append(.blob(len == 0 ? Data() : Data(bytes: sqlite3_column_blob(stmt, i), count: len)))
                    default: row.append(.null)
                    }
                }
                rows.append(row)
            }
            return rows
        }
    }

    public func scalar(_ sql: String, _ binds: [SQLValue] = []) throws -> SQLValue? { try query(sql, binds).first?.first }
    public var lastInsertRowID: Int64 { lock.withLock { sqlite3_last_insert_rowid(db) } }

    /// Runs `body` in a transaction (nested calls use savepoints). A throw rolls back and rethrows.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        let name = "sp\(depth)"
        try checkOpen("BEGIN")
        try exec(depth == 0 ? "BEGIN IMMEDIATE" : "SAVEPOINT \(name)")
        depth += 1
        do {
            let r = try body()
            depth -= 1
            try exec(depth == 0 ? "COMMIT" : "RELEASE \(name)")
            return r
        } catch {
            depth -= 1
            try? exec(depth == 0 ? "ROLLBACK" : "ROLLBACK TO \(name); RELEASE \(name)")
            throw error
        }
    }

    private func err(_ rc: Int32, _ sql: String) -> SQLiteError { SQLiteError(code: rc, message: String(cString: sqlite3_errmsg(db)), sql: sql) }

    private func withStmt<T>(_ sql: String, _ binds: [SQLValue], _ body: (OpaquePointer) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        try checkOpen(sql)
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else { throw err(rc, sql) }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, v) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch v {
            case .null: sqlite3_bind_null(stmt, idx)
            case .int(let n): sqlite3_bind_int64(stmt, idx, n)
            case .double(let d): sqlite3_bind_double(stmt, idx, d)
            case .text(let s): sqlite3_bind_text(stmt, idx, s, -1, transient)
            case .blob(let d): _ = d.withUnsafeBytes { sqlite3_bind_blob(stmt, idx, $0.baseAddress, Int32(d.count), transient) }
            }
        }
        return try body(stmt)
    }
}

extension SQLValue {
    static func opt(_ s: String?) -> SQLValue { s.map { .text($0) } ?? .null }
    static func opt(_ d: Double?) -> SQLValue { d.map { .double($0) } ?? .null }
    static func opt(_ i: Int?) -> SQLValue { i.map { .int(Int64($0)) } ?? .null }
    static func bool(_ b: Bool) -> SQLValue { .int(b ? 1 : 0) }
}
