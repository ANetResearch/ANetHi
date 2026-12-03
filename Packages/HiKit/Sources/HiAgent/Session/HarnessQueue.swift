import Foundation
import HiAgentCore

/// Persisted steer / follow-up queue (Doc12 s5.3). `drain` is ONE transaction: pick the oldest undelivered row(s) by mode, append the
/// message entry, set `delivered_entry_id`. A crash between enqueue and drain leaves the row undelivered; a crash cannot deliver twice.
public final class HarnessQueue: PendingQueue, @unchecked Sendable {
    public enum Kind: String, Sendable { case steer, followUp }
    private let store: SessionStore
    private let session: SessionHandle
    private let kind: Kind
    private var _mode: QueueMode
    private let lock = NSLock()
    private var db: SQLiteDB { store.database.db }

    public init(store: SessionStore, session: SessionHandle, kind: Kind, mode: QueueMode = .oneAtATime) {
        self.store = store; self.session = session; self.kind = kind; _mode = mode
    }
    public var mode: QueueMode { get async { lock.withLock { _mode } } }
    public func setMode(_ m: QueueMode) async { lock.withLock { _mode = m } }

    public func enqueue(_ message: AgentMessage) async { _ = try? enqueue(message, requestID: nil) }

    /// Idempotent when `requestID` is given (a second enqueue of the same id is ignored).
    @discardableResult
    public func enqueue(_ message: AgentMessage, requestID: String?) throws -> Bool {
        let body = String(decoding: try JSONEncoder().encode(message), as: UTF8.self)
        return try db.transaction {
            let seq = (try db.scalar("SELECT COALESCE(MAX(seq),0)+1 FROM h_queue WHERE session_id=?", [.text(session.id)])?.int) ?? 1
            let n = try db.run("INSERT OR IGNORE INTO h_queue(id, session_id, kind, seq, message, request_id, enqueued_at, delivered_entry_id) VALUES(?,?,?,?,?,?,?,NULL)",
                               [.text(UUID().uuidString.lowercased()), .text(session.id), .text(kind.rawValue), .int(seq), .text(body), .opt(requestID), .double(Date().timeIntervalSince1970)])
            return n > 0
        }
    }

    private func rows() throws -> [(id: String, message: AgentMessage)] {
        try db.query("SELECT id, message FROM h_queue WHERE session_id=? AND kind=? AND delivered_entry_id IS NULL ORDER BY seq", [.text(session.id), .text(kind.rawValue)]).compactMap { r in
            guard let id = r[0].text, let t = r[1].text, let m = try? JSONDecoder().decode(AgentMessage.self, from: Data(t.utf8)) else { return nil }
            return (id, m)
        }
    }

    public func peek() async -> [AgentMessage] {
        let all = ((try? rows()) ?? []).filter { !isInflight($0.id) }.map(\.message)
        return (await mode) == .all ? all : Array(all.prefix(1))
    }
    public func hasItems() async -> Bool { ((try? rows()) ?? []).contains { !isInflight($0.id) } }
    public func clear() async {
        _ = try? db.run("DELETE FROM h_queue WHERE session_id=? AND kind=? AND delivered_entry_id IS NULL", [.text(session.id), .text(kind.rawValue)])
        lock.withLock { inflight = [] }
    }

    private var inflight: [(id: String, message: AgentMessage)] = []
    private func isInflight(_ id: String) -> Bool { lock.withLock { inflight.contains { $0.id == id } } }

    /// Hands the messages to the loop. Rows stay undelivered until the journal listener appends the matching entry and calls
    /// `markDelivered` in the SAME transaction (Doc12 s5.3). A crash in between re-offers the row after restart; it can never deliver twice.
    public func drain() async -> [AgentMessage] {
        let m = await mode
        let all = ((try? rows()) ?? []).filter { !isInflight($0.id) }
        let picked = m == .all ? all : Array(all.prefix(1))
        lock.withLock { inflight += picked.map { ($0.id, $0.message) } }
        return picked.map(\.message)
    }

    /// The journal calls this when `message_end` fires for a message: returns the queue row it came from, if any.
    public func claim(_ message: AgentMessage) -> String? {
        lock.withLock {
            guard let i = inflight.firstIndex(where: { $0.message == message }) else { return nil }
            return inflight.remove(at: i).id
        }
    }

    /// Messages journaled and not yet appended to the transcript (what the owner queued and the model has not seen).
    public static func undelivered(_ db: SQLiteDB, session: String) -> Int {
        Int((try? db.scalar("SELECT COUNT(*) FROM h_queue WHERE session_id=? AND delivered_entry_id IS NULL", [.text(session)])?.int) ?? 0)
    }

    /// Run inside the append transaction (`SessionStore.append(also:)`).
    public static func markDelivered(_ db: SQLiteDB, rowID: String, entryID: String) throws {
        try db.run("UPDATE h_queue SET delivered_entry_id=? WHERE id=?", [.text(entryID), .text(rowID)])
    }
}
