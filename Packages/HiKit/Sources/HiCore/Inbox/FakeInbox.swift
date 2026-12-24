import Foundation

/// An ANet Inbox in memory, for tests and the simulator scenes: pairing with the HMAC proof, `hello`, a per-device queue fetched with
/// `sync` (the cursor acknowledges), first-answer-wins arbitration with the contract's rules (`InboxPolicy.judge`), closes, the owner's
/// texts to a task and its cancellation. An "agent" drives it with `startTask`, `milestone`, `ask`, `say` and `finish`; another device
/// (a card) answers with `answerFromOtherDevice`. It is also the `InboxTransport` of the client under test (one phone).
///
/// Contract 1.2: Claude Code sessions (`startSession`, `startTurn`, `endSession`), their compact transcript (`agentText`, `toolCall`,
/// `toolDone`, `event`) served by `sessions`, `session`, `transcript` and `entry`, and texts that continue an ended session (`resume`).
/// The owner's switches are `sessionsOn`, `transcripts`, `toolOutput`, `resumeOn` and `prompts`; `setBusy` stands for an interactive
/// process that still holds a session, `setTranscriptGone` for a transcript file Claude Code removed, `agentStarts` for `claude`
/// starting for a resume, `resumeIDInTime` for the new turn starting within the Inbox's 10 s wait. As the Inbox answers: `entry` flat
/// with `input_cut`, `diff_cut`, `output_cut`; a resume's `ack.task_id`; `bad_op` for an operation whose feature the phone did not
/// declare (or a contract below 1.2 in effect); scope `session` offered only to a 1.2 phone with `session`, for medium risk or lower;
/// stored messages (`pending`, `task`) without the session members of the task object.
///
/// Contract 1.3 (with `set(contract: "1.3")`): every session has an epoch and a revision, raised by each change (an entry added,
/// changed with `editEntry` or `toolDone`, removed with `removeEntry`; a turn, a request, a message about its task); `newEpoch` and
/// `forgetRemovals` make an older cursor answer with `reset`. `transcript`, `session` and `sessions` take a cursor and `wait_s`
/// (held for `wait_s × waitScale` seconds, one read per slot and four in all, `wait_limit` beyond); `presence` is recorded; `projects`
/// lists `projectsList` and `rolesList`; `task.op` `new` is accepted, or refused with `unknown_project`, `unknown_role` or `bad_op`;
/// `setParent` makes a session a subtask (`parent`, `ref`, `children`, and `parent_title` on its messages). `devices` lists the group.
///
/// ANet Inbox 0.4.1 (with `set(ring: true)`): it lists `ring`; `hello` with the feature stores a valid declaration (a 43-character key,
/// an `https` URL with the path `/push/v1/ring`, a pull device, a sequence number above the stored one) and reports `armed`, `bad_key`,
/// `bad_url`, `not_pull` or `stale`; `hello` without it deletes the declaration. `sync` reports to a device that declared `ring`:
/// `armed` with the stored tag, `none`, or the state set with `set(ringSync:)`.
public actor FakeInbox: InboxTransport {
    public nonisolated let aid: String
    public nonisolated let name: String
    public nonisolated let phoneAID: String
    public private(set) var code: String
    public var pairingOpen = true
    /// The contract this Inbox reports in `hello` and pairing; "1.1" stands for an Inbox without sessions (its 1.2 queries are refused).
    public var inboxContract = "1.2"
    /// Policy switches of contract 1.2 (the Inbox's defaults: transcripts and resume off, prompts on).
    public var transcripts = false
    public var toolOutput = false
    public var resumeOn = false
    public var prompts = true
    /// The switch `sessions` for this phone (on by default).
    public var sessionsOn = true
    /// Whether `claude` starts for a resume (`no_agent` otherwise), and whether its turn starts within the 10 s wait (`task_id`).
    public var agentStarts = true
    public var resumeIDInTime = true
    /// The longest `input`, `diff` or `output` of an `entry` answer, bytes; a longer one is cut and flagged.
    public var entryPartLimit = 16_384
    /// Contract 1.3: real seconds a waiting read is held per second of `wait_s`; the projects and roles of `projects`.
    public var waitScale = 0.02
    public var projectsList: [InboxProject] = [InboxProject(id: "tasks", name: "ANet Tasks", tasks: true), InboxProject(id: "p-web", name: "web", opened: 1_796_800_000)]
    public var rolesList: [InboxRole] = [InboxRole(id: "writer", name: "Writer")]
    /// Every presence report, every task started with `op` `new`, and the waiting reads held now and at most at once.
    public private(set) var presences: [InboxQuery] = []
    public private(set) var started: [InboxMessage] = []
    public private(set) var waitingNow = 0
    public private(set) var maxWaiting = 0
    /// The waiting reads held now of sessions and transcripts (the list's left out).
    public var waitingSessions: Int { waitSlots.keys.filter { $0 != "sessions *" }.count }
    private var waitSlots: [String: Int] = [:]
    private var waitToken = 0
    private var listEpoch = "elistaaaa"
    private var listRev: Int64 = 0
    /// ANet Inbox 0.4.1: whether it offers `ring`, the state `sync` reports instead of the stored one, the stored declaration, and
    /// every declaration received.
    public private(set) var ringOn = false
    public private(set) var ringSyncState: String?
    public private(set) var ringStored: InboxRingDecl?
    public private(set) var ringDeclared: [InboxRingDecl] = []
    public func set(ring: Bool? = nil, ringSync: String?? = nil) {
        if let ring { ringOn = ring }
        if let ringSync { ringSyncState = ringSync }
    }
    /// The Inbox forgot the declaration (its data was reset, or the relay refused the token for good).
    public func forgetRing() { ringStored = nil }

    private func ringHello(_ q: InboxQuery) -> InboxRingReport? {
        guard q.features?.contains(InboxWire.featRing) == true, ringOn else { ringStored = nil; return nil }
        guard let d = q.ring, InboxRingDecl.secret(d.key) != nil else { return InboxRingReport(state: InboxRingReport.badKey, tag: ringStored?.tag ?? "") }
        ringDeclared.append(d)
        guard let u = URLComponents(string: d.url), u.scheme == "https", u.path == "/push/v1/ring", u.query == nil, u.fragment == nil, u.user == nil,
              d.url.utf8.count <= 200 else { return InboxRingReport(state: InboxRingReport.badURL, tag: ringStored?.tag ?? "") }
        guard devices[phoneAID]?.features.contains("pull") == true else { return InboxRingReport(state: InboxRingReport.notPull, tag: ringStored?.tag ?? "") }
        if let old = ringStored, d.seq <= old.seq { return InboxRingReport(state: InboxRingReport.stale, tag: old.tag) }
        ringStored = d
        return InboxRingReport(state: InboxRingReport.armed, tag: d.tag)
    }

    private var ringSyncReport: InboxRingReport? {
        guard ringOn, devices[phoneAID]?.features.contains(InboxWire.featRing) == true else { return nil }
        if let st = ringSyncState { return InboxRingReport(state: st, tag: ringStored?.tag ?? "") }
        guard let d = ringStored else { return InboxRingReport(state: InboxRingReport.none) }
        return InboxRingReport(state: InboxRingReport.armed, tag: d.tag)
    }
    public func set(waitScale: Double? = nil, projects: [InboxProject]? = nil, roles: [InboxRole]? = nil) {
        if let waitScale { self.waitScale = waitScale }
        if let projects { self.projectsList = projects }
        if let roles { self.rolesList = roles }
    }
    public func set(transcripts: Bool? = nil, toolOutput: Bool? = nil, resume: Bool? = nil, prompts: Bool? = nil, contract: String? = nil,
                    sessions: Bool? = nil, agentStarts: Bool? = nil, resumeIDInTime: Bool? = nil, entryPartLimit: Int? = nil) {
        if let transcripts { self.transcripts = transcripts }
        if let toolOutput { self.toolOutput = toolOutput }
        if let resume { self.resumeOn = resume }
        if let prompts { self.prompts = prompts }
        if let contract { self.inboxContract = contract }
        if let sessions { self.sessionsOn = sessions }
        if let agentStarts { self.agentStarts = agentStarts }
        if let resumeIDInTime { self.resumeIDInTime = resumeIDInTime }
        if let entryPartLimit { self.entryPartLimit = entryPartLimit }
    }

    /// Whether the phone may use a 1.2 feature: the contract in effect (the lower of the phone's and this Inbox's) is 1.2 or later,
    /// and the phone declared the feature.
    private func phoneHas(_ feature: String) -> Bool {
        guard let d = devices[phoneAID], InboxWire.compare(inboxContract, "1.2") >= 0, InboxWire.compare(d.contract, "1.2") >= 0 else { return false }
        return d.features.contains(feature)
    }

    /// Whether the phone may use a feature of 1.3: both contracts are 1.3 or later, and the phone declared it.
    private func phoneHas13(_ feature: String) -> Bool {
        guard let d = devices[phoneAID], InboxWire.compare(inboxContract, "1.3") >= 0, InboxWire.compare(d.contract, "1.3") >= 0 else { return false }
        return d.features.contains(feature)
    }

    /// A message as the stored-message queries (`pending`, `task`) return it: without the task object's session members.
    private func stored(_ m: InboxMessage) -> InboxMessage {
        var m = m
        m.task?.session = nil; m.task?.turn = nil; m.task?.prompt = nil; m.task?.origin = nil
        return m
    }

    struct Device { var aid: String; var name: String; var kind: String; var features: [String]; var contract: String }
    struct Entry { var seq: Int64; var device: String; var message: InboxMessage }
    struct AskState { var message: InboxMessage; var open = true; var by: String?; var choice: Int? }
    struct TaskState { var info: InboxTaskInfo; var inputs: [InboxTaskDetail.Input] = []; var messages: [InboxMessage] = []; var prompt: String?; var origin: String? }
    struct SessionState {
        var info: InboxSessionInfo
        var turns: [String] = []
        var entries: [InboxTranscriptEntry] = []
        var details: [Int64: InboxEntryDetail] = [:]
        var busy = false
        var gone = false
        /// Contract 1.3: the cursor, the revision of each entry's last change, removed entries with the revision of their removal,
        /// the floor below which removals are forgotten, and the parent session.
        var epoch = "eaaaaaaaa"
        var rev: Int64 = 0
        var entryRev: [Int64: Int64] = [:]
        var removed: [Int64: Int64] = [:]
        var floor: Int64 = 0
        var parent: String?
    }
    struct Change { var rev: Int64; var seq: Int64; var removed: Bool }

    private var devices: [String: Device] = [:]
    private var queue: [Entry] = []
    private var seq: Int64 = 0
    private var asks: [String: AskState] = [:]
    private var tasks: [String: TaskState] = [:]
    private var order: [String] = []
    private var clock: Int64
    private var counter = 0
    /// Calls that will fail without an answer (`timedOut`), to test that nothing is shown as applied.
    private var dropping = 0
    /// Refusals the next `hello` queries meet, in order (tests of a declaration that is refused, or that fails in the node).
    private var helloRefusals: [String] = []
    /// A waiting read the phone gave up ends as the node's transport ends it: `timedOut` (tests of cancellation).
    private var timesOutOnCancel = false
    /// The deadline of every call, in the order of `calls`.
    public private(set) var deadlines: [Date] = []
    /// Every call the phone made: (capability, op or kind).
    public private(set) var calls: [(String, String)] = []
    /// Every answer the phone sent, as received.
    public private(set) var answers: [InboxAnswer] = []
    /// Every query the phone made, and every text it sent (contract 1.2 tests read their arguments).
    public private(set) var queries: [InboxQuery] = []
    public private(set) var texts: [InboxMessage] = []
    private var sessions: [String: SessionState] = [:]
    private var sessionOrder: [String] = []
    private var tseq: Int64 = 0

    public init(aid: String = "bafyreifakeinboxaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", name: String = "ink-mac",
                phoneAID: String = "bafyreifakephoneaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", code: String = "ABCDEFGH23", now: Int64 = Int64(Date().timeIntervalSince1970)) {
        self.aid = aid; self.name = name; self.phoneAID = phoneAID; self.code = code; self.clock = now
    }

    public var pairText: InboxPairText { InboxPairText(aid: aid, code: code, name: name, exp: clock + 600) }
    public func setNow(_ t: Int64) { clock = t }
    public func advance(_ s: Int64) { clock += s }
    public func drop(next n: Int) { dropping = n }
    public func refuseHello(_ codes: [String]) { helloRefusals = codes }
    public func setTimesOutOnCancel(_ on: Bool) { timesOutOnCancel = on }
    public var phonePaired: Bool { devices[phoneAID] != nil }
    public func queued(for device: String) -> Int { queue.filter { $0.device == device }.count }
    /// Adds a device to the group without pairing (a card, or the phone added by ANet One for the one QR code of phase 4.3).
    public func addDevice(aid: String, name: String, kind: String = "card", features: [String] = ["ask", "result"]) {
        devices[aid] = Device(aid: aid, name: name, kind: kind, features: features, contract: "1.0")
    }

    private func newID(_ p: String) -> String { counter += 1; return p + String(format: "%016d", counter) }

    // MARK: Agent side

    @discardableResult
    public func startTask(title: String, agent: String = "Claude Code", app: String = "claude-code", thread: String = "claude:anet-card", host: String? = nil,
                          session: String? = nil, turn: Int? = nil, prompt: String? = nil, origin: String? = nil) -> String {
        let id = newID("t-")
        let info = InboxTaskInfo(id: id, thread: thread, title: title, text: nil, state: "open", app: app, agent: agent, from: nil, after: nil,
                                 created: clock, updated: clock, progress: InboxStatus(state: "running", ev: "started"), result: nil, waiting: nil)
        tasks[id] = TaskState(info: info, prompt: prompt, origin: origin); order.append(id)
        tasks[id]?.info.session = session; tasks[id]?.info.turn = turn
        var obj = taskObject(id) ?? InboxTaskObject(title: title, app: app, host: host ?? name)
        obj.host = host ?? name; obj.started = clock
        if prompts, origin != "system" { obj.prompt = prompt }
        publish(InboxMessage(id: newID("m-"), kind: InboxKind.status, at: clock, replyTo: id, thread: thread, agent: agent,
                             task: obj, status: InboxStatus(state: "running", ev: "started")), task: id)
        return id
    }

    /// The task object a message about `task` carries (with the session's fields of 1.2 when the task is a turn).
    private func taskObject(_ task: String) -> InboxTaskObject? {
        guard let t = tasks[task] else { return nil }
        var o = InboxTaskObject(title: t.info.title, app: t.info.app, host: name, session: t.info.session, turn: t.info.turn, origin: t.origin)
        // Contract 1.3 (feature `subtasks`): the global reference of the task's session, and the parent's title for a subtask.
        if phoneHas13("subtasks"), let sid = t.info.session {
            o.ref = aid + "/" + sid
            if let parent = sessions[sid]?.parent { o.parentTitle = sessions[parent]?.info.title }
        }
        return o
    }

    public func milestone(_ task: String, _ step: String, n: Int? = nil, of: Int? = nil, progress: Bool = false) {
        guard let t = tasks[task] else { return }
        let st = InboxStatus(state: "running", step: step, n: n, of: of, ev: progress ? "step" : "milestone")
        tasks[task]?.info.progress = st; tasks[task]?.info.updated = clock
        if let sid = t.info.session {
            var last = sessions[sid]?.info.last ?? InboxSessionLast()
            if progress { last.tool = InboxMapping.stepTitle(st) } else { last.step = InboxMapping.stepTitle(st) }
            last.at = clock
            sessions[sid]?.info.last = last; sessions[sid]?.info.updated = clock
        }
        publish(InboxMessage(id: newID("m-"), kind: InboxKind.status, at: clock, replyTo: task, thread: t.info.thread, agent: t.info.agent, pri: 0,
                             task: taskObject(task), status: st), task: task)
    }

    /// Publishes a request (approval, confirmation, plan, choice, question, questions); returns its id.
    @discardableResult
    public func ask(_ task: String?, text: String, ask a: InboxAsk, pri: Int = 2) -> String {
        let id = newID("a-")
        var a = a
        if a.scopes?.contains(InboxPolicy.scopeSession) == true, !phoneHas("session") || a.risk > 1 { a.scopes?.removeAll { $0 == InboxPolicy.scopeSession } }
        let t = task.flatMap { tasks[$0] }
        let m = InboxMessage(id: id, kind: InboxKind.ask, at: clock, text: text, replyTo: task, thread: t?.info.thread, agent: t?.info.agent ?? "Claude Code", pri: pri,
                             task: task.flatMap { taskObject($0) }, ask: a)
        asks[id] = AskState(message: m)
        if let task {
            let waiting = tasks[task]?.info.waiting ?? []
            tasks[task]?.info.waiting = waiting + [id]
            if let sid = t?.info.session {
                let w = (sessions[sid]?.info.waiting ?? []) + [id]
                sessions[sid]?.info.waiting = w
                sessions[sid]?.info.state = InboxSessionInfo.waiting; sessions[sid]?.info.updated = clock
            }
            publish(InboxMessage(id: newID("m-"), kind: InboxKind.status, at: clock, replyTo: task, thread: t?.info.thread, agent: t?.info.agent, pri: 0,
                                 status: InboxStatus(state: "waiting", ev: "waiting", ask: id)), task: task)
        }
        publish(m, task: task)
        return id
    }

    public func say(_ task: String, _ text: String, pri: Int = 1) {
        guard let t = tasks[task] else { return }
        publish(InboxMessage(id: newID("m-"), kind: InboxKind.text, at: clock, text: text, replyTo: task, thread: t.info.thread, agent: t.info.agent, pri: pri,
                             task: taskObject(task)), task: task)
    }

    public func finish(_ task: String, state: String = "done", text: String) {
        guard let t = tasks[task] else { return }
        tasks[task]?.info.state = state; tasks[task]?.info.result = text; tasks[task]?.info.updated = clock
        if let sid = t.info.session, sessions[sid] != nil {
            if sessions[sid]?.info.state != InboxSessionInfo.ended { sessions[sid]?.info.state = InboxSessionInfo.idle }
            var last = sessions[sid]?.info.last ?? InboxSessionLast()
            last.reply = InboxMapping.preview(text); last.tool = nil; last.at = clock
            sessions[sid]?.info.last = last; sessions[sid]?.info.updated = clock; sessions[sid]?.info.waiting = nil
            appendEntry(sid, InboxTranscriptEntry(seq: 0, at: clock, turn: t.info.turn, role: InboxTranscriptEntry.agent, text: text))
        }
        publish(InboxMessage(id: newID("r-"), kind: InboxKind.result, at: clock, text: text, replyTo: task, thread: t.info.thread, agent: t.info.agent,
                             task: taskObject(task), result: InboxResult(state: state)), task: task)
    }

    // MARK: Sessions (contract 1.2)

    /// Starts a Claude Code session with its first turn; returns the session key and the turn's task id.
    @discardableResult
    public func startSession(prompt: String, label: String = "anet-card", host: String? = nil, title: String? = nil) -> (session: String, task: String) {
        counter += 1
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        var n = counter, key = ""
        for _ in 0..<16 { key.append(alphabet[n % 32]); n /= 32 }
        let sid = "s-" + String(key.reversed())
        let line = title ?? String(prompt.split(separator: "\n").first ?? "").prefix(120).description
        sessions[sid] = SessionState(info: InboxSessionInfo(id: sid, thread: "claude:" + label, app: "claude-code", agent: "Claude Code", host: host ?? "Claude Code (\(name))",
                                                            label: label, title: line, state: InboxSessionInfo.working, started: clock, updated: clock, turns: 0))
        sessionOrder.append(sid)
        let t = startTurn(sid, prompt: prompt)
        return (sid, t)
    }

    /// A new turn of `sid`: the owner's prompt (`origin` `owner`), or text the harness injected (`system`, titled `title`).
    @discardableResult
    public func startTurn(_ sid: String, prompt: String, origin: String = "owner", title: String? = nil) -> String {
        guard var s = sessions[sid] else { return "" }
        let n = (s.info.turns ?? 0) + 1
        let line = origin == "system" ? (title ?? "Background task finished") : String(prompt.split(separator: "\n").first ?? "").prefix(120).description
        let label = s.info.label ?? "anet-card"
        s.info.turns = n; s.info.state = InboxSessionInfo.working; s.info.updated = clock; s.info.waiting = nil
        s.info.last = InboxSessionLast(prompt: origin == "system" ? line : InboxMapping.preview(prompt), at: clock)
        sessions[sid] = s
        let tid = startTask(title: line, thread: "claude:" + label, host: name, session: sid, turn: n, prompt: prompt, origin: origin)
        sessions[sid]?.turns.append(tid)
        sessions[sid]?.info.task = tid
        if origin == "system" { appendEntry(sid, InboxTranscriptEntry(seq: 0, at: clock, turn: n, role: InboxTranscriptEntry.event, text: line)) }
        else { appendEntry(sid, InboxTranscriptEntry(seq: 0, at: clock, turn: n, role: InboxTranscriptEntry.user, text: prompt)) }
        return tid
    }

    /// Claude's text in the session's current turn (`sub`: a subagent's).
    public func agentText(_ sid: String, _ text: String, sub: Bool = false) {
        guard let s = sessions[sid] else { return }
        appendEntry(sid, InboxTranscriptEntry(seq: 0, at: clock, turn: s.info.turns, role: InboxTranscriptEntry.agent, text: text, sub: sub ? true : nil))
    }

    /// A transcript event (injected text, by its short label).
    public func event(_ sid: String, _ label: String) {
        guard let s = sessions[sid] else { return }
        appendEntry(sid, InboxTranscriptEntry(seq: 0, at: clock, turn: s.info.turns, role: InboxTranscriptEntry.event, text: label))
    }

    /// A tool call in the session's current turn, running; returns its `seq`. The session's tool line follows it.
    @discardableResult
    public func toolCall(_ sid: String, name tool: String, label: String, sub: Bool = false, input: String? = nil, diff: String? = nil, output: String? = nil) -> Int64 {
        guard let s = sessions[sid] else { return 0 }
        let call = InboxToolCall(id: "toolu_" + String(format: "%06d", tseq + 1), name: tool, label: label, state: "running")
        let seq = appendEntry(sid, InboxTranscriptEntry(seq: 0, at: clock, turn: s.info.turns, role: InboxTranscriptEntry.toolRole, tool: call, sub: sub ? true : nil))
        sessions[sid]?.details[seq] = InboxEntryDetail(seq: seq, tool: call, input: input, diff: diff, output: output)
        if !sub {
            var last = sessions[sid]?.info.last ?? InboxSessionLast()
            last.tool = "\(tool): \(label)"; last.at = clock
            sessions[sid]?.info.last = last; sessions[sid]?.info.updated = clock
        }
        return seq
    }

    /// The tool call `seq` ended: `done`, `error` or `denied`.
    public func toolDone(_ sid: String, _ seq: Int64, state: String = "done") {
        guard let i = sessions[sid]?.entries.firstIndex(where: { $0.seq == seq }) else { return }
        sessions[sid]?.entries[i].tool?.state = state
        sessions[sid]?.details[seq]?.tool?.state = state
        let r = bump(sid)
        sessions[sid]?.entryRev[seq] = r
    }

    /// The agent's `SessionEnd`.
    public func endSession(_ sid: String) {
        sessions[sid]?.info.state = InboxSessionInfo.ended; sessions[sid]?.info.updated = clock
        var last = sessions[sid]?.info.last ?? InboxSessionLast()
        last.tool = nil
        sessions[sid]?.info.last = last
        bump(sid)
    }

    // MARK: Contract 1.3 (agent side)

    /// A change of the session: its revision and the list's move on. Returns the new revision.
    @discardableResult
    private func bump(_ sid: String) -> Int64 {
        guard sessions[sid] != nil else { return 0 }
        sessions[sid]?.rev += 1
        listRev += 1
        return sessions[sid]?.rev ?? 0
    }

    /// An entry's text changes in place (masked again, say).
    public func editEntry(_ sid: String, _ seq: Int64, text: String) {
        guard let i = sessions[sid]?.entries.firstIndex(where: { $0.seq == seq }) else { return }
        sessions[sid]?.entries[i].text = text
        let r = bump(sid)
        sessions[sid]?.entryRev[seq] = r
    }

    /// An entry leaves the transcript; it is reported as removed until `forgetRemovals`.
    public func removeEntry(_ sid: String, _ seq: Int64) {
        guard sessions[sid]?.entries.contains(where: { $0.seq == seq }) == true else { return }
        sessions[sid]?.entries.removeAll { $0.seq == seq }
        sessions[sid]?.entryRev[seq] = nil
        let r = bump(sid)
        sessions[sid]?.removed[seq] = r
    }

    /// Removals older than now are forgotten: the floor rises, and an older cursor answers with `reset`.
    public func forgetRemovals(_ sid: String) {
        sessions[sid]?.removed = [:]
        let rev = sessions[sid]?.rev ?? 0
        sessions[sid]?.floor = rev
    }

    /// The Inbox can no longer keep the numbers (the agent's file was replaced): a new epoch; every older cursor answers with `reset`.
    public func newEpoch(_ sid: String, _ epoch: String = "ebbbbbbbb") {
        sessions[sid]?.epoch = epoch
        bump(sid)
    }

    /// Makes `child` a subtask of `parent`.
    public func setParent(_ child: String, _ parent: String) {
        sessions[child]?.parent = parent
        bump(child); bump(parent)
    }

    public func cursor(_ sid: String) -> InboxCursor? { sessions[sid].map { InboxCursor(epoch: $0.epoch, rev: $0.rev) } }

    /// An interactive process holds the session (a resume is refused with `session_busy`).
    public func setBusy(_ sid: String, _ busy: Bool) { sessions[sid]?.busy = busy }
    /// Claude Code removed the session's transcript file (`transcript_gone`).
    public func setTranscriptGone(_ sid: String) { sessions[sid]?.gone = true }
    public func session(_ sid: String) -> InboxSessionInfo? { sessions[sid].map { described($0) } }
    public func transcriptCount(_ sid: String) -> Int { sessions[sid]?.entries.count ?? 0 }

    @discardableResult
    private func appendEntry(_ sid: String, _ e: InboxTranscriptEntry) -> Int64 {
        tseq += 1
        var x = e; x.seq = tseq
        sessions[sid]?.entries.append(x)
        let r = bump(sid)
        sessions[sid]?.entryRev[tseq] = r
        return tseq
    }

    /// The session as the phone may see it: `transcript` and `resumable` follow the switches and what the phone declared.
    private func described(_ s: SessionState) -> InboxSessionInfo {
        var i = s.info
        let f = devices[phoneAID]?.features ?? []
        i.transcript = transcripts && f.contains("transcript")
        i.resumable = resumeOn && f.contains("resume") && (i.state == InboxSessionInfo.idle || i.state == InboxSessionInfo.ended) && !s.busy
        if phoneHas13("live") { i.rev = s.rev }
        if phoneHas13("subtasks") {
            i.parent = s.parent
            i.ref = aid + "/" + i.id
            let kids = sessions.values.filter { $0.parent == i.id }
            if !kids.isEmpty {
                var c = InboxChildren()
                for k in kids {
                    switch k.info.state {
                    case InboxSessionInfo.working: c.working += 1
                    case InboxSessionInfo.waiting: c.waiting += 1
                    default: c.done += 1
                    }
                    c.asks += k.info.waiting ?? []
                }
                i.children = c
            }
        }
        return i
    }

    private func turnInfo(_ tid: String) -> InboxTurnInfo? {
        guard let t = tasks[tid] else { return nil }
        let steps = t.messages.compactMap { m -> String? in
            guard m.kind == InboxKind.status, let st = m.status, st.ev == "milestone" else { return nil }
            return InboxMapping.stepTitle(st)
        }
        let ended = t.info.state == "open" ? nil : t.info.updated
        return InboxTurnInfo(task: tid, n: t.info.turn, title: t.info.title, prompt: prompts && t.origin != "system" ? t.prompt : nil, origin: t.origin ?? "owner",
                             state: t.info.state, started: t.info.created, ended: ended, result: t.info.result, steps: steps, waiting: t.info.waiting)
    }

    /// Another device of the group answers first (`choice`); the phone receives the close.
    @discardableResult
    public func answerFromOtherDevice(_ askID: String, choice: Int, device: String = "AA74") -> Bool {
        guard var s = asks[askID], s.open else { return false }
        s.open = false; s.by = device; s.choice = choice
        asks[askID] = s
        close(askID, reason: "answered", by: device, choice: choice, except: nil)
        return true
    }

    /// The source withdraws its request (answered in the terminal), or it expires.
    public func withdraw(_ askID: String, expired: Bool = false) {
        guard var s = asks[askID], s.open else { return }
        s.open = false; asks[askID] = s
        close(askID, reason: expired ? "expired" : "cancelled", by: nil, choice: nil, except: nil)
    }

    public func inputs(_ task: String) -> [String] { tasks[task]?.inputs.map(\.text) ?? [] }
    public func isOpen(_ askID: String) -> Bool { asks[askID]?.open ?? false }
    public func decision(_ askID: String) -> (by: String?, choice: Int?)? { asks[askID].map { ($0.by, $0.choice) } }

    private func close(_ askID: String, reason: String, by: String?, choice: Int?, except: String?) {
        guard let s = asks[askID] else { return }
        let task = s.message.replyTo
        for d in devices.values where d.aid != except && d.features.contains("ask") {
            enqueue(InboxMessage(id: newID("c-"), kind: InboxKind.close, at: clock, replyTo: askID, close: InboxClose(reason: reason, by: by, choice: choice)), to: d.aid)
        }
        if let task {
            tasks[task]?.info.waiting?.removeAll { $0 == askID }
            if let sid = tasks[task]?.info.session, sessions[sid] != nil {
                sessions[sid]?.info.waiting?.removeAll { $0 == askID }
                if sessions[sid]?.info.waiting?.isEmpty ?? true, sessions[sid]?.info.state == InboxSessionInfo.waiting { sessions[sid]?.info.state = InboxSessionInfo.working }
                bump(sid)
            }
        }
    }

    private func publish(_ m: InboxMessage, task: String?) {
        if let task { tasks[task]?.messages.append(m) }
        if let task, let sid = tasks[task]?.info.session { bump(sid) }
        for d in devices.values where d.kind != "registrar" { enqueue(m, to: d.aid) }
    }

    private func enqueue(_ m: InboxMessage, to device: String) {
        seq += 1
        queue.append(Entry(seq: seq, device: device, message: m))
    }

    // MARK: InboxTransport

    public nonisolated func ownAID() async throws -> String { phoneAID }
    public nonisolated func ensurePeer(aid: String, name: String) async throws {}

    public func call(_ inbox: String, capability: String, args: Data, deadline: Date, background: Bool) async throws -> Data {
        let obj = (try? JSONSerialization.jsonObject(with: args)) as? [String: Any] ?? [:]
        calls.append((capability, (obj["op"] as? String) ?? (obj["kind"] as? String) ?? ""))
        deadlines.append(deadline)
        if dropping > 0 { dropping -= 1; throw InboxCallError.timedOut }
        guard inbox == aid else { throw InboxCallError.refused("not_accepting") }
        switch capability {
        case InboxWire.capPair: return try pair(args)
        case InboxWire.capQuery:
            guard devices[phoneAID] != nil else { throw InboxCallError.refused(InboxReason.notOwner) }
            return try await query(try JSONDecoder().decode(InboxQuery.self, from: args))
        case InboxWire.capMessage:
            guard devices[phoneAID] != nil else { throw InboxCallError.refused(InboxReason.notOwner) }
            return try send(try JSONDecoder().decode(InboxMessage.self, from: args))
        default:
            throw InboxCallError.refused("capability_not_served")
        }
    }

    private func encode(_ v: some Encodable) throws -> Data { try JSONEncoder().encode(v) }
    private func encodeAny(_ v: Any) throws -> Data { try JSONSerialization.data(withJSONObject: v) }

    private func pair(_ args: Data) throws -> Data {
        guard pairingOpen else { throw InboxCallError.refused("capability_not_public") }
        let a = try JSONDecoder().decode(InboxPairArgs.self, from: args)
        guard let d = a.devices.first, d.aid == phoneAID, a.proof == InboxPairText.proof(code: code, deviceAID: d.aid, inboxAID: aid) else {
            throw InboxCallError.refused("bad_proof")
        }
        devices[d.aid] = Device(aid: d.aid, name: d.name, kind: d.kind, features: d.features, contract: d.contract)
        return try encode(InboxPairReply(ok: true, inbox: info))
    }

    /// What this Inbox says about itself.
    private var info: InboxInfo {
        let modern = inboxContract != "1.1" && inboxContract != "1.0"
        var f = modern ? InboxWire.phoneFeatures : InboxWire.phoneFeatures.filter { !["session", "transcript", "resume"].contains($0) }
        if InboxWire.compare(inboxContract, "1.3") < 0 { f = f.filter { !InboxWire.features13.contains($0) } }
        if ringOn { f.append(InboxWire.featRing) }
        return InboxInfo(aid: aid, name: name, version: modern ? "0.4.0" : "0.2.0", contract: inboxContract, features: f)
    }

    // MARK: Waiting reads (contract 1.3)

    /// What a waiting read waits on.
    private enum Watch { case transcript(String, InboxCursor), session(String, InboxCursor), list(InboxCursor) }

    private func differs(_ w: Watch) -> Bool {
        switch w {
        case .transcript(let sid, let c), .session(let sid, let c):
            guard let s = sessions[sid] else { return true }
            return s.epoch != c.epoch || s.rev != c.rev
        case .list(let c):
            return c.epoch != listEpoch || c.rev != listRev
        }
    }

    /// Holds a waiting read in `slot` until what it waits on changes, `wait_s × waitScale` passes, or a newer read in the same slot
    /// ends it. A fifth read beyond the four held is refused with `wait_limit`.
    private func hold(_ slot: String, wait: Int?, on w: Watch) async throws {
        guard let wait, wait > 0, !differs(w) else { return }
        if waitSlots[slot] == nil, waitSlots.count >= InboxWire.maxWaitsDevice { throw InboxCallError.refused(InboxReason.waitLimit) }
        waitToken += 1
        let token = waitToken
        waitSlots[slot] = token
        waitingNow = waitSlots.count
        maxWaiting = max(maxWaiting, waitingNow)
        let end = Date().addingTimeInterval(Double(min(wait, InboxWire.maxWaitS)) * waitScale)
        while Date() < end, waitSlots[slot] == token, !differs(w), !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        if waitSlots[slot] == token { waitSlots[slot] = nil }
        waitingNow = waitSlots.count
        if timesOutOnCancel, Task.isCancelled { throw InboxCallError.timedOut }
    }

    /// The newest page of a transcript (as `transcript` without bounds).
    private func newestPage(_ s: SessionState, limit: Int) throws -> [String: Any] {
        let page = Array(s.entries.suffix(limit))
        var obj: [String: Any] = ["entries": try page.map { try JSONSerialization.jsonObject(with: encode($0)) }, "more": s.entries.count > page.count]
        if let f = page.first?.seq { obj["first"] = f }
        if let l = page.last?.seq { obj["last"] = l }
        return obj
    }

    /// `transcript` with a cursor: the changes after it in the order of their revisions (cut at `limit`), or `reset` with the newest page.
    private func changes(_ s: SessionState, since c: InboxCursor, limit: Int) throws -> [String: Any] {
        if c.epoch != s.epoch || c.rev < s.floor || c.rev > s.rev {
            var obj = try newestPage(s, limit: limit)
            obj["epoch"] = s.epoch; obj["rev"] = s.rev; obj["reset"] = true
            return obj
        }
        var all = s.entryRev.filter { $0.value > c.rev }.map { Change(rev: $0.value, seq: $0.key, removed: false) }
        all += s.removed.filter { $0.value > c.rev }.map { Change(rev: $0.value, seq: $0.key, removed: true) }
        all.sort { $0.rev < $1.rev }
        let taken = Array(all.prefix(limit))
        let cut = all.count > taken.count
        let seqs = Set(taken.filter { !$0.removed }.map(\.seq))
        let entries = s.entries.filter { seqs.contains($0.seq) }.sorted { $0.seq < $1.seq }
        var obj: [String: Any] = ["entries": try entries.map { try JSONSerialization.jsonObject(with: encode($0)) },
                                  "removed": taken.filter(\.removed).map(\.seq).sorted(), "epoch": s.epoch,
                                  "rev": cut ? (taken.last?.rev ?? c.rev) : s.rev, "more": cut]
        if let f = entries.first?.seq { obj["first"] = f }
        if let l = entries.last?.seq { obj["last"] = l }
        return obj
    }

    private func query(_ q: InboxQuery) async throws -> Data {
        queries.append(q)
        switch q.op {
        case "sessions", "session":
            guard phoneHas("session") else { throw InboxCallError.refused(InboxReason.badOp) }
            guard sessionsOn else { throw InboxCallError.refused(InboxReason.sessionsOff) }
        case "transcript", "entry":
            guard phoneHas("transcript") else { throw InboxCallError.refused(InboxReason.badOp) }
            guard sessionsOn else { throw InboxCallError.refused(InboxReason.sessionsOff) }
        default:
            break
        }
        switch q.op {
        case "hello":
            if !helloRefusals.isEmpty { throw InboxCallError.refused(helloRefusals.removeFirst()) }
            if let f = q.features { devices[phoneAID]?.features = f }
            if let c = q.contract { devices[phoneAID]?.contract = c }
            if let n = q.name { devices[phoneAID]?.name = n }
            return try encode(InboxHelloReply(inbox: info, time: clock, ring: ringHello(q)))
        case "sessions":
            let live = phoneHas13("live")
            if live, let c = q.cursor { try await hold("sessions *", wait: q.waitS, on: .list(c)) }
            let state = q.state ?? "recent"
            var list = sessionOrder.compactMap { sessions[$0] }.filter { !(q.roots == true && phoneHas13("subtasks") && $0.parent != nil) }.map { described($0) }
            switch state {
            case "open": list = list.filter { $0.state == InboxSessionInfo.working || $0.state == InboxSessionInfo.waiting }
            case "all": break
            default: list = list.filter { ($0.updated ?? 0) >= clock - 7 * 86_400 }
            }
            if let since = q.since, since > 0 { list = list.filter { ($0.updated ?? 0) >= since } }
            list.sort { ($0.updated ?? 0) > ($1.updated ?? 0) }
            let limit = q.limit ?? 50
            let page = Array(list.prefix(limit))
            var out: [String: Any] = ["sessions": try page.map { try JSONSerialization.jsonObject(with: encode($0)) }, "more": list.count > page.count]
            if live { out["epoch"] = listEpoch; out["rev"] = listRev }
            return try encodeAny(out)
        case "session":
            guard let id = q.id, sessions[id] != nil else { throw InboxCallError.refused(InboxReason.unknownSession) }
            let live = phoneHas13("live")
            if live, let c = q.cursor { try await hold("session " + id, wait: q.waitS, on: .session(id, c)) }
            guard let s = sessions[id] else { throw InboxCallError.refused(InboxReason.unknownSession) }
            let all = s.turns.compactMap { turnInfo($0) }.filter { q.before == nil || q.before == 0 || Int64($0.n ?? 0) < q.before! }
            let newest = Array(all.reversed())
            let page = Array(newest.prefix(q.limit ?? 20))
            var obj = try JSONSerialization.jsonObject(with: encode(described(s))) as? [String: Any] ?? [:]
            obj["turns"] = try page.map { try JSONSerialization.jsonObject(with: encode($0)) }
            obj["more"] = newest.count > page.count
            if live { obj["epoch"] = s.epoch; obj["rev"] = s.rev }
            return try encodeAny(obj)
        case "transcript", "entry":
            guard let sid = q.session, sessions[sid] != nil else { throw InboxCallError.refused(InboxReason.unknownSession) }
            guard transcripts else { throw InboxCallError.refused(InboxReason.transcriptOff) }
            if sessions[sid]?.gone == true { throw InboxCallError.refused(InboxReason.transcriptGone) }
            let live = phoneHas13("live")
            if q.op == "transcript", live, let c = q.cursor {
                if q.before != nil || q.after != nil { throw InboxCallError.refused(InboxReason.badQuery) }
                try await hold("transcript " + sid, wait: q.waitS, on: .transcript(sid, c))
                guard let s = sessions[sid] else { throw InboxCallError.refused(InboxReason.unknownSession) }
                return try encodeAny(try changes(s, since: c, limit: min(q.limit ?? 100, 100)))
            }
            guard let s = sessions[sid] else { throw InboxCallError.refused(InboxReason.unknownSession) }
            if q.op == "entry" {
                // Flat, as the Inbox answers (`EntryDetail` embeds `Entry`): the entry's members, then each part and whether it was cut.
                guard let seq = q.seq, let d = s.details[seq], let e = s.entries.first(where: { $0.seq == seq }) else {
                    throw InboxCallError.refused(InboxReason.unknown)
                }
                var obj = try JSONSerialization.jsonObject(with: encode(e)) as? [String: Any] ?? [:]
                func part(_ key: String, _ v: String?) {
                    guard let v else { return }
                    let cut = v.utf8.count > entryPartLimit
                    obj[key] = cut ? String(decoding: Data(v.utf8).prefix(entryPartLimit), as: UTF8.self) : v
                    if cut { obj[key + "_cut"] = true }
                }
                part("input", d.input); part("diff", d.diff)
                if toolOutput { part("output", d.output) }
                return try encodeAny(obj)
            }
            let limit = min(q.limit ?? 100, 100)
            let page: [InboxTranscriptEntry]
            let more: Bool
            if let after = q.after, after > 0 {
                let newer = s.entries.filter { $0.seq > after }
                page = Array(newer.prefix(limit)); more = newer.count > page.count
            } else {
                let older = q.before.map { b in s.entries.filter { $0.seq < b } } ?? s.entries
                page = Array(older.suffix(limit)); more = older.count > page.count
            }
            var obj: [String: Any] = ["entries": try page.map { try JSONSerialization.jsonObject(with: encode($0)) }, "more": more]
            if let f = page.first?.seq { obj["first"] = f }
            if let l = page.last?.seq { obj["last"] = l }
            if live { obj["epoch"] = s.epoch; obj["rev"] = s.rev }
            return try encodeAny(obj)
        case "sync":
            let since = q.since ?? 0
            if devices[phoneAID]?.features.contains("pull") == true { queue.removeAll { $0.device == phoneAID && $0.seq <= since } }
            let mine = queue.filter { $0.device == phoneAID && $0.seq > since }
            let page = Array(mine.prefix(20))
            let msgs = try page.map { try JSONSerialization.jsonObject(with: encode($0.message)) }
            var out: [String: Any] = ["messages": msgs, "cursor": page.last?.seq ?? since, "more": mine.count > page.count]
            if let r = ringSyncReport { out["ring"] = ["state": r.state, "tag": r.tag] }
            return try encodeAny(out)
        case "tasks":
            let list = order.compactMap { tasks[$0]?.info }.filter { q.state == "all" || ($0.state == "open") == (q.state != "ended") }
            return try encodeAny(["tasks": try list.map { try JSONSerialization.jsonObject(with: encode($0)) }])
        case "pending":
            let open = asks.values.filter(\.open).map { stored($0.message) }.sorted { $0.at < $1.at }
            return try encodeAny(["asks": try open.map { try JSONSerialization.jsonObject(with: encode($0)) }, "tasks": [Any]()] as [String: Any])
        case "task":
            guard let id = q.id, let t = tasks[id] else { throw InboxCallError.refused(InboxReason.unknown) }
            let stored = try t.messages.map { ["dir": "out", "received": $0.at, "message": try JSONSerialization.jsonObject(with: encode(self.stored($0)))] as [String: Any] }
            let inputs = t.inputs.map { ["task_id": id, "id": $0.id, "text": $0.text, "at": $0.at, "from": $0.from ?? "", "taken": false] as [String: Any] }
            return try encodeAny(["task": try JSONSerialization.jsonObject(with: encode(t.info)), "messages": stored, "asks": [Any](), "inputs": inputs] as [String: Any])
        case "presence":
            guard phoneHas13("presence") else { throw InboxCallError.refused(InboxReason.badOp) }
            presences.append(q)
            return try encodeAny(["ok": true, "time": clock] as [String: Any])
        case "projects":
            guard phoneHas13("start") else { throw InboxCallError.refused(InboxReason.badOp) }
            let ps = try projectsList.map { try JSONSerialization.jsonObject(with: encode($0)) }
            let rs = try rolesList.map { try JSONSerialization.jsonObject(with: encode($0)) }
            return try encodeAny(["projects": ps, "roles": rs, "app": "anet-one"] as [String: Any])
        case "devices":
            let list = devices.values.sorted { $0.aid < $1.aid }.map { ["aid": $0.aid, "kind": $0.kind, "name": $0.name, "last_seen": clock] as [String: Any] }
            return try encodeAny(["devices": list] as [String: Any])
        default:
            throw InboxCallError.refused("bad_op")
        }
    }

    private func send(_ m: InboxMessage) throws -> Data {
        switch m.kind {
        case InboxKind.answer:
            guard let id = m.replyTo, var s = asks[id], let ans = m.answer, let a = s.message.ask else {
                return try encode(InboxAck(id: m.id, accepted: false, reason: InboxReason.unknown))
            }
            answers.append(ans)
            guard s.open else { return try encode(InboxAck(id: m.id, accepted: false, reason: InboxReason.closed, by: s.by, choice: s.choice)) }
            if a.expires <= clock {
                s.open = false; asks[id] = s
                close(id, reason: "expired", by: nil, choice: nil, except: nil)
                return try encode(InboxAck(id: m.id, accepted: false, reason: InboxReason.expired))
            }
            switch InboxPolicy.judge(a, ans, maxRisk: 2, details: true, now: clock) {
            case .failure(let why): return try encode(InboxAck(id: m.id, accepted: false, reason: why.reason))
            case .success(let v):
                let by = devices[phoneAID]?.name ?? "iPhone"
                s.open = false; s.by = by; s.choice = v.choice; asks[id] = s
                close(id, reason: "answered", by: by, choice: v.choice, except: phoneAID)
                return try encode(InboxAck(id: m.id, accepted: true))
            }
        case InboxKind.text, InboxKind.quick:
            texts.append(m)
            guard let tid = m.replyTo, let t = tasks[tid] else { return try encode(InboxAck(id: m.id, task: "accepted")) }
            if m.resume == true, t.info.state != "open", let sid = t.info.session {
                // Contract 1.2: the turn has ended; the text may continue the session as a new turn.
                func refuse(_ r: String) throws -> Data { try encode(InboxAck(id: m.id, task: "refused", accepted: false, reason: r)) }
                guard phoneHas("resume") else { return try refuse(InboxReason.badOp) }
                guard sessionsOn else { return try refuse(InboxReason.sessionsOff) }
                guard let s = sessions[sid] else { return try refuse(InboxReason.unknownSession) }
                guard resumeOn else { return try refuse(InboxReason.resumeOff) }
                if s.busy { return try refuse(InboxReason.sessionBusy) }
                guard agentStarts else { return try refuse(InboxReason.noAgent) }
                let nt = startTurn(sid, prompt: m.text ?? "")
                return try encode(InboxAck(id: m.id, task: "accepted", resumed: true, taskID: resumeIDInTime ? nt : nil))
            }
            tasks[tid]?.inputs.append(InboxTaskDetail.Input(id: m.id, text: m.text ?? "", at: clock, from: devices[phoneAID]?.name))
            return try encode(InboxAck(id: m.id, task: t.info.state == "open" ? "input" : "accepted"))
        case InboxKind.task where m.task?.op == "new":
            // Contract 1.3: starting work in a project.
            func refuse(_ r: String) throws -> Data { try encode(InboxAck(id: m.id, task: "refused", reason: r)) }
            guard phoneHas13("start") else { return try refuse(InboxReason.badOp) }
            if let pj = m.task?.project, !projectsList.contains(where: { $0.id == pj }) { return try refuse(InboxReason.unknownProject) }
            if let r = m.task?.role, !rolesList.contains(where: { $0.id == r }) { return try refuse(InboxReason.unknownRole) }
            started.append(m)
            let line = String((m.text ?? "").split(separator: "\n").first ?? "").prefix(120).description
            tasks[m.id] = TaskState(info: InboxTaskInfo(id: m.id, thread: "anet-one", title: line, text: m.text, state: "open", app: "anet-one", agent: "ANet One",
                                                        from: phoneAID, after: nil, created: clock, updated: clock, progress: nil, result: nil, waiting: nil))
            order.append(m.id)
            return try encode(InboxAck(id: m.id, task: "accepted", taskID: m.id))
        case InboxKind.task:
            guard m.task?.op == "cancel", let tid = m.replyTo, tasks[tid] != nil else { return try encode(InboxAck(id: m.id, task: "refused", reason: InboxReason.unknown)) }
            finish(tid, state: "cancelled", text: "Cancelled")
            return try encode(InboxAck(id: m.id, task: "cancelled"))
        default:
            return try encode(InboxAck(id: m.id))
        }
    }
}
