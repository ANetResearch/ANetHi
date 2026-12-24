import CryptoKit
import Foundation

// ANet Inbox contract 1.3, the subset a phone that pulls (feature `pull`) reads and writes. The phone is never called: it fetches what
// the Inbox queued for it with `inbox.query/1` op `sync`, and sends answers, its own messages and task operations with `message.send/1`.
// Field names and meanings follow the Inbox's published contract (`contract/contract.go`, docs `topics/contract.rst`) and the design of
// 1.2 (sessions, prompts, compact transcripts, resume; additive to 1.1). Receivers ignore fields they do not know; the enumerations
// (`task.app`, `status.ev`, `ask.form`, `answer.via`, `session.state`, `entry.role`) are read as plain strings.
// Contract 1.3 adds cursors and waiting reads (`live`), presence, subtasks and starting work in a project (`start`); the types of 1.3
// that have no counterpart in 1.2 are in `InboxWire13.swift`. Each part of 1.3 is used only with an Inbox that reported its feature.

public enum InboxWire {
    public static let contract = "1.3"
    public static let capMessage = "message.send/1"
    public static let capPair = "inbox.pair/1"
    public static let capQuery = "inbox.query/1"
    /// What this phone declares: it shows requests, results and progress, reads the task object, answers questions and multi-selects,
    /// and fetches its messages; contract 1.2 adds Claude Code sessions with their turns (`session`), the compact transcript and its tool
    /// entries (`transcript`), and texts that continue an ended session (`resume`). No `read`, `context` or `voice`. Contract 1.3 adds
    /// cursors and waiting reads (`live`), the presence query (`presence`), the subtask fields (`subtasks`) and starting a task in a
    /// project with the query `projects` (`start`).
    public static let phoneFeatures = ["ask", "result", "status", "task", "question", "multi", "pull", "session", "transcript", "resume",
                                       "live", "presence", "subtasks", "start"]
    /// The contract in effect with an Inbox that reported `inbox` as its own (the `hello` answer's `inbox.contract`): the lower of the
    /// two. Nil while the Inbox has not reported one.
    public static func effectiveContract(_ inbox: String?) -> String? {
        guard let inbox else { return nil }
        return compare(inbox, contract) < 0 ? inbox : contract
    }
    /// Orders two dotted versions by their numeric parts (`1.10` after `1.2`); a missing part counts as 0.
    public static func compare(_ a: String, _ b: String) -> Int {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }
    /// Whether the queries of 1.2 (`sessions`, `session`, `transcript`, `entry`) are in effect with an Inbox: the contract in effect is
    /// 1.2 or later. An Inbox that has not reported its contract yet is asked (an older one refuses with `bad_op`).
    public static func servesSessions(_ info: InboxInfo?) -> Bool {
        guard let c = effectiveContract(info?.contract) else { return true }
        return compare(c, "1.2") >= 0
    }
    /// Longest life of a request, seconds (contract `MaxTTL`): the bound of a `timed` scope.
    public static let maxTTL: Int64 = 24 * 3600

    // MARK: Contract 1.3

    public static let featLive = "live", featPresence = "presence", featSubtasks = "subtasks", featStart = "start"
    /// The features of 1.3 this phone declares; each is in effect only when the contract in effect is 1.3 or later.
    public static let features13: Set<String> = [featLive, featPresence, featSubtasks, featStart]
    /// The longest wait of a waiting read, seconds (contract `MaxWaitS`).
    public static let maxWaitS = 15
    /// The most waiting reads one device holds at once (contract `MaxWaitsDevice`).
    public static let maxWaitsDevice = 4

    /// What this phone declares with `hello` and pairing, as one comparable line: the contract, a space, the features joined by commas.
    /// An Inbox whose recorded declaration differs is told again (`InboxANetClient.redeclare`).
    public static var declaration: String { contract + " " + phoneFeatures.joined(separator: ",") }

    /// Contract 1.3, ANet Inbox 0.4.1: audible notifications sealed for this phone (feature `ring`). Declared only to an Inbox that
    /// lists it, and only while the phone wants rings from it (`InboxRingSource`).
    public static let featRing = "ring"
    /// The declaration to one Inbox: `declaration`, plus `,ring:<tag>` while rings are wanted from it (the tag names the ring secret
    /// and URL, `InboxRingDecl.tag`), so that a new secret or URL is declared at the next sync.
    public static func declaration(ringTag: String?) -> String {
        guard let ringTag else { return declaration }
        return declaration + "," + featRing + ":" + ringTag
    }

    /// The features in effect with an Inbox: those it reported (`info.features`) that this phone declared to it (`declared`, the line of
    /// `declaration` recorded when the Inbox took it). A feature of 1.3 is in effect only when the lower of the two contracts is 1.3 or
    /// later. A phone that never recorded a declaration counts as having declared contract 1.2 and its features, which is what
    /// releases before 1.3 declared.
    public static func featuresInEffect(_ info: InboxInfo?, declared: String?) -> Set<String> {
        guard let info else { return [] }
        let taken = (declared?.hasPrefix("refused ") ?? false) ? nil : declared
        let line = taken ?? ("1.2 " + phoneFeatures.filter { !features13.contains($0) }.joined(separator: ","))
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let phoneContract = parts.first ?? "1.2"
        // `ring:<tag>` declares the feature `ring` (`declaration(ringTag:)`).
        let phone = Set((parts.count > 1 ? parts[1] : "").split(separator: ",").map { String($0.split(separator: ":", maxSplits: 1).first ?? $0) })
        var out = Set(info.features ?? []).intersection(phone)
        let inEffect: String
        if let c = info.contract { inEffect = compare(c, phoneContract) < 0 ? c : phoneContract } else { inEffect = phoneContract }
        if compare(inEffect, "1.3") < 0 { out.subtract(features13) }
        return out
    }
}

public struct InboxTaskObject: Codable, Sendable, Hashable {
    public var trust: Int?
    public var due: Int64?
    public var op: String?
    public var ctx: [String]?
    public var title: String?
    public var app: String?
    public var from: String?
    public var host: String?
    public var started: Int64?
    public var after: String?
    /// Contract 1.2 (feature `session`): the opaque session key (`s-` and 16 base32 characters), the turn's ordinal in it from 1, the
    /// turn's masked prompt (at most 1000 bytes, when the policy `prompts` allows it), and who typed it (`owner` or `system`).
    public var session: String?
    public var turn: Int?
    public var prompt: String?
    public var origin: String?
    /// Contract 1.3 (feature `start`): the project of `op` `new`, a key of the query `projects` (absent: the folder ANet Tasks), and an
    /// agent role of the same query.
    public var project: String?
    public var role: String?
    /// Contract 1.3 (feature `subtasks`): the parent task when it is a task of the same Inbox, the global reference of the task's
    /// session (`<computer AID>/<session key>`), and the parent's title (at most 120 bytes; a request of a subtask shows both titles).
    public var parent: String?
    public var ref: String?
    public var parentTitle: String?
    public init(op: String? = nil, title: String? = nil, app: String? = nil, from: String? = nil, host: String? = nil, started: Int64? = nil, after: String? = nil,
                session: String? = nil, turn: Int? = nil, prompt: String? = nil, origin: String? = nil,
                project: String? = nil, role: String? = nil, parent: String? = nil, ref: String? = nil, parentTitle: String? = nil) {
        self.op = op; self.title = title; self.app = app; self.from = from; self.host = host; self.started = started; self.after = after
        self.session = session; self.turn = turn; self.prompt = prompt; self.origin = origin
        self.project = project; self.role = role; self.parent = parent; self.ref = ref; self.parentTitle = parentTitle
    }

    enum CodingKeys: String, CodingKey {
        case trust, due, op, ctx, title, app, from, host, started, after, session, turn, prompt, origin, project, role, parent, ref
        case parentTitle = "parent_title"
    }

    /// Whether the task object names a parent (contract 1.3, feature `subtasks`).
    public var isSubtask: Bool { InboxMapping.nonEmpty(parent) != nil || InboxMapping.nonEmpty(parentTitle) != nil }
}

public struct InboxStatus: Codable, Sendable, Hashable {
    public var state: String
    public var step: String?
    public var n: Int?
    public var of: Int?
    public var ev: String?
    public var pct: Int?
    public var ask: String?
    public init(state: String, step: String? = nil, n: Int? = nil, of: Int? = nil, ev: String? = nil, pct: Int? = nil, ask: String? = nil) {
        self.state = state; self.step = step; self.n = n; self.of = of; self.ev = ev; self.pct = pct; self.ask = ask
    }
}

public struct InboxResult: Codable, Sendable, Hashable {
    public var state: String
    public var more: Bool?
    public init(state: String, more: Bool? = nil) { self.state = state; self.more = more }
}

public struct InboxRange: Codable, Sendable, Hashable {
    public var min: Int
    public var max: Int
    public init(min: Int, max: Int) { self.min = min; self.max = max }
}

public struct InboxQOption: Codable, Sendable, Hashable {
    public var label: String
    public var desc: String?
    public init(label: String, desc: String? = nil) { self.label = label; self.desc = desc }
}

public struct InboxQuestion: Codable, Sendable, Hashable {
    public var text: String
    public var header: String?
    public var options: [InboxQOption]?
    public var multi: Bool?
    public var free: Int?
    public init(text: String, header: String? = nil, options: [InboxQOption]? = nil, multi: Bool? = nil, free: Int? = nil) {
        self.text = text; self.header = header; self.options = options; self.multi = multi; self.free = free
    }
}

public struct InboxAsk: Codable, Sendable, Hashable {
    public var type: String
    public var risk: Int
    public var kind: String?
    public var category: String?
    public var expires: Int64
    public var options: [String]
    public var deny: Int
    public var scopes: [String]?
    public var reason: String?
    public var detail: String?
    public var preview: String?
    public var form: String?
    public var free: Int?
    public var multi: InboxRange?
    public var questions: [InboxQuestion]?
    public var `default`: Int?
    public var src: String?
    public var quiet: Bool?

    public init(type: String, risk: Int, kind: String? = nil, category: String? = nil, expires: Int64, options: [String], deny: Int, scopes: [String]? = nil,
                reason: String? = nil, detail: String? = nil, preview: String? = nil, form: String? = nil, free: Int? = nil, multi: InboxRange? = nil,
                questions: [InboxQuestion]? = nil, src: String? = nil) {
        self.type = type; self.risk = risk; self.kind = kind; self.category = category; self.expires = expires; self.options = options; self.deny = deny
        self.scopes = scopes; self.reason = reason; self.detail = detail; self.preview = preview; self.form = form; self.free = free; self.multi = multi
        self.questions = questions; self.src = src
    }

    public static let approval = "approval", choice = "choice", context = "context"
    /// Forms of 1.1. `confirm` and `plan` are approvals; the others are choices.
    public static let formConfirm = "confirm", formPlan = "plan", formQuestion = "question", formMulti = "multi", formQuestions = "questions",
                      formElicitation = "elicitation"

    /// High risk: risk 2, or raw private content leaving the owner (`p0raw`), whatever the stated risk.
    public var isHighRisk: Bool { risk >= 2 || kind == "p0raw" }
    /// An approval (including a confirmation and a plan) goes to the pending tray as `approval`; everything else is a question
    /// (`clarify`): choices, multi-selects, questions in free text, several questions.
    public var isApproval: Bool { type == Self.approval }
    public var freeBytes: Int { max(0, free ?? 0) }
}

public struct InboxAnswer: Codable, Sendable, Hashable {
    public var choice: Int?
    public var scope: String?
    public var until: Int64?
    public var hold: Bool?
    public var auth: String?
    public var text: String?
    public var choices: [Int]?
    public var values: [[String]]?
    public var via: String?
    public init(choice: Int? = nil, scope: String? = nil, until: Int64? = nil, hold: Bool? = nil, auth: String? = nil, text: String? = nil,
                choices: [Int]? = nil, values: [[String]]? = nil, via: String? = nil) {
        self.choice = choice; self.scope = scope; self.until = until; self.hold = hold; self.auth = auth; self.text = text
        self.choices = choices; self.values = values; self.via = via
    }
}

public struct InboxClose: Codable, Sendable, Hashable {
    public var reason: String
    public var by: String?
    public var choice: Int?
    public init(reason: String, by: String? = nil, choice: Int? = nil) { self.reason = reason; self.by = by; self.choice = choice }
}

/// The argument object of `message.send/1`, in both directions.
public struct InboxMessage: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: String
    public var at: Int64
    public var text: String?
    public var replyTo: String?
    public var thread: String?
    public var agent: String?
    public var pri: Int?
    public var title: String?
    public var task: InboxTaskObject?
    public var status: InboxStatus?
    public var result: InboxResult?
    public var ask: InboxAsk?
    public var answer: InboxAnswer?
    public var close: InboxClose?
    /// Contract 1.2 (feature `resume`): an owner's text to a session's latest turn that may continue the session when the turn has ended.
    public var resume: Bool?

    enum CodingKeys: String, CodingKey {
        case id, kind, at, text, thread, agent, pri, title, task, status, result, ask, answer, close, resume
        case replyTo = "reply_to"
    }

    public init(id: String, kind: String, at: Int64, text: String? = nil, replyTo: String? = nil, thread: String? = nil, agent: String? = nil,
                pri: Int? = nil, title: String? = nil, task: InboxTaskObject? = nil, status: InboxStatus? = nil, result: InboxResult? = nil,
                ask: InboxAsk? = nil, answer: InboxAnswer? = nil, close: InboxClose? = nil, resume: Bool? = nil) {
        self.id = id; self.kind = kind; self.at = at; self.text = text; self.replyTo = replyTo; self.thread = thread; self.agent = agent
        self.pri = pri; self.title = title; self.task = task; self.status = status; self.result = result; self.ask = ask; self.answer = answer; self.close = close
        self.resume = resume
    }

    /// Priority: 0 silent (stored only), 1 normal (the default), 2 urgent.
    public var priority: Int { pri ?? 1 }
}

/// Message kinds.
public enum InboxKind {
    public static let text = "text", notice = "notice", task = "task", answer = "answer", ask = "ask", status = "status", result = "result",
                      close = "close", quick = "quick", voice = "voice", read = "read"
}

/// The provider's answer to `message.send/1`.
public struct InboxAck: Codable, Sendable, Hashable {
    public var id: String
    public var state: String
    public var task: String?
    public var accepted: Bool?
    public var reason: String?
    public var by: String?
    public var choice: Int?
    /// Contract 1.2: the text continued an ended session (`resume`). `task` stays a state word (`accepted`); `task_id` is the new
    /// turn's task id when the Inbox saw it start within its wait (10 s), absent otherwise.
    public var resumed: Bool?
    public var taskID: String?
    enum CodingKeys: String, CodingKey { case id, state, task, accepted, reason, by, choice, resumed, taskID = "task_id" }
    public init(id: String, state: String = "delivered", task: String? = nil, accepted: Bool? = nil, reason: String? = nil, by: String? = nil, choice: Int? = nil,
                resumed: Bool? = nil, taskID: String? = nil) {
        self.id = id; self.state = state; self.task = task; self.accepted = accepted; self.reason = reason; self.by = by; self.choice = choice
        self.resumed = resumed; self.taskID = taskID
    }

    /// The task id of the turn a resumed session started (`task_id`); nil when it did not start within the Inbox's wait.
    public var resumedTurn: String? { taskID.flatMap { $0.isEmpty ? nil : $0 } }
}

/// Reasons of refusal in an acknowledgement or a query (contract 1.0 to 1.2).
public enum InboxReason {
    public static let closed = "closed", expired = "expired", notOwner = "not_owner", needsHold = "needs_hold", scopeNotAllowed = "scope_not_allowed",
                      badChoice = "bad_choice", unknown = "unknown_request", remoteSurface = "remote_surface", textRequired = "text_required",
                      badValues = "bad_values", textTooLong = "text_too_long", taskEnded = "task_ended"
    /// Contract 1.2: sessions, transcripts and resume.
    public static let unknownSession = "unknown_session", transcriptOff = "transcript_off", transcriptGone = "transcript_gone",
                      resumeOff = "resume_off", sessionBusy = "session_busy",
                      /// The switch `sessions` is off for this device.
                      sessionsOff = "sessions_off",
                      /// The device did not declare the feature the operation needs, or the Inbox predates the operation.
                      badOp = "bad_op",
                      /// `claude` could not be started for a resume.
                      noAgent = "no_agent"
    /// Contract 1.3: starting work in a project and waiting reads.
    public static let unknownProject = "unknown_project", unknownRole = "unknown_role", waitLimit = "wait_limit", badQuery = "bad_query",
                      duplicate = "duplicate",
                      /// The phone's own refusal (nothing is sent): the computer does not offer what the operation needs.
                      notSupported = "not_supported"
}

// MARK: Queries

/// The argument object of `inbox.query/1`.
public struct InboxQuery: Codable, Sendable, Hashable {
    public var op: String
    public var id: String?
    public var state: String?
    public var since: Int64?
    public var limit: Int?
    public var contract: String?
    public var features: [String]?
    public var name: String?
    /// Contract 1.2: the session of `transcript` and `entry`, the exclusive bounds of a page (`before`, `after`: turn numbers for
    /// `session`, transcript `seq` for `transcript`; never both), and the entry of `entry`.
    public var session: String?
    public var before: Int64?
    public var after: Int64?
    public var seq: Int64?
    /// Contract 1.3 (feature `live`): the cursor of `transcript`, `session` and `sessions`. It travels as `since` (an object), in place
    /// of the number, which every other query keeps.
    public var cursor: InboxCursor?
    /// Contract 1.3: hold the query up to this many seconds (at most 15) until something changes after `cursor` (`wait_s`).
    public var waitS: Int?
    /// Contract 1.3 (feature `subtasks`): `sessions` lists only sessions without a parent.
    public var roots: Bool?
    /// Contract 1.3 (feature `presence`): whether the owner sees the app, what it shows (a task id or a session key; empty for an
    /// overview), and the phone's own time.
    public var visible: Bool?
    public var focus: String?
    public var at: Int64?
    /// ANet Inbox 0.4.1 (feature `ring`): the ring declaration of `hello`.
    public var ring: InboxRingDecl?
    public init(op: String, id: String? = nil, state: String? = nil, since: Int64? = nil, limit: Int? = nil, contract: String? = nil, features: [String]? = nil, name: String? = nil,
                session: String? = nil, before: Int64? = nil, after: Int64? = nil, seq: Int64? = nil,
                cursor: InboxCursor? = nil, waitS: Int? = nil, roots: Bool? = nil, visible: Bool? = nil, focus: String? = nil, at: Int64? = nil, ring: InboxRingDecl? = nil) {
        self.op = op; self.id = id; self.state = state; self.since = since; self.limit = limit; self.contract = contract; self.features = features; self.name = name
        self.session = session; self.before = before; self.after = after; self.seq = seq
        self.cursor = cursor; self.waitS = waitS; self.roots = roots; self.visible = visible; self.focus = focus; self.at = at; self.ring = ring
    }

    enum CodingKeys: String, CodingKey {
        case op, id, state, since, limit, contract, features, name, session, before, after, seq, roots, visible, focus, at, ring
        case waitS = "wait_s"
    }

    /// `since` is read as a number or, in 1.3, as a cursor object.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        op = try c.decode(String.self, forKey: .op)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        state = try c.decodeIfPresent(String.self, forKey: .state)
        since = try? c.decodeIfPresent(Int64.self, forKey: .since)
        cursor = try? c.decodeIfPresent(InboxCursor.self, forKey: .since)
        limit = try c.decodeIfPresent(Int.self, forKey: .limit)
        contract = try c.decodeIfPresent(String.self, forKey: .contract)
        features = try c.decodeIfPresent([String].self, forKey: .features)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        session = try c.decodeIfPresent(String.self, forKey: .session)
        before = try c.decodeIfPresent(Int64.self, forKey: .before)
        after = try c.decodeIfPresent(Int64.self, forKey: .after)
        seq = try c.decodeIfPresent(Int64.self, forKey: .seq)
        waitS = try c.decodeIfPresent(Int.self, forKey: .waitS)
        roots = try c.decodeIfPresent(Bool.self, forKey: .roots)
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible)
        focus = try c.decodeIfPresent(String.self, forKey: .focus)
        at = try c.decodeIfPresent(Int64.self, forKey: .at)
        ring = try? c.decodeIfPresent(InboxRingDecl.self, forKey: .ring)
    }

    /// Only the members that are set; `since` is the cursor object when there is one, else the number.
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(op, forKey: .op)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encodeIfPresent(state, forKey: .state)
        if let cursor { try c.encode(cursor, forKey: .since) } else { try c.encodeIfPresent(since, forKey: .since) }
        try c.encodeIfPresent(limit, forKey: .limit)
        try c.encodeIfPresent(contract, forKey: .contract)
        try c.encodeIfPresent(features, forKey: .features)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(session, forKey: .session)
        try c.encodeIfPresent(before, forKey: .before)
        try c.encodeIfPresent(after, forKey: .after)
        try c.encodeIfPresent(seq, forKey: .seq)
        try c.encodeIfPresent(waitS, forKey: .waitS)
        try c.encodeIfPresent(roots, forKey: .roots)
        try c.encodeIfPresent(visible, forKey: .visible)
        try c.encodeIfPresent(focus, forKey: .focus)
        try c.encodeIfPresent(at, forKey: .at)
        try c.encodeIfPresent(ring, forKey: .ring)
    }
    public static func sync(since: Int64) -> InboxQuery { InboxQuery(op: "sync", since: since) }
    /// `hello`: the contract, the features and the name; with `ring`, the feature `ring` and its declaration (without it, an Inbox of
    /// 0.4.1 deletes any declaration it stored for this phone).
    public static func hello(name: String, ring: InboxRingDecl? = nil) -> InboxQuery {
        InboxQuery(op: "hello", contract: InboxWire.contract, features: InboxWire.phoneFeatures + (ring == nil ? [] : [InboxWire.featRing]), name: name, ring: ring)
    }
    /// `sessions`: `open`, `recent` (updated within 7 days) or `all`, newest `updated` first.
    public static func sessions(state: String = "recent", limit: Int = 50) -> InboxQuery { InboxQuery(op: "sessions", state: state, limit: limit) }
    /// `session`: the session and its turns, newest first, below turn `before` (nil: the newest).
    public static func session(_ id: String, before: Int? = nil, limit: Int = 20) -> InboxQuery {
        InboxQuery(op: "session", id: id, limit: limit, before: before.map(Int64.init))
    }
    /// `transcript`: the newest page, or the page before or after a `seq` (exclusive; never both).
    public static func transcript(_ session: String, before: Int64? = nil, after: Int64? = nil, limit: Int = 100) -> InboxQuery {
        InboxQuery(op: "transcript", limit: min(limit, 100), session: session, before: after == nil ? before : nil, after: after)
    }
    /// `entry`: one tool entry in full.
    public static func entry(_ session: String, seq: Int64) -> InboxQuery { InboxQuery(op: "entry", session: session, seq: seq) }

    // MARK: Contract 1.3

    /// A waiting time as the contract takes it: 1 to 15 seconds, or none.
    static func wait(_ s: Int?) -> Int? {
        guard let s, s > 0 else { return nil }
        return min(s, InboxWire.maxWaitS)
    }
    /// `transcript` with a cursor: what changed after it (entries added or changed, the `seq` of entries removed), waiting up to `wait`
    /// seconds for a change. Never with `before` or `after`.
    public static func transcript(_ session: String, since cursor: InboxCursor, wait: Int? = nil, limit: Int = 100) -> InboxQuery {
        InboxQuery(op: "transcript", limit: min(limit, 100), session: session, cursor: cursor, waitS: Self.wait(wait))
    }
    /// `session` with the session's cursor: the session and its newest turns once the cursor differs, waiting up to `wait` seconds.
    public static func session(_ id: String, since cursor: InboxCursor, wait: Int? = nil, limit: Int = 20) -> InboxQuery {
        InboxQuery(op: "session", id: id, limit: limit, cursor: cursor, waitS: Self.wait(wait))
    }
    /// `sessions` with the list's cursor (the list as a whole once it differs, waiting up to `wait` seconds); `roots`: only sessions
    /// without a parent.
    public static func sessions(state: String = "recent", limit: Int = 50, since cursor: InboxCursor?, wait: Int? = nil, roots: Bool? = nil) -> InboxQuery {
        InboxQuery(op: "sessions", state: state, limit: limit, cursor: cursor, waitS: cursor == nil ? nil : Self.wait(wait), roots: roots)
    }
    /// `presence`: whether the owner sees the app and what it shows (a task id or a session key of that Inbox; "" for an overview).
    public static func presence(visible: Bool, focus: String, at: Int64) -> InboxQuery {
        InboxQuery(op: "presence", visible: visible, focus: focus, at: at)
    }
    /// `projects`: the projects and agent roles a task may be started in (feature `start`).
    public static let projects = InboxQuery(op: "projects")
    /// `devices` (contract 1.0): the device group, for the ANet tab.
    public static let devices = InboxQuery(op: "devices")
}

/// The answer to op `sync`. Messages the phone cannot read are skipped (and acknowledged with the cursor like the others).
public struct InboxSyncReply: Decodable, Sendable {
    public var messages: [InboxMessage]
    public var cursor: Int64
    public var more: Bool
    /// Entries that did not decode as a message.
    public var unreadable = 0
    /// ANet Inbox 0.4.1: the state of this phone's rings, for a phone that declared `ring`.
    public var ring: InboxRingReport?

    enum CodingKeys: String, CodingKey { case messages, cursor, more, ring }
    private struct Lenient: Decodable {
        let m: InboxMessage?
        init(from d: Decoder) throws { m = try? InboxMessage(from: d) }
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent([Lenient].self, forKey: .messages) ?? []
        messages = raw.compactMap(\.m)
        unreadable = raw.count - messages.count
        cursor = try c.decodeIfPresent(Int64.self, forKey: .cursor) ?? 0
        more = try c.decodeIfPresent(Bool.self, forKey: .more) ?? false
        ring = try? c.decodeIfPresent(InboxRingReport.self, forKey: .ring)
    }
    public init(messages: [InboxMessage], cursor: Int64, more: Bool, ring: InboxRingReport? = nil) {
        self.messages = messages; self.cursor = cursor; self.more = more; self.ring = ring
    }
}

/// What an Inbox says about itself (`hello`, `inbox.pair/1`).
public struct InboxInfo: Codable, Sendable, Hashable {
    public var aid: String
    public var name: String
    public var version: String?
    public var contract: String?
    public var features: [String]?
    public init(aid: String, name: String, version: String? = nil, contract: String? = nil, features: [String]? = nil) {
        self.aid = aid; self.name = name; self.version = version; self.contract = contract; self.features = features
    }
}

public struct InboxHelloReply: Codable, Sendable, Hashable {
    public var inbox: InboxInfo
    public var time: Int64?
    /// ANet Inbox 0.4.1: the state of the ring declaration, when this `hello` declared `ring`.
    public var ring: InboxRingReport?
    public init(inbox: InboxInfo, time: Int64? = nil, ring: InboxRingReport? = nil) { self.inbox = inbox; self.time = time; self.ring = ring }
    enum CodingKeys: String, CodingKey { case inbox, time, ring }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        inbox = try c.decode(InboxInfo.self, forKey: .inbox)
        time = try? c.decodeIfPresent(Int64.self, forKey: .time)
        ring = try? c.decodeIfPresent(InboxRingReport.self, forKey: .ring)
    }
}

/// A task as op `tasks` lists it.
public struct InboxTaskInfo: Codable, Sendable, Hashable {
    public var id: String
    public var thread: String
    public var title: String
    public var text: String?
    public var state: String
    public var app: String?
    public var agent: String?
    public var from: String?
    public var after: String?
    public var created: Int64
    public var updated: Int64
    public var progress: InboxStatus?
    public var result: String?
    public var waiting: [String]?
    /// Contract 1.2, when the Inbox lists them: the session and the turn.
    public var session: String?
    public var turn: Int?
}

/// One task with what belongs to it (op `task`).
public struct InboxTaskDetail: Decodable, Sendable {
    public struct Stored: Decodable, Sendable { public var dir: String; public var received: Int64?; public var message: InboxMessage? }
    public struct Input: Decodable, Sendable { public var id: String; public var text: String; public var at: Int64; public var from: String? }
    public var task: InboxTaskInfo
    public var messages: [Stored]
    public var asks: [InboxMessage]
    public var inputs: [Input]

    enum CodingKeys: String, CodingKey { case task, messages, asks, inputs }
    private struct LenientStored: Decodable {
        let s: Stored?
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            let m = try? c.decode(InboxMessage.self, forKey: .message)
            s = Stored(dir: (try? c.decode(String.self, forKey: .dir)) ?? "", received: try? c.decode(Int64.self, forKey: .received), message: m)
        }
        enum K: String, CodingKey { case dir, received, message }
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        task = try c.decode(InboxTaskInfo.self, forKey: .task)
        messages = (try c.decodeIfPresent([LenientStored].self, forKey: .messages) ?? []).compactMap(\.s)
        asks = (try? c.decodeIfPresent([InboxMessage].self, forKey: .asks)) ?? []
        inputs = (try? c.decodeIfPresent([Input].self, forKey: .inputs)) ?? []
    }
}

// MARK: Sessions, turns and transcripts (contract 1.2)

/// What a session's row says about its latest activity: previews of the last prompt and reply (at most 300 bytes each), the current
/// step (`n/of text`), the tool now running in an open turn (`Name: label`, at most 120 bytes), and when.
public struct InboxSessionLast: Codable, Sendable, Hashable {
    public var prompt: String?
    public var reply: String?
    public var step: String?
    public var tool: String?
    public var at: Int64?
    public init(prompt: String? = nil, reply: String? = nil, step: String? = nil, tool: String? = nil, at: Int64? = nil) {
        self.prompt = prompt; self.reply = reply; self.step = step; self.tool = tool; self.at = at
    }
}

/// A session as `sessions` and `session` describe it. `state`: `working` while a turn is open, `waiting` while a request is open,
/// `idle` after the last turn ended, `ended` after the agent's `SessionEnd`. `transcript`: this phone may call `transcript` for it now.
/// `resumable`: a text with `resume` would continue it now.
public struct InboxSessionInfo: Codable, Sendable, Hashable {
    public var id: String
    public var thread: String?
    public var app: String?
    public var agent: String?
    public var host: String?
    public var label: String?
    public var title: String?
    public var state: String
    public var started: Int64?
    public var updated: Int64?
    public var turns: Int?
    /// The latest turn's task id.
    public var task: String?
    public var waiting: [String]?
    public var last: InboxSessionLast?
    public var transcript: Bool?
    public var resumable: Bool?
    /// Contract 1.3 (feature `subtasks`): the session key of the parent session, the global reference of this session
    /// (`<computer AID>/<session key>`), and the subtasks by state with their open requests.
    public var parent: String?
    public var ref: String?
    public var children: InboxChildren?
    /// Contract 1.3 (feature `live`): the session's revision in the answer of `sessions` (it moves with every change of the session).
    public var rev: Int64?
    public init(id: String, thread: String? = nil, app: String? = nil, agent: String? = nil, host: String? = nil, label: String? = nil, title: String? = nil,
                state: String, started: Int64? = nil, updated: Int64? = nil, turns: Int? = nil, task: String? = nil, waiting: [String]? = nil,
                last: InboxSessionLast? = nil, transcript: Bool? = nil, resumable: Bool? = nil,
                parent: String? = nil, ref: String? = nil, children: InboxChildren? = nil, rev: Int64? = nil) {
        self.id = id; self.thread = thread; self.app = app; self.agent = agent; self.host = host; self.label = label; self.title = title; self.state = state
        self.started = started; self.updated = updated; self.turns = turns; self.task = task; self.waiting = waiting; self.last = last
        self.transcript = transcript; self.resumable = resumable
        self.parent = parent; self.ref = ref; self.children = children; self.rev = rev
    }

    public static let working = "working", waiting = "waiting", idle = "idle", ended = "ended"

    /// A subtask of another session (contract 1.3): rule M6 lists it inside its parent, never as a task of its own.
    public var isSubtask: Bool { InboxMapping.nonEmpty(parent) != nil }

    enum CodingKeys: String, CodingKey {
        case id, thread, app, agent, host, label, title, state, started, updated, turns, task, waiting, last, transcript, resumable, parent, ref, children, rev
    }
    /// `id` and `state` are required; every other member is read when it has the expected type (a flat `session` answer carries the
    /// turn list under `turns`, where the session object has their count).
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        state = try c.decode(String.self, forKey: .state)
        thread = try? c.decodeIfPresent(String.self, forKey: .thread)
        app = try? c.decodeIfPresent(String.self, forKey: .app)
        agent = try? c.decodeIfPresent(String.self, forKey: .agent)
        host = try? c.decodeIfPresent(String.self, forKey: .host)
        label = try? c.decodeIfPresent(String.self, forKey: .label)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        started = try? c.decodeIfPresent(Int64.self, forKey: .started)
        updated = try? c.decodeIfPresent(Int64.self, forKey: .updated)
        turns = try? c.decodeIfPresent(Int.self, forKey: .turns)
        task = try? c.decodeIfPresent(String.self, forKey: .task)
        waiting = try? c.decodeIfPresent([String].self, forKey: .waiting)
        last = try? c.decodeIfPresent(InboxSessionLast.self, forKey: .last)
        transcript = try? c.decodeIfPresent(Bool.self, forKey: .transcript)
        resumable = try? c.decodeIfPresent(Bool.self, forKey: .resumable)
        parent = try? c.decodeIfPresent(String.self, forKey: .parent)
        ref = try? c.decodeIfPresent(String.self, forKey: .ref)
        children = try? c.decodeIfPresent(InboxChildren.self, forKey: .children)
        rev = try? c.decodeIfPresent(Int64.self, forKey: .rev)
    }
}

/// One turn of a session (`session`): its task, ordinal, title, prompt and origin, state and times, result (at most 1500 bytes) and
/// milestones. `steps` is read leniently: each step a string, or an object with `step` (and `n`, `of`) or `title`.
public struct InboxTurnInfo: Codable, Sendable, Hashable {
    public var task: String
    public var n: Int?
    public var title: String?
    public var prompt: String?
    public var origin: String?
    public var state: String?
    public var started: Int64?
    public var ended: Int64?
    public var result: String?
    public var steps: [String]?
    public var waiting: [String]?

    public init(task: String, n: Int? = nil, title: String? = nil, prompt: String? = nil, origin: String? = nil, state: String? = nil, started: Int64? = nil,
                ended: Int64? = nil, result: String? = nil, steps: [String]? = nil, waiting: [String]? = nil) {
        self.task = task; self.n = n; self.title = title; self.prompt = prompt; self.origin = origin; self.state = state; self.started = started
        self.ended = ended; self.result = result; self.steps = steps; self.waiting = waiting
    }

    enum CodingKeys: String, CodingKey { case task, n, title, prompt, origin, state, started, ended, result, steps, waiting }
    private struct Step: Decodable {
        let text: String?
        init(from d: Decoder) throws {
            if let s = try? d.singleValueContainer().decode(String.self) { text = s; return }
            let c = try d.container(keyedBy: K.self)
            let t = (try? c.decode(String.self, forKey: .step)) ?? (try? c.decode(String.self, forKey: .title)) ?? (try? c.decode(String.self, forKey: .text))
            if let t, let n = try? c.decode(Int.self, forKey: .n), let of = try? c.decode(Int.self, forKey: .of), of > 0 { text = "\(t) (\(n)/\(of))" } else { text = t }
        }
        enum K: String, CodingKey { case step, title, text, n, of }
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        task = try c.decode(String.self, forKey: .task)
        n = try? c.decodeIfPresent(Int.self, forKey: .n)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        prompt = try? c.decodeIfPresent(String.self, forKey: .prompt)
        origin = try? c.decodeIfPresent(String.self, forKey: .origin)
        state = try? c.decodeIfPresent(String.self, forKey: .state)
        started = try? c.decodeIfPresent(Int64.self, forKey: .started)
        ended = try? c.decodeIfPresent(Int64.self, forKey: .ended)
        result = try? c.decodeIfPresent(String.self, forKey: .result)
        steps = (try? c.decodeIfPresent([Step].self, forKey: .steps))?.compactMap(\.text)
        waiting = try? c.decodeIfPresent([String].self, forKey: .waiting)
    }
}

/// The answer to `sessions`. A session the phone cannot read is skipped.
public struct InboxSessionsReply: Decodable, Sendable {
    public var sessions: [InboxSessionInfo]
    public var more: Bool
    /// Contract 1.3 (feature `live`): the cursor of the list.
    public var epoch: String?
    public var rev: Int64?
    enum CodingKeys: String, CodingKey { case sessions, more, epoch, rev }
    private struct Lenient: Decodable { let s: InboxSessionInfo?; init(from d: Decoder) throws { s = try? InboxSessionInfo(from: d) } }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        sessions = (try c.decodeIfPresent([Lenient].self, forKey: .sessions) ?? []).compactMap(\.s)
        more = (try? c.decodeIfPresent(Bool.self, forKey: .more)) ?? false
        epoch = try? c.decodeIfPresent(String.self, forKey: .epoch)
        rev = try? c.decodeIfPresent(Int64.self, forKey: .rev)
    }
    /// The list's cursor, when the answer has one.
    public var cursor: InboxCursor? { InboxCursor.from(epoch: epoch, rev: rev) }
}

/// The answer to `session`: the session object (under `session`, or the answer itself) and its turns, newest first; `more` when older
/// turns exist.
public struct InboxSessionReply: Decodable, Sendable {
    public var session: InboxSessionInfo
    public var turns: [InboxTurnInfo]
    public var more: Bool
    /// Contract 1.3 (feature `live`): the session's cursor.
    public var epoch: String?
    public var rev: Int64?
    /// The session's cursor, when the answer has one.
    public var cursor: InboxCursor? { InboxCursor.from(epoch: epoch, rev: rev) }
    enum CodingKeys: String, CodingKey { case session, turns, more, epoch, rev }
    private struct Lenient: Decodable { let t: InboxTurnInfo?; init(from d: Decoder) throws { t = try? InboxTurnInfo(from: d) } }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(InboxSessionInfo.self, forKey: .session) { session = s } else { session = try InboxSessionInfo(from: d) }
        turns = (try c.decodeIfPresent([Lenient].self, forKey: .turns) ?? []).compactMap(\.t)
        more = (try? c.decodeIfPresent(Bool.self, forKey: .more)) ?? false
        epoch = try? c.decodeIfPresent(String.self, forKey: .epoch)
        rev = try? c.decodeIfPresent(Int64.self, forKey: .rev)
    }
}

/// A tool call in the compact transcript: its name, the label derived from its input, and its state.
public struct InboxToolCall: Codable, Sendable, Hashable {
    public var id: String?
    public var name: String
    public var label: String?
    /// `running`, `done`, `error`, `denied`.
    public var state: String?
    public init(id: String? = nil, name: String, label: String? = nil, state: String? = nil) { self.id = id; self.name = name; self.label = label; self.state = state }
}

/// One entry of the compact transcript. `role`: `user` (the owner's text), `agent` (Claude's text), `tool` (a tool call), `event`
/// (injected text, by its short label). `sub`: subagent work, folded under its Task or Agent call. Thinking is never an entry.
public struct InboxTranscriptEntry: Codable, Sendable, Hashable, Identifiable {
    public var seq: Int64
    public var at: Int64?
    public var turn: Int?
    public var role: String
    public var text: String?
    public var cut: Bool?
    public var tool: InboxToolCall?
    public var sub: Bool?
    public var id: Int64 { seq }
    public init(seq: Int64, at: Int64? = nil, turn: Int? = nil, role: String, text: String? = nil, cut: Bool? = nil, tool: InboxToolCall? = nil, sub: Bool? = nil) {
        self.seq = seq; self.at = at; self.turn = turn; self.role = role; self.text = text; self.cut = cut; self.tool = tool; self.sub = sub
    }
    public static let user = "user", agent = "agent", toolRole = "tool", event = "event"
    public var isSub: Bool { sub ?? false }
}

/// The answer to `transcript`: entries oldest first within the page, the page's `seq` bounds, and `more` (older entries for a page read
/// with `before` or the newest page, newer ones for a page read with `after`). Entries of a role the phone does not know are dropped.
public struct InboxTranscriptPage: Decodable, Sendable {
    public var entries: [InboxTranscriptEntry]
    public var first: Int64?
    public var last: Int64?
    public var more: Bool
    /// Contract 1.3 (feature `live`): the transcript's cursor; with `since`, the `seq` of the entries removed after it, and `reset` when
    /// the cursor could not be followed (the entries are then the newest page, and `more` says that older entries exist). With `since`
    /// and no reset, `more` says that further changes follow.
    public var epoch: String?
    public var rev: Int64?
    public var removed: [Int64]
    public var reset: Bool
    /// The transcript's cursor, when the answer has one.
    public var cursor: InboxCursor? { InboxCursor.from(epoch: epoch, rev: rev) }
    enum CodingKeys: String, CodingKey { case entries, first, last, more, epoch, rev, removed, reset }
    private struct Lenient: Decodable { let e: InboxTranscriptEntry?; init(from d: Decoder) throws { e = try? InboxTranscriptEntry(from: d) } }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let known: Set<String> = [InboxTranscriptEntry.user, InboxTranscriptEntry.agent, InboxTranscriptEntry.toolRole, InboxTranscriptEntry.event]
        entries = (try c.decodeIfPresent([Lenient].self, forKey: .entries) ?? []).compactMap(\.e).filter { known.contains($0.role) }.sorted { $0.seq < $1.seq }
        first = (try? c.decodeIfPresent(Int64.self, forKey: .first)) ?? entries.first?.seq
        last = (try? c.decodeIfPresent(Int64.self, forKey: .last)) ?? entries.last?.seq
        more = (try? c.decodeIfPresent(Bool.self, forKey: .more)) ?? false
        epoch = try? c.decodeIfPresent(String.self, forKey: .epoch)
        rev = try? c.decodeIfPresent(Int64.self, forKey: .rev)
        removed = (try? c.decodeIfPresent([Int64].self, forKey: .removed)) ?? []
        reset = (try? c.decodeIfPresent(Bool.self, forKey: .reset)) ?? false
    }
    public init(entries: [InboxTranscriptEntry], first: Int64?, last: Int64?, more: Bool, epoch: String? = nil, rev: Int64? = nil, removed: [Int64] = [],
                reset: Bool = false) {
        self.entries = entries; self.first = first; self.last = last; self.more = more
        self.epoch = epoch; self.rev = rev; self.removed = removed; self.reset = reset
    }
}

/// One tool entry in full (`entry`): its input (masked, at most 16 KiB), a unified diff for Edit, MultiEdit and Write, and the output
/// only when the Inbox's `transcripts_tool_output` switch is on. An input or output that is JSON rather than text is shown as JSON.
public struct InboxEntryDetail: Codable, Sendable, Hashable {
    public var seq: Int64
    public var tool: InboxToolCall?
    public var input: String?
    public var diff: String?
    public var output: String?
    /// The entry's own text was shortened (the transcript entry's `cut`).
    public var cut: Bool?
    /// Which part the Inbox shortened (`input_cut`, `diff_cut`, `output_cut`).
    public var inputCut: Bool?
    public var diffCut: Bool?
    public var outputCut: Bool?
    public init(seq: Int64, tool: InboxToolCall? = nil, input: String? = nil, diff: String? = nil, output: String? = nil, cut: Bool? = nil,
                inputCut: Bool? = nil, diffCut: Bool? = nil, outputCut: Bool? = nil) {
        self.seq = seq; self.tool = tool; self.input = input; self.diff = diff; self.output = output; self.cut = cut
        self.inputCut = inputCut; self.diffCut = diffCut; self.outputCut = outputCut
    }

    /// A tool's input or output as the phone shows it: JSON text pretty-printed (keys sorted), anything else as it came.
    public static func readable(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("{") || t.hasPrefix("["), let o = try? JSONSerialization.jsonObject(with: Data(t.utf8)),
              let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let out = String(data: d, encoding: .utf8) else { return s }
        return out
    }

    /// Reads an `entry` answer: flat (the transcript entry's members with `input`, `diff`, `output` and their `*_cut`, as the Inbox
    /// answers), or wrapped under `entry`.
    public static func parse(_ data: Data, seq: Int64) -> InboxEntryDetail? {
        guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let o = (top["entry"] as? [String: Any]) ?? top
        func text(_ v: Any?) -> String? {
            switch v {
            case let s as String: return s.isEmpty ? nil : s
            case let n as NSNumber: return n.stringValue
            case .some(let x) where JSONSerialization.isValidJSONObject(x):
                guard let d = try? JSONSerialization.data(withJSONObject: x, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
                return String(data: d, encoding: .utf8)
            default: return nil
            }
        }
        var tool: InboxToolCall?
        if let t = o["tool"] as? [String: Any], let name = t["name"] as? String {
            tool = InboxToolCall(id: t["id"] as? String, name: name, label: t["label"] as? String, state: t["state"] as? String)
        }
        let s = (o["seq"] as? NSNumber)?.int64Value ?? seq
        return InboxEntryDetail(seq: s, tool: tool, input: text(o["input"]), diff: text(o["diff"]), output: text(o["output"]), cut: o["cut"] as? Bool,
                                inputCut: o["input_cut"] as? Bool, diffCut: o["diff_cut"] as? Bool, outputCut: o["output_cut"] as? Bool)
    }
}

// MARK: Pairing

/// The pairing text an Inbox shows as text and QR code: `anet-inbox:1;aid=<Inbox AID>;code=<code>;name=<name>;exp=<Unix seconds>`.
public struct InboxPairText: Sendable, Hashable {
    public var aid: String
    public var code: String
    public var name: String
    public var exp: Int64

    public init(aid: String, code: String, name: String, exp: Int64) { self.aid = aid; self.code = InboxPairText.normalize(code); self.name = name; self.exp = exp }

    public static let prefix = "anet-inbox:1;"

    /// Whether `s` looks like a pairing text of an Inbox (the Pair drawer tells it apart from an `anethi://pair` invite).
    public static func matches(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(prefix) }

    public enum ParseError: Error, Equatable { case notInboxText, invalid }

    /// Go `ParsePairText`: the fields in any order; the AID a `b…` CID of at least 40 characters; the code 10 characters after
    /// normalising (spaces and dashes removed, upper case).
    public static func parse(_ s: String) throws -> InboxPairText {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix(prefix) else { throw ParseError.notInboxText }
        var aid = "", code = "", name = "", exp: Int64 = 0
        for field in t.dropFirst(prefix.count).split(separator: ";", omittingEmptySubsequences: false) {
            let kv = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let k = String(kv[0]), v = kv.count > 1 ? String(kv[1]) : ""
            switch k {
            case "aid": aid = v
            case "code": code = normalize(v)
            case "name": name = v
            case "exp": exp = Int64(v) ?? 0
            default: break
            }
        }
        guard aid.hasPrefix("b"), aid.count >= 40, code.count == 10 else { throw ParseError.invalid }
        return InboxPairText(aid: aid, code: code, name: String(name.prefix(64)), exp: exp)
    }

    /// Spaces and dashes removed, upper case (Go `NormalizeCode`).
    public static func normalize(_ code: String) -> String { code.uppercased().filter { $0 != " " && $0 != "-" } }

    /// Whether the pairing window the text names has closed. A text without a time never expires here; the Inbox decides.
    public func isExpired(now: Date) -> Bool { exp > 0 && Int64(now.timeIntervalSince1970) > exp }

    /// The proof for `inbox.pair/1`: HMAC-SHA256 keyed with the normalised code over `"anet-inbox-pair/1" 0x00 device AID 0x00 Inbox AID`,
    /// base64url without padding. The code itself never travels.
    public static func proof(code: String, deviceAID: String, inboxAID: String) -> String {
        var msg = Data("anet-inbox-pair/1".utf8)
        msg.append(0); msg.append(Data(deviceAID.utf8)); msg.append(0); msg.append(Data(inboxAID.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: Data(normalize(code).utf8)))
        return Data(mac).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// `inbox.pair/1`: `devices[0]` is the caller.
public struct InboxPairArgs: Codable, Sendable, Hashable {
    public struct Device: Codable, Sendable, Hashable {
        public var aid: String
        public var kind: String
        public var name: String
        public var features: [String]
        public var contract: String
    }
    public var proof: String
    public var devices: [Device]
    public static func phone(proof: String, aid: String, name: String) -> InboxPairArgs {
        InboxPairArgs(proof: proof, devices: [Device(aid: aid, kind: "phone", name: name, features: InboxWire.phoneFeatures, contract: InboxWire.contract)])
    }
}

public struct InboxPairReply: Codable, Sendable, Hashable {
    public var ok: Bool
    public var inbox: InboxInfo
}

// MARK: Identifiers

public enum InboxIDs {
    private static let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
    /// A message id of this phone: `m-` and 16 characters of lower-case base32 (80 random bits), like the Inbox's own ids.
    public static func newMessageID() -> String {
        var g = SystemRandomNumberGenerator()
        return "m-" + String((0..<16).map { _ in alphabet[Int(g.next() % 32)] })
    }
    /// A short stable key for one Inbox (its AID), used in local identifiers: 8 hex characters of SHA-256.
    public static func key(_ inboxAID: String) -> String {
        SHA256.hash(data: Data(inboxAID.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}
