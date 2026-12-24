import Foundation

// What the phone keeps of its paired ANet Inboxes, in the Vault (additive tables, no `user_version` change, like `cards`). Tasks and
// approvals of an Inbox are ordinary `tasks` and `approvals` rows, so the Tasks and Approvals pages, the pending tray and the Live Activity
// show them; these tables hold what those rows cannot: the paired Inboxes and their cursors, every request with its form, and each task's
// conversation (agent texts, the owner's texts, milestones, results, requests and answers). Contract 1.2 adds the sessions of an Inbox
// with their turns, and a cache of the compact transcript pages and tool entries the owner opened (30 days by fetch time; purged when the
// Inbox reports `transcript_off`). Contract 1.3 adds the cursors of the list, of each session and of each cached transcript, what this
// phone last declared to each Inbox, and a row per task for its subtask fields and for a task started from this phone.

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
    /// What this phone last declared to it and the Inbox took (`InboxWire.declaration`); nil for a pairing older than contract 1.3,
    /// which declared 1.2. `"refused "` and the declaration: the Inbox refused it, and it is not asked again for this declaration.
    public var declared: String?
    /// Contract 1.3 (feature `live`): the cursor of the list of sessions (`sessions`).
    public var listCursor: InboxCursor?
    /// ANet Inbox 0.4.1 (feature `ring`): what the Inbox last reported about this phone's rings, and the rules' own marks.
    public var ring: InboxRingState?
    public var id: String { aid }
    /// The short key used in local identifiers.
    public var key: String { InboxIDs.key(aid) }
    public init(aid: String, name: String, info: InboxInfo? = nil, cursor: Int64 = 0, pairedAt: Date, syncedAt: Date? = nil, lastError: String? = nil,
                declared: String? = nil, listCursor: InboxCursor? = nil) {
        self.aid = aid; self.name = name; self.info = info; self.cursor = cursor; self.pairedAt = pairedAt; self.syncedAt = syncedAt; self.lastError = lastError
        self.declared = declared; self.listCursor = listCursor
    }
    /// The features in effect with this Inbox (`InboxWire.featuresInEffect`).
    public var features: Set<String> { InboxWire.featuresInEffect(info, declared: declared) }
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
    /// Answered from a ring's banner before the request reached the Vault: the message is a stub built from the ring's fields, replaced
    /// by the request itself when a sync brings it (the state stays answered).
    public var fromRing: Bool?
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
    CREATE TABLE IF NOT EXISTS inbox_sessions(id TEXT PRIMARY KEY, inbox TEXT NOT NULL, updated REAL NOT NULL, json TEXT NOT NULL);
    CREATE INDEX IF NOT EXISTS inbox_sessions_updated ON inbox_sessions(updated);
    CREATE TABLE IF NOT EXISTS inbox_turns(id TEXT PRIMARY KEY, session TEXT NOT NULL, n INTEGER NOT NULL, at REAL NOT NULL, json TEXT NOT NULL);
    CREATE INDEX IF NOT EXISTS inbox_turns_session ON inbox_turns(session, n);
    CREATE TABLE IF NOT EXISTS inbox_transcript(session TEXT NOT NULL, seq INTEGER NOT NULL, fetched REAL NOT NULL, json TEXT NOT NULL, PRIMARY KEY(session, seq));
    CREATE TABLE IF NOT EXISTS inbox_transcript_state(session TEXT PRIMARY KEY, fetched REAL NOT NULL, json TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS inbox_entries(session TEXT NOT NULL, seq INTEGER NOT NULL, fetched REAL NOT NULL, json TEXT NOT NULL, PRIMARY KEY(session, seq));
    CREATE TABLE IF NOT EXISTS inbox_task_meta(task_ref TEXT PRIMARY KEY, at REAL NOT NULL, json TEXT NOT NULL);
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
    /// Forgets an Inbox and everything of it on this phone: its requests, its tasks' conversations, its task and approval rows, its
    /// sessions with their turns, and the transcript pages it served.
    public func remove(_ aid: String) throws {
        let key = InboxIDs.key(aid)
        let sessions = InboxRefs.sessionPrefix(key) + "%"
        try vault.transaction {
            try vault.run("DELETE FROM inbox_peers WHERE aid=?", [.text(aid)])
            try vault.run("DELETE FROM inbox_requests WHERE inbox=?", [.text(aid)])
            try vault.run("DELETE FROM inbox_seen WHERE inbox=?", [.text(aid)])
            try vault.run("DELETE FROM inbox_log WHERE task_ref LIKE ?", [.text(InboxRefs.taskPrefix(key) + "%")])
            try vault.run("DELETE FROM approvals WHERE id LIKE ?", [.text(InboxRefs.approvalPrefix(key) + "%")])
            try vault.run("DELETE FROM tasks WHERE id LIKE ?", [.text(InboxRefs.taskPrefix(key) + "%")])
            try vault.run("DELETE FROM inbox_sessions WHERE inbox=?", [.text(aid)])
            try vault.run("DELETE FROM inbox_turns WHERE session LIKE ?", [.text(sessions)])
            try vault.run("DELETE FROM inbox_transcript WHERE session LIKE ?", [.text(sessions)])
            try vault.run("DELETE FROM inbox_transcript_state WHERE session LIKE ?", [.text(sessions)])
            try vault.run("DELETE FROM inbox_entries WHERE session LIKE ?", [.text(sessions)])
            try vault.run("DELETE FROM inbox_task_meta WHERE task_ref LIKE ?", [.text(InboxRefs.taskPrefix(key) + "%")])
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

    // MARK: sessions and turns (contract 1.2)

    public func put(_ s: InboxSession) throws {
        try vault.write("INSERT OR REPLACE INTO inbox_sessions(id, inbox, updated, json) VALUES(?,?,?,?)",
                        [.text(s.id), .text(s.inbox), .real(s.updatedAt.timeIntervalSince1970), .text(Vault.json(s))])
    }
    public func session(_ ref: String) -> InboxSession? {
        (try? vault.read("SELECT json FROM inbox_sessions WHERE id=?", [.text(ref)]) { Vault.unjson($0.text(0), as: InboxSession.self) })?.first
    }
    /// The sessions of every Inbox (or of one), the most recently updated first.
    public func sessions(inbox: String? = nil) -> [InboxSession] {
        let rows: [InboxSession]?
        if let inbox {
            rows = try? vault.read("SELECT json FROM inbox_sessions WHERE inbox=? ORDER BY updated DESC", [.text(inbox)]) { Vault.unjson($0.text(0), as: InboxSession.self) }
        } else {
            rows = try? vault.read("SELECT json FROM inbox_sessions ORDER BY updated DESC", []) { Vault.unjson($0.text(0), as: InboxSession.self) }
        }
        return rows ?? []
    }

    public func put(_ t: InboxTurn) throws {
        try vault.write("INSERT OR REPLACE INTO inbox_turns(id, session, n, at, json) VALUES(?,?,?,?,?)",
                        [.text(t.id), .text(t.session), .int(Int64(t.n)), .real(t.at.timeIntervalSince1970), .text(Vault.json(t))])
    }
    /// The turn a task belongs to (`taskRef` is the local task id).
    public func turn(_ taskRef: String) -> InboxTurn? {
        (try? vault.read("SELECT json FROM inbox_turns WHERE id=?", [.text(taskRef)]) { Vault.unjson($0.text(0), as: InboxTurn.self) })?.first
    }
    /// A session's turns, oldest first.
    public func turns(session ref: String) -> [InboxTurn] {
        (try? vault.read("SELECT json FROM inbox_turns WHERE session=? ORDER BY n, at", [.text(ref)]) { Vault.unjson($0.text(0), as: InboxTurn.self) }) ?? []
    }
    /// The local tasks that are turns of a session (the Tasks page lists their session instead).
    public func turnTaskRefs() -> Set<String> {
        Set((try? vault.read("SELECT id FROM inbox_turns", []) { $0.text(0) }) ?? [])
    }

    // MARK: transcript cache (contract 1.2)

    /// Stores entries of a session's transcript, fetched at `at`. An entry fetched again replaces the earlier copy (a tool's state moves on).
    public func putEntries(_ entries: [InboxTranscriptEntry], session ref: String, at: Date) throws {
        guard !entries.isEmpty else { return }
        try vault.transaction {
            for e in entries {
                try vault.run("INSERT OR REPLACE INTO inbox_transcript(session, seq, fetched, json) VALUES(?,?,?,?)",
                              [.text(ref), .int(e.seq), .real(at.timeIntervalSince1970), .text(Vault.json(e))])
            }
        }
    }
    /// The cached transcript of a session, oldest first.
    public func entries(session ref: String) -> [InboxTranscriptEntry] {
        (try? vault.read("SELECT json FROM inbox_transcript WHERE session=? ORDER BY seq", [.text(ref)]) { Vault.unjson($0.text(0), as: InboxTranscriptEntry.self) }) ?? []
    }
    public func putTranscriptState(_ st: InboxTranscriptState, session ref: String) throws {
        try vault.write("INSERT OR REPLACE INTO inbox_transcript_state(session, fetched, json) VALUES(?,?,?)",
                        [.text(ref), .real(st.fetchedAt.timeIntervalSince1970), .text(Vault.json(st))])
    }
    public func transcriptState(session ref: String) -> InboxTranscriptState? {
        (try? vault.read("SELECT json FROM inbox_transcript_state WHERE session=?", [.text(ref)]) { Vault.unjson($0.text(0), as: InboxTranscriptState.self) })?.first
    }
    public func putDetail(_ d: InboxEntryDetail, session ref: String, at: Date) throws {
        try vault.write("INSERT OR REPLACE INTO inbox_entries(session, seq, fetched, json) VALUES(?,?,?,?)",
                        [.text(ref), .int(d.seq), .real(at.timeIntervalSince1970), .text(Vault.json(d))])
    }
    public func detail(session ref: String, seq: Int64) -> InboxEntryDetail? {
        (try? vault.read("SELECT json FROM inbox_entries WHERE session=? AND seq=?", [.text(ref), .int(seq)]) { Vault.unjson($0.text(0), as: InboxEntryDetail.self) })?.first
    }
    /// Removes every cached transcript page and tool entry of one Inbox (it reported `transcript_off`) or of one session.
    public func purgeTranscripts(inbox aid: String? = nil, session ref: String? = nil) throws {
        let pattern: String
        if let ref { pattern = ref } else if let aid { pattern = InboxRefs.sessionPrefix(InboxIDs.key(aid)) + "%" } else { return }
        try vault.transaction {
            try vault.run("DELETE FROM inbox_transcript WHERE session LIKE ?", [.text(pattern)])
            try vault.run("DELETE FROM inbox_transcript_state WHERE session LIKE ?", [.text(pattern)])
            try vault.run("DELETE FROM inbox_entries WHERE session LIKE ?", [.text(pattern)])
        }
    }
    /// Removes cached transcript entries (the Inbox reported them removed, contract 1.3) with their tool entries.
    public func removeEntries(_ seqs: [Int64], session ref: String) throws {
        guard !seqs.isEmpty else { return }
        try vault.transaction {
            for q in seqs {
                try vault.run("DELETE FROM inbox_transcript WHERE session=? AND seq=?", [.text(ref), .int(q)])
                try vault.run("DELETE FROM inbox_entries WHERE session=? AND seq=?", [.text(ref), .int(q)])
            }
        }
    }
    /// Removes cached tool entries whose transcript entry changed in place (contract 1.3): opened again, they are fetched again.
    public func removeDetails(_ seqs: [Int64], session ref: String) throws {
        guard !seqs.isEmpty else { return }
        try vault.transaction {
            for q in seqs { try vault.run("DELETE FROM inbox_entries WHERE session=? AND seq=?", [.text(ref), .int(q)]) }
        }
    }
    /// How many transcript entries and tool entries are cached (tests and the debug summary).
    public func cachedTranscriptCount() -> Int {
        let a = (try? vault.read("SELECT COUNT(*) FROM inbox_transcript", []) { Int($0.int(0)) })?.first ?? 0
        let b = (try? vault.read("SELECT COUNT(*) FROM inbox_entries", []) { Int($0.int(0)) })?.first ?? 0
        return a + b
    }

    // MARK: retention

    /// The Inbox keeps content for 30 days by default (its switch S9); the phone keeps its mirror no longer. Decided requests, seen ids and
    /// conversation lines older than `days` go; open requests stay until they expire. Sessions and turns last changed before then go, and
    /// transcript pages and tool entries fetched before then.
    public func prune(olderThan days: Int = 30, now: Date = Date()) {
        let cut = now.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970
        try? vault.transaction {
            try vault.run("DELETE FROM inbox_requests WHERE state<>'open' AND expires_at < ?", [.real(cut)])
            try vault.run("DELETE FROM inbox_log WHERE at < ?", [.real(cut)])
            try vault.run("DELETE FROM inbox_seen WHERE at < ?", [.real(cut)])
            try vault.run("DELETE FROM inbox_sessions WHERE updated < ?", [.real(cut)])
            try vault.run("DELETE FROM inbox_turns WHERE at < ? OR session NOT IN (SELECT id FROM inbox_sessions)", [.real(cut)])
            // A cached transcript goes whole: an entry that ages out takes its session's cache with it, so a cache that follows a cursor
            // (contract 1.3, which rewrites only the entries that changed) never keeps a gap; the next read starts from the newest page.
            try vault.run("DELETE FROM inbox_transcript_state WHERE fetched < ? OR session IN (SELECT DISTINCT session FROM inbox_transcript WHERE fetched < ?)",
                          [.real(cut), .real(cut)])
            try vault.run("DELETE FROM inbox_transcript WHERE fetched < ? OR session NOT IN (SELECT session FROM inbox_transcript_state)", [.real(cut)])
            try vault.run("DELETE FROM inbox_entries WHERE fetched < ?", [.real(cut)])
            try vault.run("DELETE FROM inbox_task_meta WHERE at < ?", [.real(cut)])
        }
    }

    // MARK: tasks (contract 1.3)

    /// What the phone keeps of a task beyond its `TaskRecord`: its subtask fields and, for a task started here, its start.
    public func taskMeta(_ taskRef: String) -> InboxTaskMeta? {
        (try? vault.read("SELECT json FROM inbox_task_meta WHERE task_ref=?", [.text(taskRef)]) { Vault.unjson($0.text(0), as: InboxTaskMeta.self) })?.first
    }
    public func put(_ m: InboxTaskMeta, taskRef: String, at: Date) throws {
        try vault.write("INSERT OR REPLACE INTO inbox_task_meta(task_ref, at, json) VALUES(?,?,?)", [.text(taskRef), .real(at.timeIntervalSince1970), .text(Vault.json(m))])
    }
    /// Forgets a task that never reached its computer (a start without an answer): its row, its conversation and what is kept of it.
    public func forgetTask(_ taskRef: String) throws {
        try vault.transaction {
            try vault.run("DELETE FROM tasks WHERE id=?", [.text(taskRef)])
            try vault.run("DELETE FROM inbox_log WHERE task_ref=?", [.text(taskRef)])
            try vault.run("DELETE FROM inbox_task_meta WHERE task_ref=?", [.text(taskRef)])
        }
    }
}

/// What the phone keeps of an Inbox task beyond its `TaskRecord` (contract 1.3). Subtask fields from the task object of its messages:
/// the parent task when it is on the same Inbox, the global reference of the task's session (`<computer AID>/<session key>`) and the
/// parent's title. For a task started from this phone (`task.op` `new`): the project and role it named, whether the computer took it,
/// and why it refused (a reason code; `InboxStartRefusal(code:)` gives the owner's terms).
public struct InboxTaskMeta: Codable, Sendable, Hashable {
    public var parent: String?
    public var ref: String?
    public var parentTitle: String?
    public var project: String?
    public var role: String?
    public var startedHere: Bool
    public var accepted: Bool
    public var refusal: String?
    public init(parent: String? = nil, ref: String? = nil, parentTitle: String? = nil, project: String? = nil, role: String? = nil, startedHere: Bool = false,
                accepted: Bool = false, refusal: String? = nil) {
        self.parent = parent; self.ref = ref; self.parentTitle = parentTitle; self.project = project; self.role = role; self.startedHere = startedHere
        self.accepted = accepted; self.refusal = refusal
    }
    /// A subtask of another task (rule M6: shown inside its parent).
    public var isSubtask: Bool { parent != nil || parentTitle != nil }
    /// Started here and not yet taken or refused by the computer: "Sending…".
    public var isSending: Bool { startedHere && !accepted && refusal == nil }
}

/// A session of an Inbox as the phone keeps it (contract 1.2): the Inbox's description, refreshed by `sessions` and `session` and moved
/// on by the messages of its turns.
public struct InboxSession: Codable, Sendable, Hashable, Identifiable {
    public enum State: String, Codable, Sendable { case working, waiting, idle, ended }
    /// The local id: `inbs_<key>_<session key>`.
    public var id: String
    /// The Inbox's AID.
    public var inbox: String
    public var info: InboxSessionInfo
    /// Turns older than the oldest the phone holds exist on the Inbox (`session` answered `more`).
    public var moreTurns: Bool
    /// When the Inbox last described it (`sessions` or `session`); nil while it is known from messages only.
    public var fetchedAt: Date?
    /// Contract 1.3 (feature `live`): the session's cursor from the last `session` answer.
    public var cursor: InboxCursor?
    public init(id: String, inbox: String, info: InboxSessionInfo, moreTurns: Bool = false, fetchedAt: Date? = nil, cursor: InboxCursor? = nil) {
        self.id = id; self.inbox = inbox; self.info = info; self.moreTurns = moreTurns; self.fetchedAt = fetchedAt; self.cursor = cursor
    }
    public var sid: String { info.id }
    public var state: State { State(rawValue: info.state) ?? .idle }
    /// Working or waiting for the owner.
    public var isActive: Bool { state == .working || state == .waiting }
    public var updatedAt: Date { Date(timeIntervalSince1970: TimeInterval(info.updated ?? info.started ?? 0)) }
    /// The local task id of the latest turn.
    public var latestTaskRef: String? { info.task.map { InboxRefs.task(InboxIDs.key(inbox), $0) } }
    /// Whether this phone may open the compact transcript now.
    public var transcriptAllowed: Bool { info.transcript ?? false }
    public var resumable: Bool { info.resumable ?? false }
    /// Contract 1.3 (feature `subtasks`): a subtask of another session, and the subtasks of this one.
    public var isSubtask: Bool { info.isSubtask }
    public var children: InboxChildren? { info.children }
    /// The local id of the parent session, when it is a session of the same Inbox.
    public var parentRef: String? { info.parent.flatMap { InboxMapping.nonEmpty($0) }.map { InboxRefs.session(InboxIDs.key(inbox), $0) } }
}

/// One turn of a session: the local task id (`inbt_<key>_<task id>`), its session and what the Inbox said of it. A turn received with
/// the sync also has a task row with its live steps and conversation.
public struct InboxTurn: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// The local session id.
    public var session: String
    public var info: InboxTurnInfo
    public init(id: String, session: String, info: InboxTurnInfo) { self.id = id; self.session = session; self.info = info }
    public var n: Int { info.n ?? 0 }
    /// Text the agent's harness injected as a prompt (a background task's notification, a local command): shown by its title.
    public var isSystem: Bool { info.origin == "system" }
    public var startedAt: Date? { info.started.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    public var endedAt: Date? { info.ended.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil } }
    /// The last thing that happened to it (for pruning).
    public var at: Date { endedAt ?? startedAt ?? Date(timeIntervalSince1970: 0) }
}

/// Where the cached transcript of a session stands: the `seq` bounds the phone holds, whether older entries exist, when it was last
/// fetched, and whether the Inbox said the transcript file is gone.
public struct InboxTranscriptState: Codable, Sendable, Hashable {
    public var first: Int64?
    public var last: Int64?
    public var moreOlder: Bool
    public var fetchedAt: Date
    public var gone: Bool
    /// Contract 1.3 (feature `live`): the transcript's cursor; the changes after it are what the cache lacks.
    public var cursor: InboxCursor?
    public init(first: Int64? = nil, last: Int64? = nil, moreOlder: Bool = false, fetchedAt: Date, gone: Bool = false, cursor: InboxCursor? = nil) {
        self.first = first; self.last = last; self.moreOlder = moreOlder; self.fetchedAt = fetchedAt; self.gone = gone; self.cursor = cursor
    }
}

/// Local identifiers of what comes from an Inbox.
public enum InboxRefs {
    public static func sessionPrefix(_ key: String) -> String { "inbs_\(key)_" }
    public static func session(_ key: String, _ sid: String) -> String { sessionPrefix(key) + sid }
    public static func isInbox(session id: String) -> Bool { id.hasPrefix("inbs_") }
    public static func taskPrefix(_ key: String) -> String { "inbt_\(key)_" }
    public static func approvalPrefix(_ key: String) -> String { "inba_\(key)_" }
    public static func questionPrefix(_ key: String) -> String { "inbq_\(key)_" }
    public static func task(_ key: String, _ id: String) -> String { taskPrefix(key) + id }
    public static func request(_ key: String, _ askID: String, approval: Bool) -> String { (approval ? approvalPrefix(key) : questionPrefix(key)) + askID }

    public static func isInbox(task id: String) -> Bool { id.hasPrefix("inbt_") }
    public static func isInbox(request id: String) -> Bool { id.hasPrefix("inba_") || id.hasPrefix("inbq_") }
    public static func isQuestion(_ id: String) -> Bool { id.hasPrefix("inbq_") }
}
