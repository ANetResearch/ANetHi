import Foundation

// `InboxANetClient`: the phone as a pull device of one or more ANet Inboxes (design 6.2, phase 4 item 4.1). It is never called: on every
// wake it fetches what each Inbox queued for it (`inbox.query/1` op `sync`), applies it to the Vault, and answers with `message.send/1`
// (answers with `via`, the owner's texts to a task, a task's cancellation). Pairing is the Inbox's own (`anet-inbox:1;…` text and
// `inbox.pair/1` with the HMAC proof); `hello` declares contract 1.3 and the features. A transport failure is never shown as applied.
// Sessions, turns, transcripts and resume (contract 1.2) are in `InboxSessionClient.swift`; following a task on screen with waiting
// reads, and presence (contract 1.3), in `InboxLive.swift`; projects, starting work on a computer and the device group in
// `InboxStart.swift`.

/// How the client reaches an Inbox: capability calls through this phone's ANet node (`NodeInboxTransport`), or a fake in tests.
public protocol InboxTransport: Sendable {
    /// This phone's AID.
    func ownAID() async throws -> String
    /// Makes sure the Inbox's node can be called (adds it to the node's peers when it is not there; never lowers an existing role).
    func ensurePeer(aid: String, name: String) async throws
    /// One capability call: the provider's JSON answer by `deadline`. `background`: the call runs in a background wake.
    func call(_ inbox: String, capability: String, args: Data, deadline: Date, background: Bool) async throws -> Data
}

public enum InboxCallError: Error, Sendable, Equatable {
    /// The Inbox (or its node) refused the call; the reason code.
    case refused(String)
    /// No answer by the deadline. The call may still arrive: anything it did shows up in a later sync.
    case timedOut
    /// The node cannot call now (not joined, offline, no identity).
    case unavailable(String)
}

/// A local notification the client asks for (4.2). The text the person sees is the app's; this says only what kind of thing waits.
public struct InboxNotice: Sendable, Hashable {
    public enum Kind: String, Sendable { case approval, approvalHigh, question, result, message }
    /// The notification's identifier suffix: the request or the task it is about.
    public var ref: String
    public var kind: Kind
    public var agent: String?
    public var risk: Int
    /// Priority 2: a time-sensitive notification.
    public var urgent: Bool
    /// The request's one line, only when the owner switched previews on (the lock screen shows it).
    public var summary: String?
    /// A question that takes a free-text answer (form `question` or a plain choice with `free`): the notification can offer Reply.
    public var acceptsText: Bool
    /// The Inbox (its AID) and the message the notice is about; the request's form (`plan` offers no Allow from a notification).
    public var inbox: String?
    public var message: String?
    public var form: String?
    /// An approval whose `summary` is its whole request text, with no `detail` or `preview` beside it and not a plan: a banner that shows
    /// the summary shows everything the answer decides (design "Audible push" 3.4 and 4.3.6). Only then may a notification offer Allow.
    public var complete: Bool
    public init(ref: String, kind: Kind, agent: String?, risk: Int, urgent: Bool, summary: String?, acceptsText: Bool = false,
                inbox: String? = nil, message: String? = nil, form: String? = nil, complete: Bool = false) {
        self.ref = ref; self.kind = kind; self.agent = agent; self.risk = risk; self.urgent = urgent; self.summary = summary; self.acceptsText = acceptsText
        self.inbox = inbox; self.message = message; self.form = form; self.complete = complete
    }
}

public protocol InboxNotifying: Sendable {
    func post(_ n: InboxNotice) async
    /// The request was decided or expired, or the task was opened: its notifications go.
    func withdraw(refs: [String]) async
}

/// What a sync did (for the wake summary and tests).
public struct InboxSyncReport: Sendable, Equatable {
    public var inboxes = 0
    public var calls = 0
    public var received = 0
    public var applied = 0
    public var notified = 0
    public var errors: [String] = []
    public var stoppedByDeadline = false
    /// The Inboxes (their keys, `InboxIDs.key`) whose sync answered without an error and fetched everything waiting: what the phone
    /// knows of their requests and tasks is current as of this sync (failure banners are settled only then, design 4.3.6).
    public var synced: Set<String> = []
    public init() {}

    /// Adds a further pass of the same wake.
    public mutating func add(_ o: InboxSyncReport) {
        inboxes = max(inboxes, o.inboxes); calls += o.calls; received += o.received; applied += o.applied; notified += o.notified
        errors += o.errors; stoppedByDeadline = stoppedByDeadline || o.stoppedByDeadline; synced.formUnion(o.synced)
    }
}

/// The answer to an approval or a question.
public enum InboxResponse: Sendable, Hashable {
    /// Allow (an approval) with a scope; `until` for `timed`.
    case allow(scope: String, until: Int64?)
    /// The option that declines: Deny, Skip, Keep planning.
    case decline
    /// A question: one option, several options, free text, or per-question values.
    case choose(choice: Int?, choices: [Int]?, text: String?, values: [[String]]?)
}

public enum InboxAnswerOutcome: Sendable, Equatable {
    /// The Inbox took this answer.
    case accepted
    /// Already decided (by another device, or expired); the request now shows that.
    case closed(by: String?)
    /// Refused by the phone's own check or by the Inbox: the reason code.
    case refused(String)
    /// The answer did not reach the Inbox, or its acknowledgement did not come back: nothing is shown as decided.
    case unavailable
}

public enum InboxSayOutcome: Sendable, Equatable {
    /// Queued for the task's agent.
    case input
    /// The task had ended; the text started a follow-up task.
    case followUp
    /// Contract 1.2: the session had ended or was idle; the text continued it on its computer (`resume`). The new turn's task id when
    /// the Inbox saw the turn start in time.
    case resumed(String?)
    case refused(String)
    case unavailable
}

public actor InboxANetClient {
    public nonisolated let store: InboxVault
    public nonisolated var vault: Vault { store.vault }
    private let transport: any InboxTransport
    private let deviceName: @Sendable () -> String
    private let clock: @Sendable () -> Date
    var texts: InboxTexts
    private var notifier: (any InboxNotifying)?
    /// Whether notifications are wanted now (the switch is on and the app is not in front), and whether previews are on.
    private var notifyPolicy: @Sendable () async -> (notify: Bool, preview: Bool) = { (false, false) }
    private var onChange: (@Sendable ([Date]) -> Void)?
    private var lastPrune: Date?
    /// The session whose conversation (compact transcript) is on screen: the foreground sync polls it while it works (contract 1.2).
    var watched: String?
    /// The watched session was working at the last poll: one more page is fetched when its turn ends, so its last reply is not missed.
    var watchedWasWorking = false
    /// Contract 1.3: the session followed with waiting reads, the app's visibility, presence and the waiting reads in flight.
    var live = InboxLiveState()
    /// This phone's AID once asked (the device group marks this phone).
    var me: String?
    /// ANet Inbox 0.4.1: the app's side of rings (`InboxRingClient.swift`); nil: rings are never declared.
    var ringSource: (any InboxRingSource)?

    /// The phone's own refusal while Lock Hi is on (not an Inbox code; nothing is sent).
    public static let locked = "locked"
    /// Whether Lock Hi is on (`HiLock`: capture only, no instruction leaves the phone). Tests replace it (`setLockCheck`).
    var lockCheck: @Sendable () -> Bool = { HiLock.isOn }

    /// Per call (seconds): the longest a single call may wait for its answer.
    public static let callBudget: TimeInterval = 20
    /// A text that resumes a session waits longer: the Inbox answers once the new turn started, or after 10 s without its id.
    public static let resumeBudget: TimeInterval = 30
    /// Pairing waits longer: the computer may need to admit the phone's first message.
    public static let pairBudget: TimeInterval = 45

    public init(store: InboxVault, transport: any InboxTransport, texts: InboxTexts = InboxTexts(), deviceName: @escaping @Sendable () -> String = { "iPhone" },
                clock: @escaping @Sendable () -> Date = { Date() }, notifier: (any InboxNotifying)? = nil,
                notifyPolicy: (@Sendable () async -> (notify: Bool, preview: Bool))? = nil, ringSource: (any InboxRingSource)? = nil) {
        self.store = store; self.transport = transport; self.texts = texts; self.deviceName = deviceName; self.clock = clock
        self.notifier = notifier
        if let notifyPolicy { self.notifyPolicy = notifyPolicy }
        self.ringSource = ringSource
    }

    public func configure(texts: InboxTexts? = nil, notifier: (any InboxNotifying)? = nil,
                          notifyPolicy: (@Sendable () async -> (notify: Bool, preview: Bool))? = nil, onChange: (@Sendable ([Date]) -> Void)? = nil,
                          ringSource: (any InboxRingSource)? = nil) {
        if let texts { self.texts = texts }
        if let notifier { self.notifier = notifier }
        if let notifyPolicy { self.notifyPolicy = notifyPolicy }
        if let onChange { self.onChange = onChange }
        if let ringSource { self.ringSource = ringSource }
    }

    /// Paired with at least one Inbox. A synchronous read of the Vault.
    public nonisolated var isPaired: Bool { !store.peers().isEmpty }
    public nonisolated var peers: [InboxPeer] { store.peers() }

    // MARK: Calls

    func call<R: Decodable>(_ inbox: String, _ cap: String, _ args: some Encodable, deadline: Date, background: Bool, as: R.Type) async throws -> R {
        let data = try await callData(inbox, cap, args, deadline: deadline, background: background)
        do { return try JSONDecoder().decode(R.self, from: data) } catch { throw InboxCallError.refused("bad_answer") }
    }

    /// One call, its answer undecoded.
    func callData(_ inbox: String, _ cap: String, _ args: some Encodable, deadline: Date, background: Bool) async throws -> Data {
        let body = try JSONEncoder().encode(args)
        return try await transport.call(inbox, capability: cap, args: body, deadline: deadline, background: background)
    }

    func now() -> Date { clock() }
    var nowS: Int64 { Int64(clock().timeIntervalSince1970) }

    // MARK: Pairing

    public enum PairError: Error, Sendable, Equatable { case expired, refused(String), unavailable(String), timedOut }

    /// Pairs with the Inbox that showed `text` (its own path: `inbox.pair/1` with the HMAC proof; the code never travels), then declares
    /// contract 1.2 with `hello` and takes the requests and tasks that are already open, and the recent sessions.
    @discardableResult
    public func pair(_ text: InboxPairText) async throws -> InboxPeer {
        if text.isExpired(now: now()) { throw PairError.expired }
        do {
            let me = try await transport.ownAID()
            try await transport.ensurePeer(aid: text.aid, name: text.name)
            let args = InboxPairArgs.phone(proof: InboxPairText.proof(code: text.code, deviceAID: me, inboxAID: text.aid), aid: me, name: deviceName())
            let reply = try await call(text.aid, InboxWire.capPair, args, deadline: now().addingTimeInterval(Self.pairBudget), background: false, as: InboxPairReply.self)
            guard reply.ok else { throw PairError.refused("not_ok") }
            let name = InboxMapping.nonEmpty(reply.inbox.name) ?? InboxMapping.nonEmpty(text.name) ?? "ANet Inbox"
            // The pairing entry declared this phone's contract and features (`InboxPairArgs.phone`).
            let peer = InboxPeer(aid: text.aid, name: name, info: reply.inbox, cursor: store.peer(text.aid)?.cursor ?? 0, pairedAt: now(),
                                 declared: InboxWire.declaration)
            try store.put(peer)
            _ = try? await hello(text.aid)
            await seed(text.aid)
            restartListLive()
            changed([now()])
            return store.peer(text.aid) ?? peer
        } catch let e as InboxCallError {
            switch e {
            case .refused(let r): throw PairError.refused(r)
            case .timedOut: throw PairError.timedOut
            case .unavailable(let r): throw PairError.unavailable(r)
            }
        }
    }

    /// An Inbox that added this phone to its device group itself (ANet Local's one QR code, phase 4.3): no pairing call, only `hello`,
    /// then what was already open. A refused `hello` (`not_owner`: the phone is not in the group after all, for example after the Inbox's
    /// data was reset) gives the adoption up: an Inbox adopted here is forgotten again, and the error asks for a new pairing. A `hello`
    /// that gets no answer keeps the Inbox: ANet Local registered the phone with contract 1.1 and `pull`, so the next sync works.
    @discardableResult
    public func adopt(aid: String, name: String) async throws -> InboxPeer {
        let known = store.peer(aid) != nil
        do {
            try await transport.ensurePeer(aid: aid, name: name)
            let peer = store.peer(aid) ?? InboxPeer(aid: aid, name: InboxMapping.nonEmpty(name) ?? "ANet Inbox", pairedAt: now())
            try store.put(peer)
            do {
                try await hello(aid)
            } catch InboxCallError.refused(let reason) {
                if !known { try? store.remove(aid) }
                changed([now()])
                throw PairError.refused(reason)
            } catch {
                if var p = store.peer(aid) { p.lastError = "hello"; try? store.put(p) }
            }
            await seed(aid)
            restartListLive()
            changed([now()])
            return store.peer(aid) ?? peer
        } catch let e as InboxCallError {
            switch e {
            case .refused(let r): throw PairError.refused(r)
            case .timedOut: throw PairError.timedOut
            case .unavailable(let r): throw PairError.unavailable(r)
            }
        }
    }

    /// Declares contract 1.3, the features and the name (op `hello`); records what the Inbox says about itself and that it took this
    /// declaration. `deadline`: the caller's own (a sync's), when it is nearer than the call budget. A new declaration taken changes
    /// the features in effect, so the UI is told.
    ///
    /// ANet Inbox 0.4.1: while the phone wants rings from an Inbox that offers them, `hello` carries the ring declaration with a new
    /// sequence number, and the line recorded names its tag (`InboxWire.declaration(ringTag:)`); the answer's ring report is recorded.
    @discardableResult
    public func hello(_ aid: String, background: Bool = false, deadline: Date? = nil) async throws -> InboxInfo {
        let end = min(deadline ?? .distantFuture, now().addingTimeInterval(Self.callBudget))
        let (ring, line) = await helloRing(aid)
        let reply = try await call(aid, InboxWire.capQuery, InboxQuery.hello(name: deviceName(), ring: ring), deadline: end, background: background,
                                   as: InboxHelloReply.self)
        let before = store.peer(aid)
        if var p = before {
            p.info = reply.inbox; p.lastError = nil; p.declared = line
            var st = p.ring ?? InboxRingState()
            st.helloAt = now()
            p.ring = st
            try? store.put(p)
        }
        if ringSource != nil, before != nil { await noteRing(aid, ring == nil ? nil : reply.ring, wanted: ring?.tag) }
        if let before, before.declared != line || before.info != reply.inbox { changed([now()]) }
        return reply.inbox
    }

    /// The refusals of `hello` that come from the Inbox itself and stand for this declaration: the contract or the limits declared are
    /// not taken, the phone is not in the owner's group, or the Inbox predates the operation. Any other refusal (the node's own, such as
    /// `no_answer` or `failed`, or an answer that could not be read) says nothing about the declaration.
    static let permanentHelloRefusals: Set<String> = ["bad_contract", "bad_limits", InboxReason.notOwner, InboxReason.badOp]

    /// An Inbox that has not taken this phone's current declaration (paired before an update of the app) is told it with `hello`, so
    /// that the features of the new contract come into effect there. A refusal by the Inbox is recorded and not repeated for this
    /// declaration (with rings, until the 24 h backstop); a call without an answer, or a failure of the node, is tried again at the
    /// next sync.
    /// Also when the declaration this phone wants there changed (a ring secret or URL, rings wanted or no longer wanted), and, with
    /// rings, at the 24 h backstop. Returns whether `hello` was sent.
    @discardableResult
    func redeclareIfNeeded(_ aid: String, background: Bool, deadline: Date? = nil) async -> Bool {
        guard let p = store.peer(aid) else { return false }
        let want = await wantedDeclaration(p)
        guard (p.declared != want && p.declared != "refused " + want) || ringBackstopDue(p) else { return false }
        do {
            try await hello(aid, background: background, deadline: deadline)
        } catch InboxCallError.refused(let code) where Self.permanentHelloRefusals.contains(code) {
            // The attempt counts for the 24 h backstop too: an Inbox that refuses `hello` (an older contract, not the owner's group) is
            // not asked again at every sync.
            if var q = store.peer(aid) {
                q.declared = "refused " + want
                var st = q.ring ?? InboxRingState()
                st.helloAt = now()
                q.ring = st
                try? store.put(q)
            }
            changed([now()])
        } catch {}
        return true
    }

    /// This phone's AID (asked of the transport once).
    func selfAID() async -> String? {
        if let me { return me }
        me = try? await transport.ownAID()
        return me
    }

    /// Forgets an Inbox on this phone, with its tasks, requests and conversations. The Inbox keeps the phone in its group until the owner
    /// removes it there (`anet-inbox devices remove`); a later pairing starts afresh.
    public func remove(_ aid: String) async {
        let open = store.openRequests().filter { $0.inbox == aid }.map(\.id)
        try? store.remove(aid)
        restartListLive()
        await notifier?.withdraw(refs: open)
        changed([now()])
    }

    /// What was there before this phone paired (a pull device only receives what is queued after it joined): the recent sessions with
    /// their latest turns (contract 1.2: this gives history), the open tasks of apps without sessions, and the open requests.
    private func seed(_ aid: String) async {
        struct Pending: Decodable { var asks: [InboxMessage]? }
        struct Tasks: Decodable { var tasks: [InboxTaskInfo]? }
        await refreshSessions(only: aid)
        let deadline = now().addingTimeInterval(Self.callBudget)
        if let t = try? await call(aid, InboxWire.capQuery, InboxQuery(op: "tasks", state: "open", limit: 50), deadline: deadline, background: false, as: Tasks.self) {
            for info in t.tasks ?? [] { upsertTask(aid, info) }
        }
        if let p = try? await call(aid, InboxWire.capQuery, InboxQuery(op: "pending"), deadline: deadline, background: false, as: Pending.self) {
            for m in p.asks ?? [] where !store.seen(inbox: aid, id: m.id) { await apply(m, from: aid, notify: false) }
        }
    }

    // MARK: Sync

    /// Fetches and applies what every paired Inbox queued for this phone, until nothing more is waiting or `deadline` is near. A sync whose
    /// answer is lost costs nothing: its cursor was not stored, so the next one returns the same messages (applied once).
    /// `only`: the Inboxes to fetch from (those whose wake came in while a sync ran); nil for every paired Inbox.
    /// In the foreground (the 6 s tick) it also fetches the newer entries of the conversation on screen while its session works; a
    /// background wake never fetches a transcript.
    public func sync(deadline: Date, background: Bool, only: Set<String>? = nil) async -> InboxSyncReport {
        var rep = InboxSyncReport()
        let peers = store.peers().filter { only?.contains($0.aid) ?? true }
        rep.inboxes = peers.count
        guard !peers.isEmpty else { return rep }
        var days: Set<Date> = []
        for p0 in peers {
            var helloed = false
            if deadline.timeIntervalSince(now()) >= 8 {
                // Within the sync's own deadline: a background wake must not outlast its time.
                helloed = await redeclareIfNeeded(p0.aid, background: background, deadline: deadline.addingTimeInterval(-1))
            }
            var p = store.peer(p0.aid) ?? p0
            var rounds = 0
            var ringReport: InboxRingReport?
            var answered = false, complete = false
            while rounds < 8 {
                let left = deadline.timeIntervalSince(now())
                if left < 4 { rep.stoppedByDeadline = true; break }
                rounds += 1
                rep.calls += 1
                do {
                    let reply = try await call(p.aid, InboxWire.capQuery, InboxQuery.sync(since: p.cursor), deadline: now().addingTimeInterval(min(left - 1, Self.callBudget)),
                                               background: background, as: InboxSyncReply.self)
                    rep.received += reply.messages.count
                    for m in reply.messages {
                        if store.seen(inbox: p.aid, id: m.id) { continue }
                        if await apply(m, from: p.aid, notify: true) { rep.notified += 1 }
                        rep.applied += 1
                        days.insert(Date(timeIntervalSince1970: TimeInterval(m.at)))
                    }
                    p = store.peer(p.aid) ?? p
                    p.cursor = max(p.cursor, reply.cursor); p.syncedAt = now(); p.lastError = nil
                    try? store.put(p)
                    answered = true
                    if let r = reply.ring { ringReport = r }
                    if !reply.more { complete = true; break }
                } catch {
                    let code = Self.code(error)
                    rep.errors.append("\(p.key):\(code)")
                    p = store.peer(p.aid) ?? p
                    p.lastError = code
                    try? store.put(p)
                    break
                }
            }
            if complete { rep.synced.insert(p.key) }
            if answered, ringSource != nil {
                _ = await applyRingReport(p.aid, ringReport, mayHello: !helloed, background: background, deadline: deadline)
            }
        }
        expireOverdue()
        if lastPrune.map({ now().timeIntervalSince($0) > 6 * 3600 }) ?? true { store.prune(now: now()); lastPrune = now() }
        if !days.isEmpty { changed(Array(days)) }
        if !background, only == nil, deadline.timeIntervalSince(now()) >= 4 {
            rep.calls += await pollWatched(deadline: deadline, background: background) ? 1 : 0
        }
        if !background { restartListLive() }
        return rep
    }

    static func code(_ e: Error) -> String {
        switch e as? InboxCallError {
        case .refused(let r)?: r
        case .timedOut?: "timed_out"
        case .unavailable(let r)?: "unavailable:" + r
        case nil: "error"
        }
    }

    /// Requests past their expiry are closed on the phone (the Inbox denies them; its close may come later).
    private func expireOverdue() {
        let t = now()
        var gone: [String] = []
        for var r in store.openRequests() where r.expiresAt <= t {
            r.state = .expired; r.outcome = "expired"; r.decidedAt = t
            try? store.put(r)
            if r.isApproval, var a = (try? vault.approval(id: r.id)) ?? nil, a.state == .waiting { a.state = .expired; a.decidedAt = t; try? vault.upsert(a) }
            gone.append(r.id)
        }
        if !gone.isEmpty, let n = notifier { Task { await n.withdraw(refs: gone) } }
    }

    // MARK: Applying one message

    /// Applies one message of `inbox` once. Returns whether a notification was posted.
    @discardableResult
    func apply(_ m: InboxMessage, from inbox: String, notify: Bool) async -> Bool {
        let key = InboxIDs.key(inbox)
        let at = Date(timeIntervalSince1970: TimeInterval(m.at))
        var posted = false
        switch m.kind {
        case InboxKind.ask:
            posted = await applyAsk(m, inbox: inbox, key: key, at: at, notify: notify)
        case InboxKind.close:
            await applyClose(m, inbox: inbox, at: at)
        case InboxKind.status:
            if let tid = m.replyTo, let s = m.status { applyStatus(m, s, taskRef: InboxRefs.task(key, tid), at: at) }
        case InboxKind.result:
            if let tid = m.replyTo {
                let ref = InboxRefs.task(key, tid)
                applyResult(m, taskRef: ref, at: at)
                if notify, m.priority > 0, await shouldNotify(), !(await ringDelivered(m, inbox: inbox)) {
                    let label = taskLabel(ref)
                    await post(InboxNotice(ref: ref, kind: .result, agent: label, risk: 0, urgent: m.priority >= 2, summary: nil, inbox: inbox, message: m.id))
                    posted = true
                }
            }
        case InboxKind.text, InboxKind.quick, InboxKind.voice, InboxKind.notice:
            guard let tid = m.replyTo, let body = InboxMapping.nonEmpty(m.text) else { break }
            let ref = InboxRefs.task(key, tid)
            ensureTask(ref, from: m, at: at)
            let fromAgent = m.agent != nil && m.kind != InboxKind.quick
            try? store.append(InboxLogEntry(id: "\(ref)/\(m.id)", taskRef: ref, kind: m.kind == InboxKind.notice ? .notice : (fromAgent ? .agent : .owner),
                                            text: body, at: at, detail: fromAgent ? nil : m.task?.from))
            touchTask(ref)
            if fromAgent, notify, m.priority > 0, await shouldNotify(), !(await ringDelivered(m, inbox: inbox)) {
                await post(InboxNotice(ref: ref, kind: .message, agent: taskLabel(ref), risk: 0, urgent: m.priority >= 2, summary: nil, inbox: inbox, message: m.id))
                posted = true
            }
        default:
            break
        }
        noteSession(m, inbox: inbox)
        noteSubtask(m, inbox: inbox)
        try? store.markSeen(inbox: inbox, id: m.id, at: now())
        return posted
    }

    /// Contract 1.3 (feature `subtasks`): the subtask fields of a message's task object are kept for its task (the parent, the global
    /// reference of its session, the parent's title), so that the task is shown inside its parent and its requests with both titles.
    func noteSubtask(_ m: InboxMessage, inbox: String) {
        guard let t = m.task, t.isSubtask || InboxMapping.nonEmpty(t.ref) != nil, let tid = m.replyTo else { return }
        switch m.kind {
        case InboxKind.close, InboxKind.answer, InboxKind.read: return
        default: break
        }
        let ref = InboxRefs.task(InboxIDs.key(inbox), tid)
        var meta = store.taskMeta(ref) ?? InboxTaskMeta()
        let before = meta
        if let v = InboxMapping.nonEmpty(t.parent) { meta.parent = v }
        if let v = InboxMapping.nonEmpty(t.ref) { meta.ref = v }
        if let v = InboxMapping.nonEmpty(t.parentTitle) { meta.parentTitle = v }
        if meta != before { try? store.put(meta, taskRef: ref, at: now()) }
    }

    private func shouldNotify() async -> Bool { notifier != nil ? await notifyPolicy().notify : false }
    func shouldNotifyNow() async -> Bool { await shouldNotify() }
    func post(_ n: InboxNotice) async { await notifier?.post(n) }
    func withdraw(_ refs: [String]) async { await notifier?.withdraw(refs: refs) }

    /// The app's own notice for a request (`ref`), by the rules of 4.2 and 4.3.6.
    func requestNotice(_ m: InboxMessage, ref: String, inbox: String, taskRef: String?) async -> InboxNotice? {
        guard let a = m.ask else { return nil }
        let policy = await notifyPolicy()
        let kind: InboxNotice.Kind = a.isApproval ? (a.isHighRisk ? .approvalHigh : .approval) : .question
        let label = InboxMapping.agentLabel(agent: m.agent, app: m.task?.app, host: nil) ?? taskRef.flatMap { taskLabel($0) }
        let text = !a.isApproval && a.freeBytes > 0 && (a.form == nil || a.form == "" || a.form == InboxAsk.formQuestion)
        let summary = InboxMapping.summary(m)
        let complete = a.isApproval && a.detail == nil && a.preview == nil && a.form != InboxAsk.formPlan && !summary.isEmpty && summary == m.text
        return InboxNotice(ref: ref, kind: kind, agent: label, risk: a.isHighRisk ? 2 : a.risk, urgent: m.priority >= 2,
                           summary: policy.preview ? summary : nil, acceptsText: text, inbox: inbox, message: m.id, form: a.form,
                           complete: policy.preview && complete)
    }

    private func applyAsk(_ m: InboxMessage, inbox: String, key: String, at: Date, notify: Bool) async -> Bool {
        guard let a = m.ask else { return false }
        let ref = InboxRefs.request(key, m.id, approval: a.isApproval)
        if let held = store.request(ref) {
            if held.fromRing == true { replaceRingStub(held, with: m, key: key, at: at) }
            return false
        }
        var taskRef: String?
        if let tid = m.replyTo {
            let tref = InboxRefs.task(key, tid)
            if m.task != nil || ((try? vault.task(id: tref)) ?? nil) != nil { ensureTask(tref, from: m, at: at); taskRef = tref }
        }
        var r = InboxRequest(id: ref, inbox: inbox, message: m, taskRef: taskRef)
        if r.expiresAt <= now() { r.state = .expired; r.outcome = "expired"; r.decidedAt = now() }
        try? store.put(r)
        if let rec = InboxMapping.approval(m, id: ref, taskID: taskRef, now: now()) { try? vault.upsert(rec) }
        if let tref = taskRef {
            try? store.append(InboxLogEntry(id: "\(tref)/\(m.id)", taskRef: tref, kind: .request, text: InboxMapping.summary(m), at: at, detail: ref))
            mutateTask(tref) { t in
                if t.state == .sent || t.state == .queued { t.state = .running }
                if !t.steps.contains(where: { $0.state == .waiting }) { t.steps.append(TaskStep(title: self.texts.waiting, state: .waiting)) }
            }
        }
        guard r.state == .open, notify, m.priority > 0, await shouldNotify(), !(await ringDelivered(m, inbox: inbox)),
              let n = await requestNotice(m, ref: ref, inbox: inbox, taskRef: taskRef) else { return false }
        await post(n)
        return true
    }

    /// The request itself arrived for one answered from a ring's banner: it takes the stub's place and stays answered.
    private func replaceRingStub(_ held: InboxRequest, with m: InboxMessage, key: String, at: Date) {
        var r = held
        r.message = m
        r.fromRing = nil
        if let tid = m.replyTo {
            let tref = InboxRefs.task(key, tid)
            if m.task != nil || ((try? vault.task(id: tref)) ?? nil) != nil { ensureTask(tref, from: m, at: at); r.taskRef = tref }
        }
        try? store.put(r)
        if var rec = InboxMapping.approval(m, id: r.id, taskID: r.taskRef, now: now()) {
            switch r.outcome {
            case "allowed": rec.state = .allowed
            case "denied": rec.state = .denied
            default: rec.state = .expired
            }
            rec.decidedAt = r.decidedAt ?? now()
            try? vault.upsert(rec)
        }
    }

    private func applyClose(_ m: InboxMessage, inbox: String, at: Date) async {
        guard let askID = m.replyTo, let c = m.close else { return }
        guard var r = store.request(inbox: inbox, askID: askID) else {
            // The phone has positively seen the close of a request it does not hold (its ring may have been delivered): its banners go.
            let key = InboxIDs.key(inbox)
            await notifier?.withdraw(refs: [InboxRefs.request(key, askID, approval: true), InboxRefs.request(key, askID, approval: false)])
            return
        }
        let was = r.state
        switch c.reason {
        case "expired": r.state = .expired; r.outcome = "expired"
        case "cancelled", "superseded": r.state = .cancelled; r.outcome = "cancelled"
        default:
            r.state = was == .answered ? .answered : .closed
            if let a = r.ask { r.outcome = InboxMapping.outcome(of: a, choice: c.choice, texts: texts).state }
        }
        if r.decidedBy == nil, was != .answered { r.decidedBy = c.by }
        r.decidedAt = r.decidedAt ?? at
        try? store.put(r)
        if r.isApproval, var a = (try? vault.approval(id: r.id)) ?? nil, a.state == .waiting {
            switch r.outcome {
            case "allowed": a.state = .allowed
            case "denied": a.state = .denied
            default: a.state = .expired
            }
            a.decidedAt = at
            try? vault.upsert(a)
        }
        if let tref = r.taskRef, was == .open {
            let line: String
            switch r.state {
            case .expired: line = texts.expired
            case .cancelled: line = texts.withdrawn
            default:
                let o = r.ask.map { InboxMapping.outcome(of: $0, choice: c.choice, texts: texts).line } ?? texts.answered
                line = c.by.map { "\(o) · \(texts.onDevice($0))" } ?? o
            }
            try? store.append(InboxLogEntry(id: "\(tref)/\(m.id)", taskRef: tref, kind: .answer, text: line, at: at, detail: r.id))
            touchTask(tref)
        }
        await notifier?.withdraw(refs: [r.id])
    }

    private func applyStatus(_ m: InboxMessage, _ s: InboxStatus, taskRef ref: String, at: Date) {
        ensureTask(ref, from: m, at: at)
        mutateTask(ref) { t in
            if let st = InboxMapping.taskState(status: s.state), !(t.state == .done || t.state == .failed || t.state == .cancelled) { t.state = st }
            t.steps = InboxMapping.apply(s, to: t.steps, texts: self.texts)
        }
        // Milestones and the start are part of the conversation; progress steps only move the task's line (design 4.4).
        let ev = s.ev ?? "milestone"
        if ev == "milestone" || ev == "started", let line = ev == "started" ? (InboxMapping.stepTitle(s) ?? texts.started) : InboxMapping.stepTitle(s) {
            try? store.append(InboxLogEntry(id: "\(ref)/\(m.id)", taskRef: ref, kind: .step, text: line, at: at))
        }
    }

    private func applyResult(_ m: InboxMessage, taskRef ref: String, at: Date) {
        ensureTask(ref, from: m, at: at)
        let state = InboxMapping.taskState(result: m.result?.state ?? "done")
        mutateTask(ref) { t in t.state = state; t.steps = InboxMapping.finish(t.steps, state: state) }
        if let body = InboxMapping.nonEmpty(m.text) {
            try? store.append(InboxLogEntry(id: "\(ref)/\(m.id)", taskRef: ref, kind: .result, text: body, at: at, detail: m.result?.state ?? "done"))
        }
    }

    // MARK: Tasks in the Vault

    /// The task row exists (created from the task object of the message, or its text).
    private func ensureTask(_ ref: String, from m: InboxMessage, at: Date) {
        if var t = (try? vault.task(id: ref)) ?? nil {
            // A later message may carry the task object the first one lacked.
            if let title = InboxMapping.nonEmpty(m.task?.title), t.title != title, t.title == texts.untitled { t.title = title; t.updatedAt = now(); try? vault.upsert(t) }
            return
        }
        let created = m.task?.started.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? at
        let t = TaskRecord(id: ref, title: InboxMapping.taskTitle(m, texts: texts),
                           agent: InboxMapping.agentLabel(agent: m.agent, app: m.task?.app, host: m.task?.host), trust: 1, state: .running,
                           createdAt: min(created, now()), updatedAt: now())
        try? vault.upsert(t)
    }

    func upsertTask(_ inbox: String, _ info: InboxTaskInfo) {
        let ref = InboxRefs.task(InboxIDs.key(inbox), info.id)
        if let sid = info.session { noteTurn(inbox, sid: sid, InboxTurnInfo(task: info.id, n: info.turn, title: info.title, state: info.state, started: info.created)) }
        var t = ((try? vault.task(id: ref)) ?? nil) ?? TaskRecord(id: ref, title: InboxMapping.nonEmpty(info.title) ?? texts.untitled,
                                                                 agent: InboxMapping.agentLabel(agent: info.agent, app: info.app, host: nil), trust: 1, state: .running,
                                                                 createdAt: Date(timeIntervalSince1970: TimeInterval(info.created)))
        switch info.state {
        case "done": t.state = .done
        case "failed": t.state = .failed
        case "cancelled": t.state = .cancelled
        default: t.state = .running
        }
        if let p = info.progress { t.steps = InboxMapping.apply(p, to: t.steps, texts: texts) }
        t.updatedAt = Date(timeIntervalSince1970: TimeInterval(info.updated))
        try? vault.upsert(t)
    }

    func mutateTask(_ ref: String, _ body: (inout TaskRecord) -> Void) {
        guard var t = (try? vault.task(id: ref)) ?? nil else { return }
        body(&t)
        t.updatedAt = now()
        try? vault.upsert(t)
    }

    private func touchTask(_ ref: String) { mutateTask(ref) { _ in } }

    private nonisolated func taskLabel(_ ref: String) -> String? { ((try? vault.task(id: ref)) ?? nil)?.agent }

    func changed(_ days: [Date]) { onChange?(days) }

    // MARK: Answering

    /// Answers the request `ref` from `surface`. The phone's own check runs first (the same rules as the Inbox: a remote surface never
    /// allows high risk, high risk needs the hold, scopes, free text); then `message.send/1` kind `answer` with `via`. Only an accepted
    /// answer is recorded as decided; a refusal `closed` shows what decided it; a failure records nothing.
    public func answer(_ ref: String, _ response: InboxResponse, surface: InboxSurface, hold: Bool = false, deviceAuth: Bool = false,
                       background: Bool = false) async -> InboxAnswerOutcome {
        guard let r = store.request(ref) else { return .refused(InboxReason.unknown) }
        return await answer(request: r, response, surface: surface, hold: hold, deviceAuth: deviceAuth, background: background)
    }

    /// Answers `r`: a request of the Vault, or a stub from a ring's fields (`fromRing`), stored only once the Inbox accepted.
    func answer(request r0: InboxRequest, _ response: InboxResponse, surface: InboxSurface, hold: Bool, deviceAuth: Bool,
                background: Bool) async -> InboxAnswerOutcome {
        var r = r0
        let ref = r.id
        guard let a = r.ask else { return .refused(InboxReason.unknown) }
        guard r.state == .open else { return .closed(by: r.decidedBy) }
        if r.expiresAt <= now() { expireOverdue(); return .refused(InboxReason.expired) }
        var ans = InboxAnswer(via: surface.rawValue)
        switch response {
        case .decline:
            ans.choice = a.deny
        case .allow(let scope, let until):
            ans.choice = a.deny == 0 ? 1 : 0
            ans.scope = scope; ans.until = scope == InboxPolicy.scopeTimed ? until : nil
            if scope == InboxPolicy.scopeTimed { ans.auth = deviceAuth ? "device" : "none" }
            if a.isHighRisk { ans.hold = hold }
        case .choose(let choice, let choices, let text, let values):
            ans.choice = choice
            ans.choices = choices
            ans.values = values
            if let t = InboxMapping.nonEmpty(text) { ans.text = a.freeBytes > 0 ? InboxPolicy.clip(t, bytes: a.freeBytes) : t }
            if a.isHighRisk { ans.hold = hold }
        }
        // Defence in depth: a surface away from the app never allows high risk, whatever its caller asked; with Lock Hi on nothing is
        // allowed from any surface (declining still is).
        let allowing = ans.choice != a.deny
        if allowing, surface.isRemote, a.isHighRisk { return .refused(InboxReason.remoteSurface) }
        if allowing, a.isApproval, HiLock.isOn { return .refused(Self.locked) }
        if case .failure(let why) = InboxPolicy.judge(a, ans, now: nowS) { return .refused(why.reason) }
        let msg = InboxMessage(id: InboxIDs.newMessageID(), kind: InboxKind.answer, at: nowS, replyTo: r.askID, answer: ans)
        let ack: InboxAck
        do {
            ack = try await call(r.inbox, InboxWire.capMessage, msg, deadline: now().addingTimeInterval(Self.callBudget), background: background, as: InboxAck.self)
        } catch InboxCallError.refused(let code) {
            return .refused(code)
        } catch {
            return .unavailable
        }
        r = store.request(ref) ?? r
        if ack.accepted == true {
            let decided = InboxMapping.outcome(of: a, choice: ans.choice, texts: texts)
            r.state = .answered; r.outcome = ans.choice == nil && a.isApproval == false ? "chosen" : decided.state; r.decidedAt = now(); r.decidedBy = nil
            try? store.put(r)
            if r.isApproval, var rec = (try? vault.approval(id: ref)) ?? nil {
                rec.state = allowing ? .allowed : .denied
                rec.scope = ApprovalRecord.Scope(rawValue: ans.scope ?? "once") ?? .once
                rec.decidedAt = now()
                try? vault.upsert(rec)
            }
            // The answering device gets no close of its own: the request leaves its session's waiting list here (contract 1.2).
            noteSession(InboxMessage(id: "ack-" + msg.id, kind: InboxKind.close, at: nowS, replyTo: r.askID), inbox: r.inbox)
            if let tref = r.taskRef {
                let line = answerLine(a, ans, decided.line)
                try? store.append(InboxLogEntry(id: "\(tref)/\(msg.id)", taskRef: tref, kind: .answer, text: line, at: now(), detail: ref))
                mutateTask(tref) { t in
                    t.steps = t.steps.map { var x = $0; if x.state == .waiting { x.state = .done }; return x }
                    t.steps.removeAll { $0.title == self.texts.waiting && $0.state == .done }
                }
            }
            await notifier?.withdraw(refs: [ref])
            changed([r.createdAt])
            return .accepted
        }
        let reason = ack.reason ?? "refused"
        if reason == InboxReason.closed || reason == InboxReason.expired {
            // Decided elsewhere first (or expired): record what decided it.
            let close = InboxMessage(id: "ack-" + msg.id, kind: InboxKind.close, at: nowS, replyTo: r.askID,
                                     close: InboxClose(reason: reason == InboxReason.expired ? "expired" : "answered", by: ack.by, choice: ack.choice))
            await applyClose(close, inbox: r.inbox, at: now())
            changed([r.createdAt])
            return reason == InboxReason.expired ? .refused(InboxReason.expired) : .closed(by: ack.by)
        }
        return .refused(reason)
    }

    private func answerLine(_ a: InboxAsk, _ ans: InboxAnswer, _ fallback: String) -> String {
        let who = texts.onDevice(texts.thisPhone)
        if let t = InboxMapping.nonEmpty(ans.text) { return "\(t) · \(who)" }
        if let cs = ans.choices, !cs.isEmpty { return cs.compactMap { $0 < a.options.count ? a.options[$0] : nil }.joined(separator: ", ") + " · \(who)" }
        if let vs = ans.values { return vs.map { $0.joined(separator: ", ") }.joined(separator: " / ") + " · \(who)" }
        return "\(fallback) · \(who)"
    }

    // MARK: The owner's texts and task operations

    /// Sends the owner's text to the task `taskRef` (`message.send/1` kind `text`, `reply_to` = the task). Recorded in the conversation at
    /// once, confirmed when the Inbox takes it; a failure leaves it unconfirmed.
    ///
    /// `resume` (contract 1.2): `taskRef` is a session's latest turn, and the text may continue the session when that turn has ended (the
    /// Inbox runs the agent headless in the session's directory). Such a text joins the conversation only when the Inbox has taken it: as
    /// the prompt of the turn it started (`resumed`), or as a message to the turn that was still running (`input`).
    public func say(_ taskRef: String, _ text: String, resume: Bool = false) async -> InboxSayOutcome {
        guard let (inbox, tid) = locate(taskRef), let body = InboxMapping.nonEmpty(text) else { return .refused(InboxReason.unknown) }
        let clipped = String(body.prefix(4000))
        let msg = InboxMessage(id: InboxIDs.newMessageID(), kind: InboxKind.text, at: nowS, text: clipped, replyTo: tid, resume: resume ? true : nil)
        let line = InboxLogEntry(id: "\(taskRef)/\(msg.id)", taskRef: taskRef, kind: .owner, text: clipped, at: now(), detail: nil, confirmed: false)
        if !resume {
            try? store.append(line)
            changed([now()])
        }
        let ack: InboxAck
        do {
            ack = try await call(inbox, InboxWire.capMessage, msg, deadline: now().addingTimeInterval(resume ? Self.resumeBudget : Self.callBudget), background: false,
                                 as: InboxAck.self)
        } catch InboxCallError.refused(let code) {
            return .refused(code)
        } catch {
            return .unavailable
        }
        let out: InboxSayOutcome
        if ack.accepted == false || ack.task == "refused" {
            out = .refused(ack.reason ?? "refused")
        } else if ack.resumed == true {
            out = .resumed(ack.resumedTurn)               // `task_id`; nil when the turn had not started within the Inbox's wait
        } else {
            switch ack.task {
            case "input": out = .input
            case "accepted": out = .followUp
            default: out = .input
            }
        }
        switch out {
        case .input, .followUp:
            var l = line; l.confirmed = true
            try? store.append(l)
            touchTask(taskRef)
        case .resumed(let turn):
            resumed(inbox, after: tid, newTurn: turn, prompt: clipped)
        default:
            break
        }
        changed([now()])
        return out
    }

    /// Asks the Inbox to cancel the task (`kind task`, `op cancel`). True when the Inbox took it.
    public func cancel(_ taskRef: String) async -> Bool {
        guard let (inbox, tid) = locate(taskRef) else { return false }
        let msg = InboxMessage(id: InboxIDs.newMessageID(), kind: InboxKind.task, at: nowS, replyTo: tid, task: InboxTaskObject(op: "cancel"))
        guard let ack = try? await call(inbox, InboxWire.capMessage, msg, deadline: now().addingTimeInterval(Self.callBudget), background: false, as: InboxAck.self),
              ack.task == "cancelled" || ack.task == "accepted" || ack.accepted == true else { return false }
        mutateTask(taskRef) { t in t.state = .cancelled; t.steps = InboxMapping.finish(t.steps, state: .cancelled) }
        changed([now()])
        return true
    }

    /// Fetches a task with what belongs to it (op `task`): the conversation from before this phone joined, and the owner's texts from
    /// other devices. Best effort.
    public func refresh(_ taskRef: String) async {
        guard let (inbox, tid) = locate(taskRef) else { return }
        guard let d = try? await call(inbox, InboxWire.capQuery, InboxQuery(op: "task", id: tid), deadline: now().addingTimeInterval(Self.callBudget),
                                      background: false, as: InboxTaskDetail.self) else { return }
        upsertTask(inbox, d.task)
        for s in d.messages {
            guard let m = s.message, !store.seen(inbox: inbox, id: m.id) else { continue }
            if m.kind == InboxKind.answer || m.kind == InboxKind.read { continue }
            if m.kind == InboxKind.ask, store.request(inbox: inbox, askID: m.id) != nil { continue }
            await apply(m, from: inbox, notify: false)
        }
        for i in d.inputs where store.entry("\(taskRef)/\(i.id)") == nil {
            try? store.append(InboxLogEntry(id: "\(taskRef)/\(i.id)", taskRef: taskRef, kind: .owner, text: i.text, at: Date(timeIntervalSince1970: TimeInterval(i.at)),
                                            detail: i.from, confirmed: true))
        }
        changed([now()])
    }

    /// (Inbox AID, task id) of a local task ref.
    nonisolated func locate(_ taskRef: String) -> (String, String)? {
        guard InboxRefs.isInbox(task: taskRef) else { return nil }
        for p in store.peers() where taskRef.hasPrefix(InboxRefs.taskPrefix(p.key)) { return (p.aid, String(taskRef.dropFirst(InboxRefs.taskPrefix(p.key).count))) }
        return nil
    }
}
