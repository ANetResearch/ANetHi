import Foundation
import HiAgentCore

public enum DeliverResult: Sendable, Equatable { case delivered, duplicate, closed, notFound }
public enum SignalState: Sendable, Equatable { case value(JSONValue), expired }

/// Durable signals for parks (pi-durable README s"Signals", Doc12 s7.1). Results keep pi's vocabulary: `duplicate` means the first value won
/// (a double tap on Allow), `closed` means the deadline or the run is gone. Values are small (a decision and a scope).
/// An expired approval is a denial: nothing here ever turns time into consent.
public final class SignalStore: @unchecked Sendable {
    private let database: HarnessDatabase
    private var db: SQLiteDB { database.db }
    private let clock: @Sendable () -> Date

    public init(database: HarnessDatabase, clock: @escaping @Sendable () -> Date = { Date() }) { self.database = database; self.clock = clock }

    /// Creates the signal if missing. The deadline is memoized: a second registration does not move it (gates re-run on every wake).
    @discardableResult
    public func register(key: String, kind: String, expiresAt: Date?) throws -> Date? {
        try db.run("INSERT OR IGNORE INTO h_signal(key, kind, value, delivered_at, expires_at) VALUES(?,?,NULL,NULL,?)", [.text(key), .text(kind), .opt(expiresAt?.timeIntervalSince1970)])
        return try db.scalar("SELECT expires_at FROM h_signal WHERE key=?", [.text(key)])?.double.map { Date(timeIntervalSince1970: $0) }
    }

    public func deliver(key: String, kind: String, value: JSONValue) throws -> DeliverResult {
        try db.transaction {
            guard let row = try db.query("SELECT delivered_at, expires_at FROM h_signal WHERE key=?", [.text(key)]).first else { return .notFound }
            if !row[0].isNull { return .duplicate }
            if let exp = row[1].double, exp <= clock().timeIntervalSince1970 { return .closed }
            try db.run("UPDATE h_signal SET value=?, delivered_at=?, kind=? WHERE key=? AND delivered_at IS NULL",
                       [.text(value.canonicalString), .double(clock().timeIntervalSince1970), .text(kind), .text(key)])
            return .delivered
        }
    }

    /// nil while pending or unknown.
    public func read(key: String) throws -> SignalState? {
        guard let row = try db.query("SELECT value, delivered_at, expires_at FROM h_signal WHERE key=?", [.text(key)]).first else { return nil }
        if !row[1].isNull { return .value(row[0].text.flatMap(JSONValue.parse) ?? .null) }
        if let exp = row[2].double, exp <= clock().timeIntervalSince1970 { return .expired }
        return nil
    }

    public func isRegistered(_ key: String) throws -> Bool { try db.scalar("SELECT 1 FROM h_signal WHERE key=?", [.text(key)]) != nil }

    /// Closes every undelivered signal whose key is in `keys` (run ended, aborted, trust lowered): later deliveries answer `closed`.
    public func close(keys: [String]) throws {
        for k in keys { try db.run("UPDATE h_signal SET expires_at=0 WHERE key=? AND delivered_at IS NULL", [.text(k)]) }
    }
}

public struct WakeRow: Sendable, Equatable { public var id: String; public var runID: String?; public var at: Date; public var reason: String; public var armed: Bool }

/// `h_wake` rows and the derived `(active, at)` pair the host arms alarms from (Doc12 s7.3). Early wakes are harmless; a missed one strands work.
public final class WakeScheduler: @unchecked Sendable {
    private let database: HarnessDatabase
    private var db: SQLiteDB { database.db }
    private let clock: @Sendable () -> Date
    public init(database: HarnessDatabase, clock: @escaping @Sendable () -> Date = { Date() }) { self.database = database; self.clock = clock }

    public func schedule(id: String, runID: String?, at: Date, reason: String) throws {
        try db.run("INSERT OR IGNORE INTO h_wake(id, run_id, at, reason, armed, fired_at) VALUES(?,?,?,?,0,NULL)", [.text(id), .opt(runID), .double(at.timeIntervalSince1970), .text(reason)])
    }
    public func pending() throws -> [WakeRow] {
        try db.query("SELECT id, run_id, at, reason, armed FROM h_wake WHERE fired_at IS NULL ORDER BY at").map {
            WakeRow(id: $0[0].text ?? "", runID: $0[1].text, at: Date(timeIntervalSince1970: $0[2].double ?? 0), reason: $0[3].text ?? "", armed: ($0[4].int ?? 0) != 0)
        }
    }
    public func due(now: Date? = nil) throws -> [WakeRow] { let n = now ?? clock(); return try pending().filter { $0.at <= n } }
    public func markFired(_ id: String) throws { try db.run("UPDATE h_wake SET fired_at=? WHERE id=?", [.double(clock().timeIntervalSince1970), .text(id)]) }
    public func markArmed(_ id: String) throws { try db.run("UPDATE h_wake SET armed=1 WHERE id=?", [.text(id)]) }
    public func cancel(runID: String) throws { try db.run("UPDATE h_wake SET fired_at=? WHERE run_id=? AND fired_at IS NULL", [.double(clock().timeIntervalSince1970), .text(runID)]) }
    public var next: Date? { (try? pending().first?.at) ?? nil }
}
