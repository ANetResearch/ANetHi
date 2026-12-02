import Foundation
import HiAgentCore

public enum SessionStoreError: Error, Equatable { case notFound(String), badEntry(String), unsupported(String) }

/// SQLite-backed session tree (Doc12 s4). Entries are append-only; the leaf pointer moves on append and on branch.
/// Synchronous API over one shared connection (see `SQLiteDB`): callers get transactions that span session, journal and queue tables.
public final class SessionStore: @unchecked Sendable {
    public let database: HarnessDatabase
    private var db: SQLiteDB { database.db }
    private let idGen: @Sendable () -> String
    private let clock: @Sendable () -> Date

    public init(database: HarnessDatabase, clock: @escaping @Sendable () -> Date = { Date() },
                idGenerator: @escaping @Sendable () -> String = { String(UUID().uuidString.lowercased().prefix(8)) }) {
        self.database = database; self.clock = clock; idGen = idGenerator
    }

    // MARK: sessions

    @discardableResult
    public func createSession(id: String, model: String = "", thinking: ThinkingLevel = .off, trust: Int = 1, cwd: String = "hi") throws -> SessionHandle {
        let header: JSONObject = ["type": "session", "version": 3, "id": .string(id), "timestamp": .string(ISO.format(clock())), "cwd": .string(cwd)]
        try db.run("INSERT OR IGNORE INTO h_session(id, created_at, header, leaf_id, model, thinking, trust) VALUES(?,?,?,NULL,?,?,?)",
                   [.text(id), .double(clock().timeIntervalSince1970), .text(JSONValue.object(header).canonicalString), .text(model), .text(thinking.rawValue), .int(Int64(trust))])
        return SessionHandle(id: id)
    }

    public func open(_ id: String) throws -> SessionHandle? {
        try db.scalar("SELECT id FROM h_session WHERE id=?", [.text(id)]) == nil ? nil : SessionHandle(id: id)
    }

    public func sessionIDs() throws -> [String] { try db.query("SELECT id FROM h_session ORDER BY created_at").compactMap { $0[0].text } }

    public func leaf(of s: SessionHandle) throws -> String? {
        guard let row = try db.query("SELECT leaf_id FROM h_session WHERE id=?", [.text(s.id)]).first else { throw SessionStoreError.notFound(s.id) }
        return row[0].text
    }

    // MARK: entries

    /// Appends under the current leaf and advances the leaf in ONE transaction. `also` runs inside that transaction
    /// (the journal settles the tool call there, Doc12 s6.2).
    @discardableResult
    public func append(_ kind: SessionEntry.Kind, to s: SessionHandle, also: (SQLiteDB, SessionEntry) throws -> Void = { _, _ in }) throws -> SessionEntry {
        try db.transaction {
            guard let row = try db.query("SELECT leaf_id FROM h_session WHERE id=?", [.text(s.id)]).first else { throw SessionStoreError.notFound(s.id) }
            let parent = row[0].text
            var id = idGen()
            while try db.scalar("SELECT 1 FROM h_entry WHERE session_id=? AND id=?", [.text(s.id), .text(id)]) != nil { id = UUID().uuidString.lowercased() }
            let entry = SessionEntry(id: id, parentId: parent, timestamp: clock(), kind: kind)
            try insert(entry, into: s)
            try db.run("UPDATE h_session SET leaf_id=? WHERE id=?", [.text(id), .text(s.id)])
            try also(db, entry)
            return entry
        }
    }

    private func insert(_ e: SessionEntry, into s: SessionHandle) throws {
        let body = String(decoding: try JSONEncoder().encode(e), as: UTF8.self)
        let seq = (try db.scalar("SELECT COALESCE(MAX(seq), 0) + 1 FROM h_entry WHERE session_id=?", [.text(s.id)])?.int) ?? 1
        try db.run("INSERT INTO h_entry(session_id, seq, id, parent_id, type, ts, body) VALUES(?,?,?,?,?,?,?)",
                   [.text(s.id), .int(seq), .text(e.id), .opt(e.parentId), .text(e.kind.typeName), .double(e.timestamp.timeIntervalSince1970), .text(body)])
    }

    public func entries(of s: SessionHandle) throws -> [SessionEntry] {
        try db.query("SELECT body FROM h_entry WHERE session_id=? ORDER BY seq", [.text(s.id)]).compactMap { row in
            row[0].text.flatMap { try? JSONDecoder().decode(SessionEntry.self, from: Data($0.utf8)) }
        }
    }

    public func entry(_ id: String, in s: SessionHandle) throws -> SessionEntry? {
        try db.query("SELECT body FROM h_entry WHERE session_id=? AND id=?", [.text(s.id), .text(id)]).first
            .flatMap { $0[0].text }.flatMap { try? JSONDecoder().decode(SessionEntry.self, from: Data($0.utf8)) }
    }

    public func children(of id: String?, in s: SessionHandle) throws -> [SessionEntry] {
        let rows = id == nil
            ? try db.query("SELECT body FROM h_entry WHERE session_id=? AND parent_id IS NULL ORDER BY seq", [.text(s.id)])
            : try db.query("SELECT body FROM h_entry WHERE session_id=? AND parent_id=? ORDER BY seq", [.text(s.id), .text(id!)])
        return rows.compactMap { $0[0].text.flatMap { try? JSONDecoder().decode(SessionEntry.self, from: Data($0.utf8)) } }
    }

    // MARK: context and branching

    /// Messages + thinking level + model, compaction applied (pi `buildSessionContext`). `leaf: nil` uses the session's leaf.
    public func buildContext(_ s: SessionHandle, leaf: String? = nil) throws -> SessionContext {
        let all = try entries(of: s)
        let l = try leaf ?? self.leaf(of: s)
        return SessionProjection.context(all, leaf: l.map { .id($0) } ?? .none)
    }

    /// Moves the leaf: the next append becomes a child of `entryId` (pi `branch`). `nil` resets to the root (pi `resetLeaf`).
    public func branch(_ s: SessionHandle, from entryId: String?) throws {
        if let entryId, try entry(entryId, in: s) == nil { throw SessionStoreError.notFound(entryId) }
        try db.run("UPDATE h_session SET leaf_id=? WHERE id=?", [.opt(entryId), .text(s.id)])
    }

    @discardableResult
    public func branchWithSummary(_ s: SessionHandle, from entryId: String?, summary: String, details: JSONValue? = nil) throws -> SessionEntry {
        try db.transaction {
            try branch(s, from: entryId)
            return try append(.branchSummary(BranchSummaryEntry(fromId: entryId ?? "root", summary: summary, details: details)), to: s)
        }
    }

    // MARK: per-session settings

    public func setTrust(_ s: SessionHandle, _ trust: Int) throws { try db.run("UPDATE h_session SET trust=? WHERE id=?", [.int(Int64(trust)), .text(s.id)]) }
    public func trust(of s: SessionHandle) throws -> Int { Int((try db.scalar("SELECT trust FROM h_session WHERE id=?", [.text(s.id)])?.int) ?? 1) }

    // MARK: wire memo (Doc12 s8.3)

    public func wire(entryID: String, in s: SessionHandle) throws -> (text: String, version: Int)? {
        guard let r = try db.query("SELECT wire, wire_ver FROM h_entry WHERE session_id=? AND id=?", [.text(s.id), .text(entryID)]).first,
              let t = r[0].text, let v = r[1].int else { return nil }
        return (t, Int(v))
    }
    public func setWire(entryID: String, in s: SessionHandle, text: String, version: Int) throws {
        try db.run("UPDATE h_entry SET wire=?, wire_ver=? WHERE session_id=? AND id=?", [.text(text), .int(Int64(version)), .text(s.id), .text(entryID)])
    }
}
