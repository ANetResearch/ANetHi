import Foundation

/// An ANet Inbox in memory, for tests and the simulator scenes: pairing with the HMAC proof, `hello`, a per-device queue fetched with
/// `sync` (the cursor acknowledges), first-answer-wins arbitration with the contract's rules (`InboxPolicy.judge`), closes, the owner's
/// texts to a task and its cancellation. An "agent" drives it with `startTask`, `milestone`, `ask`, `say` and `finish`; another device
/// (a card) answers with `answerFromOtherDevice`. It is also the `InboxTransport` of the client under test (one phone).
public actor FakeInbox: InboxTransport {
    public nonisolated let aid: String
    public nonisolated let name: String
    public nonisolated let phoneAID: String
    public private(set) var code: String
    public var pairingOpen = true

    struct Device { var aid: String; var name: String; var kind: String; var features: [String]; var contract: String }
    struct Entry { var seq: Int64; var device: String; var message: InboxMessage }
    struct AskState { var message: InboxMessage; var open = true; var by: String?; var choice: Int? }
    struct TaskState { var info: InboxTaskInfo; var inputs: [InboxTaskDetail.Input] = []; var messages: [InboxMessage] = [] }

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
    /// Every call the phone made: (capability, op or kind).
    public private(set) var calls: [(String, String)] = []
    /// Every answer the phone sent, as received.
    public private(set) var answers: [InboxAnswer] = []

    public init(aid: String = "bafyreifakeinboxaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", name: String = "ink-mac",
                phoneAID: String = "bafyreifakephoneaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", code: String = "ABCDEFGH23", now: Int64 = Int64(Date().timeIntervalSince1970)) {
        self.aid = aid; self.name = name; self.phoneAID = phoneAID; self.code = code; self.clock = now
    }

    public var pairText: InboxPairText { InboxPairText(aid: aid, code: code, name: name, exp: clock + 600) }
    public func setNow(_ t: Int64) { clock = t }
    public func advance(_ s: Int64) { clock += s }
    public func drop(next n: Int) { dropping = n }
    public var phonePaired: Bool { devices[phoneAID] != nil }
    public func queued(for device: String) -> Int { queue.filter { $0.device == device }.count }
    /// Adds a device to the group without pairing (a card, or the phone added by ANet One for the one QR code of phase 4.3).
    public func addDevice(aid: String, name: String, kind: String = "card", features: [String] = ["ask", "result"]) {
        devices[aid] = Device(aid: aid, name: name, kind: kind, features: features, contract: "1.0")
    }

    private func newID(_ p: String) -> String { counter += 1; return p + String(format: "%016d", counter) }

    // MARK: Agent side

    @discardableResult
    public func startTask(title: String, agent: String = "Claude Code", app: String = "claude-code", thread: String = "claude:anet-card", host: String? = nil) -> String {
        let id = newID("t-")
        let info = InboxTaskInfo(id: id, thread: thread, title: title, text: nil, state: "open", app: app, agent: agent, from: nil, after: nil,
                                 created: clock, updated: clock, progress: InboxStatus(state: "running", ev: "started"), result: nil, waiting: nil)
        tasks[id] = TaskState(info: info); order.append(id)
        publish(InboxMessage(id: newID("m-"), kind: InboxKind.status, at: clock, replyTo: id, thread: thread, agent: agent,
                             task: InboxTaskObject(title: title, app: app, host: host ?? name, started: clock), status: InboxStatus(state: "running", ev: "started")), task: id)
        return id
    }

    public func milestone(_ task: String, _ step: String, n: Int? = nil, of: Int? = nil, progress: Bool = false) {
        guard let t = tasks[task] else { return }
        let st = InboxStatus(state: "running", step: step, n: n, of: of, ev: progress ? "step" : "milestone")
        tasks[task]?.info.progress = st; tasks[task]?.info.updated = clock
        publish(InboxMessage(id: newID("m-"), kind: InboxKind.status, at: clock, replyTo: task, thread: t.info.thread, agent: t.info.agent, pri: 0,
                             task: InboxTaskObject(title: t.info.title, app: t.info.app, host: name), status: st), task: task)
    }

    /// Publishes a request (approval, confirmation, plan, choice, question, questions); returns its id.
    @discardableResult
    public func ask(_ task: String?, text: String, ask a: InboxAsk, pri: Int = 2) -> String {
        let id = newID("a-")
        let t = task.flatMap { tasks[$0] }
        let m = InboxMessage(id: id, kind: InboxKind.ask, at: clock, text: text, replyTo: task, thread: t?.info.thread, agent: t?.info.agent ?? "Claude Code", pri: pri,
                             task: t.map { InboxTaskObject(title: $0.info.title, app: $0.info.app, host: name) }, ask: a)
        asks[id] = AskState(message: m)
        if let task {
            let waiting = tasks[task]?.info.waiting ?? []
            tasks[task]?.info.waiting = waiting + [id]
            publish(InboxMessage(id: newID("m-"), kind: InboxKind.status, at: clock, replyTo: task, thread: t?.info.thread, agent: t?.info.agent, pri: 0,
                                 status: InboxStatus(state: "waiting", ev: "waiting", ask: id)), task: task)
        }
        publish(m, task: task)
        return id
    }

    public func say(_ task: String, _ text: String, pri: Int = 1) {
        guard let t = tasks[task] else { return }
        publish(InboxMessage(id: newID("m-"), kind: InboxKind.text, at: clock, text: text, replyTo: task, thread: t.info.thread, agent: t.info.agent, pri: pri,
                             task: InboxTaskObject(title: t.info.title, app: t.info.app, host: name)), task: task)
    }

    public func finish(_ task: String, state: String = "done", text: String) {
        guard let t = tasks[task] else { return }
        tasks[task]?.info.state = state; tasks[task]?.info.result = text; tasks[task]?.info.updated = clock
        publish(InboxMessage(id: newID("r-"), kind: InboxKind.result, at: clock, text: text, replyTo: task, thread: t.info.thread, agent: t.info.agent,
                             task: InboxTaskObject(title: t.info.title, app: t.info.app, host: name), result: InboxResult(state: state)), task: task)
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
        if let task { tasks[task]?.info.waiting?.removeAll { $0 == askID } }
    }

    private func publish(_ m: InboxMessage, task: String?) {
        if let task { tasks[task]?.messages.append(m) }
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
        if dropping > 0 { dropping -= 1; throw InboxCallError.timedOut }
        guard inbox == aid else { throw InboxCallError.refused("not_accepting") }
        switch capability {
        case InboxWire.capPair: return try pair(args)
        case InboxWire.capQuery:
            guard devices[phoneAID] != nil else { throw InboxCallError.refused(InboxReason.notOwner) }
            return try query(try JSONDecoder().decode(InboxQuery.self, from: args))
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
        return try encode(InboxPairReply(ok: true, inbox: InboxInfo(aid: aid, name: name, version: "0.2.0", contract: "1.1", features: InboxWire.phoneFeatures)))
    }

    private func query(_ q: InboxQuery) throws -> Data {
        switch q.op {
        case "hello":
            if let f = q.features { devices[phoneAID]?.features = f }
            if let c = q.contract { devices[phoneAID]?.contract = c }
            if let n = q.name { devices[phoneAID]?.name = n }
            return try encode(InboxHelloReply(inbox: InboxInfo(aid: aid, name: name, version: "0.2.0", contract: "1.1", features: InboxWire.phoneFeatures), time: clock))
        case "sync":
            let since = q.since ?? 0
            if devices[phoneAID]?.features.contains("pull") == true { queue.removeAll { $0.device == phoneAID && $0.seq <= since } }
            let mine = queue.filter { $0.device == phoneAID && $0.seq > since }
            let page = Array(mine.prefix(20))
            let msgs = try page.map { try JSONSerialization.jsonObject(with: encode($0.message)) }
            return try encodeAny(["messages": msgs, "cursor": page.last?.seq ?? since, "more": mine.count > page.count] as [String: Any])
        case "tasks":
            let list = order.compactMap { tasks[$0]?.info }.filter { q.state == "all" || ($0.state == "open") == (q.state != "ended") }
            return try encodeAny(["tasks": try list.map { try JSONSerialization.jsonObject(with: encode($0)) }])
        case "pending":
            let open = asks.values.filter(\.open).map(\.message).sorted { $0.at < $1.at }
            return try encodeAny(["asks": try open.map { try JSONSerialization.jsonObject(with: encode($0)) }, "tasks": [Any]()] as [String: Any])
        case "task":
            guard let id = q.id, let t = tasks[id] else { throw InboxCallError.refused(InboxReason.unknown) }
            let stored = try t.messages.map { ["dir": "out", "received": $0.at, "message": try JSONSerialization.jsonObject(with: encode($0))] as [String: Any] }
            let inputs = t.inputs.map { ["task_id": id, "id": $0.id, "text": $0.text, "at": $0.at, "from": $0.from ?? "", "taken": false] as [String: Any] }
            return try encodeAny(["task": try JSONSerialization.jsonObject(with: encode(t.info)), "messages": stored, "asks": [Any](), "inputs": inputs] as [String: Any])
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
            guard let tid = m.replyTo, let t = tasks[tid] else { return try encode(InboxAck(id: m.id, task: "accepted")) }
            tasks[tid]?.inputs.append(InboxTaskDetail.Input(id: m.id, text: m.text ?? "", at: clock, from: devices[phoneAID]?.name))
            return try encode(InboxAck(id: m.id, task: t.info.state == "open" ? "input" : "accepted"))
        case InboxKind.task:
            guard m.task?.op == "cancel", let tid = m.replyTo, tasks[tid] != nil else { return try encode(InboxAck(id: m.id, task: "refused", reason: InboxReason.unknown)) }
            finish(tid, state: "cancelled", text: "Cancelled")
            return try encode(InboxAck(id: m.id, task: "cancelled"))
        default:
            return try encode(InboxAck(id: m.id))
        }
    }
}
