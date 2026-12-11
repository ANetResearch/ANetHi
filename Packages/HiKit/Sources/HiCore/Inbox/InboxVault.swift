import Foundation

// What the phone keeps of its paired ANet Inboxes, in the Vault (additive tables, no `user_version` change, like `cards`). Tasks and
// approvals of an Inbox are ordinary `tasks` and `approvals` rows, so the Tasks and Approvals pages, the pending tray and the Live Activity
// show them; these tables hold what those rows cannot: the paired Inboxes and their cursors, every request with its form, and each task's
// conversation (agent texts, the owner's texts, milestones, results, requests and answers).

/// A paired Inbox.
public struct InboxPeer: Codable, Sendable, Hashable, Identifiable {
    public var aid: String
    public var name: String
    /// The Inbox's own report (`hello`): version, contract, features.
    public var info: InboxInfo?
    /// The `sync` cursor: everything before it has been received and stored.
    public var cursor: Int64
    public var pairedAt: Date
    public var syncedAt: Date?
    /// The last failure of a call to it, for the status line (a reason code, never content).
    public var lastError: String?
    public var id: String { aid }
    /// The short key used in local identifiers.
    public var key: String { InboxIDs.key(aid) }
    public init(aid: String, name: String, info: InboxInfo? = nil, cursor: Int64 = 0, pairedAt: Date, syncedAt: Date? = nil, lastError: String? = nil) {
        self.aid = aid; self.name = name; self.info = info; self.cursor = cursor; self.pairedAt = pairedAt; self.syncedAt = syncedAt; self.lastError = lastError
    }
    /// Whether the Inbox takes the owner's texts to a task and copies them (feature `task`).
    public var takesTaskTexts: Bool { info?.features?.contains("task") ?? true }
}

/// One request from an Inbox, as the phone keeps it.
public struct InboxRequest: Codable, Sendable, Hashable, Identifiable {
    public enum State: String, Codable, Sendable { case open, answered, closed, expired, cancelled }
    /// The local id: `inba_<key>_<ask id>` for an approval (also the `ApprovalRecord` id), `inbq_<key>_<ask id>` for a question.
    public var id: String
    public var inbox: String
    public var message: InboxMessage
    /// The local task (`TaskRecord.id`) it belongs to, if any.
    public var taskRef: String?
    public var state: State
    /// What decided it, in the owner's terms: `allowed`, `denied`, `chosen`, `expired`, `cancelled`; and by which device when not this one.
    public var outcome: String?
    public var decidedBy: String?
    public var decidedAt: Date?
    public init(id: String, inbox: String, message: InboxMessage, taskRef: String?, state: State = .open) {
        self.id = id; self.inbox = inbox; self.message = message; self.taskRef = taskRef; self.state = state
    }
    public var ask: InboxAsk? { message.ask }
    public var askID: String { message.id }
    public var isApproval: Bool { message.ask?.isApproval ?? true }
    public var expiresAt: Date { Date(timeIntervalSince1970: TimeInterval(message.ask?.expires ?? message.at)) }
    public var createdAt: Date { Date(timeIntervalSince1970: TimeInterval(message.at)) }
}

/// One line of a task's conversation.
public struct InboxLogEntry: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable { case agent, owner, step, result, request, answer, notice }
    public var id: String
    public var taskRef: String
    public var kind: Kind
    public var text: String
    public var at: Date
    /// For `owner`: where it was said (`this phone`, or the device's name). For `result`: `done`, `failed`, `cancelled`.
    public var detail: String?
    /// For `owner` sent from this phone: whether the Inbox confirmed it.
    public var confirmed: Bool?
    public init(id: String, taskRef: String, kind: Kind, text: String, at: Date, detail: String? = nil, confirmed: Bool? = nil) {
        self.id = id; self.taskRef = taskRef; self.kind = kind; self.text = text; self.at = at; self.detail = detail; self.confirmed = confirmed
    }
}

/// The Inbox tables of the Vault. Synchronous and thread-safe (the Vault's lock).
public final class InboxVault: @unchecked Sendable {
    public let vault: Vault
    public init(vault: Vault) throws {
        self.vault = vault
        try vault.withLock { try vault.exec(Self.schema) }
    }

    static let schema = """
    CREATE TABLE IF NOT EXISTS inbox_peers(aid TEXT PRIMARY KEY, json TEXT NOT NULL, paired_at REAL NOT NULL);
    CREATE TABLE IF NOT EXISTS inbox_requests(id TEXT PRIMARY KEY, inbox TEXT NOT NULL, ask_id TEXT NOT NULL, task_ref TEXT, state TEXT NOT NULL,
      json TEXT NOT NULL, created_at REAL NOT NULL, expires_at REAL NOT NULL);
    CREATE INDEX IF NOT EXISTS inbox_requests_state ON inbox_requests(state, expires_at);
    CREATE INDEX IF NOT EXISTS inbox_requests_ask ON inbox_requests(inbox, ask_id);
    CREATE TABLE IF NOT EXISTS inbox_log(id TEXT PRIMARY KEY, task_ref TEXT NOT NULL, at REAL NOT NULL, json TEXT NOT NULL);
    CREATE INDEX IF NOT EXISTS inbox_log_task ON inbox_log(task_ref, at);
    CREATE TABLE IF NOT EXISTS inbox_seen(inbox TEXT NOT NULL, id TEXT NOT NULL, at REAL NOT NULL, PRIMARY KEY(inbox, id));
    """

    // MARK: peers

    public func peers() -> [InboxPeer] {
        (try? vault.read("SELECT json FROM inbox_peers ORDER BY paired_at", []) { Vault.unjson($0.text(0), as: InboxPeer.self) }) ?? []
    }
    public func peer(_ aid: String) -> InboxPeer? {
        (try? vault.read("SELECT json FROM inbox_peers WHERE aid=?", [.text(aid)]) { Vault.unjson($0.text(0), as: InboxPeer.self) })?.first
    }
    public func put(_ p: InboxPeer) throws {
        try vault.write("INSERT OR REPLACE INTO inbox_peers(aid, json, paired_at) VALUES(?,?,?)", [.text(p.aid), .text(Vault.json(p)), .real(p.pairedAt.timeIntervalSince1970)])
    }
    /// Forgets an Inbox and everything of it on this phone: its requests, its tasks' conversations, its task and approval rows.
    public func remove(_ aid: String) throws {
        let key = InboxIDs.key(aid)
        try vault.transaction {
            try vault.run("DELETE FROM inbox_peers WHERE aid=?", [.text(aid)])
            try vault.run("DELETE FROM inbox_requests WHERE inbox=?", [.text(aid)])
            try vault.run("DELETE FROM inbox_seen WHERE inbox=?", [.text(aid)])
            try vault.run("DELETE FROM inbox_log WHERE task_ref LIKE ?", [.text(InboxRefs.taskPrefix(key) + "%")])
            try vault.run("DELETE FROM approvals WHERE id LIKE ?", [.text(InboxRefs.approvalPrefix(key) + "%")])
            try vault.run("DELETE FROM tasks WHERE id LIKE ?", [.text(InboxRefs.taskPrefix(key) + "%")])
        }
    }

    // MARK: requests

    public func put(_ r: InboxRequest) throws {
        try vault.write("INSERT OR REPLACE INTO inbox_requests(id, inbox, ask_id, task_ref, state, json, created_at, expires_at) VALUES(?,?,?,?,?,?,?,?)",
                        [.text(r.id), .text(r.inbox), .text(r.askID), r.taskRef.map { .text($0) } ?? .null, .text(r.state.rawValue), .text(Vault.json(r)),
                         .real(r.createdAt.timeIntervalSince1970), .real(r.expiresAt.timeIntervalSince1970)])
    }
    public func request(_ id: String) -> InboxRequest? {
        (try? vault.read("SELECT json FROM inbox_requests WHERE id=?", [.text(id)]) { Vault.unjson($0.text(0), as: InboxRequest.self) })?.first
    }
    public func request(inbox: String, askID: String) -> InboxRequest? {
        (try? vault.read("SELECT json FROM inbox_requests WHERE inbox=? AND ask_id=?", [.text(inbox), .text(askID)]) { Vault.unjson($0.text(0), as: InboxRequest.self) })?.first
    }
    /// Open requests, earliest expiry first.
    public func openRequests() -> [InboxRequest] {
        (try? vault.read("SELECT json FROM inbox_requests WHERE state='open' ORDER BY expires_at", []) { Vault.unjson($0.text(0), as: InboxRequest.self) }) ?? []
    }
    public func requests(taskRef: String) -> [InboxRequest] {
        (try? vault.read("SELECT json FROM inbox_requests WHERE task_ref=? ORDER BY created_at", [.text(taskRef)]) { Vault.unjson($0.text(0), as: InboxRequest.self) }) ?? []
    }

    // MARK: conversation

    public func append(_ e: InboxLogEntry) throws {
        try vault.write("INSERT OR REPLACE INTO inbox_log(id, task_ref, at, json) VALUES(?,?,?,?)", [.text(e.id), .text(e.taskRef), .real(e.at.timeIntervalSince1970), .text(Vault.json(e))])
    }
    public func entry(_ id: String) -> InboxLogEntry? {
        (try? vault.read("SELECT json FROM inbox_log WHERE id=?", [.text(id)]) { Vault.unjson($0.text(0), as: InboxLogEntry.self) })?.first
    }
    /// A task's conversation, oldest first.
    public func conversation(_ taskRef: String, limit: Int = 500) -> [InboxLogEntry] {
        let rows = (try? vault.read("SELECT json FROM inbox_log WHERE task_ref=? ORDER BY at DESC, id DESC LIMIT ?", [.text(taskRef), .int(Int64(limit))]) {
            Vault.unjson($0.text(0), as: InboxLogEntry.self)
        }) ?? []
        return rows.reversed()
    }

    // MARK: messages already applied (a sync may return a message again until the cursor acknowledges it)

    public func seen(inbox: String, id: String) -> Bool {
        ((try? vault.read("SELECT 1 FROM inbox_seen WHERE inbox=? AND id=?", [.text(inbox), .text(id)]) { _ in true })?.first) ?? false
    }
    public func markSeen(inbox: String, id: String, at: Date) throws {
        try vault.write("INSERT OR IGNORE INTO inbox_seen(inbox, id, at) VALUES(?,?,?)", [.text(inbox), .text(id), .real(at.timeIntervalSince1970)])
    }

    // MARK: retention

    /// The Inbox keeps content for 30 days by default (its switch S9); the phone keeps its mirror no longer. Decided requests, seen ids and
    /// conversation lines older than `days` go; open requests stay until they expire.
    public func prune(olderThan days: Int = 30, now: Date = Date()) {
        let cut = now.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970
        try? vault.transaction {
            try vault.run("DELETE FROM inbox_requests WHERE state<>'open' AND expires_at < ?", [.real(cut)])
            try vault.run("DELETE FROM inbox_log WHERE at < ?", [.real(cut)])
            try vault.run("DELETE FROM inbox_seen WHERE at < ?", [.real(cut)])
        }
    }
}

/// Local identifiers of what comes from an Inbox.
public enum InboxRefs {
    public static func taskPrefix(_ key: String) -> String { "inbt_\(key)_" }
    public static func approvalPrefix(_ key: String) -> String { "inba_\(key)_" }
    public static func questionPrefix(_ key: String) -> String { "inbq_\(key)_" }
    public static func task(_ key: String, _ id: String) -> String { taskPrefix(key) + id }
    public static func request(_ key: String, _ askID: String, approval: Bool) -> String { (approval ? approvalPrefix(key) : questionPrefix(key)) + askID }

    public static func isInbox(task id: String) -> Bool { id.hasPrefix("inbt_") }
    public static func isInbox(request id: String) -> Bool { id.hasPrefix("inba_") || id.hasPrefix("inbq_") }
    public static func isQuestion(_ id: String) -> Bool { id.hasPrefix("inbq_") }
}
