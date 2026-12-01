import Foundation
import SQLite3

/// 一行查询结果的读取器（只在 `select` 回调内使用）。
struct SQLRow {
    let stmt: OpaquePointer?
    func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
    func optText(_ i: Int32) -> String? { sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : text(i) }
    func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
    func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
    func optDouble(_ i: Int32) -> Double? { sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : double(i) }
    func date(_ i: Int32) -> Date { Date(timeIntervalSince1970: double(i)) }
    func optDate(_ i: Int32) -> Date? { optDouble(i).map { Date(timeIntervalSince1970: $0) } }
}

extension Vault {
    /// 通用查询（调用方需已持锁，或经 `read` 持锁）。
    func select<T>(_ sql: String, _ args: [SQLValue], _ map: (SQLRow) -> T?) throws -> [T] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw err() }
        try bind(stmt, args)
        var out: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { if let v = map(SQLRow(stmt: stmt)) { out.append(v) } }
            else if rc == SQLITE_DONE { break }
            else { throw err() }
        }
        return out
    }

    func read<T>(_ sql: String, _ args: [SQLValue] = [], _ map: (SQLRow) -> T?) throws -> [T] {
        try withLock { try select(sql, args, map) }
    }

    func write(_ sql: String, _ args: [SQLValue] = []) throws {
        try withLock { try run(sql, args) }
    }

    /// 在一个事务里执行多条写入（失败回滚）。`body` 内用 `run`，不要再取锁。
    func transaction(_ body: () throws -> Void) throws {
        try withLock {
            try exec("BEGIN IMMEDIATE")
            do { try body(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
        }
    }

    static func json<T: Encodable>(_ v: T) -> String {
        (try? String(decoding: JSONEncoder().encode(v), as: UTF8.self)) ?? "null"
    }
    static func unjson<T: Decodable>(_ s: String, as: T.Type = T.self) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(s.utf8))
    }
}
