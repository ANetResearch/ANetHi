import Foundation

// WP0: public fakes so that DEBUG scenes and every WP's tests build against the frozen contract before the real node and kernel land.

/// Scripted `ANetNodeControl`: set the status and peers, inject inbound tasks, read back what the runtime did.
public final class FakeNodeControl: ANetNodeControl, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: NodeStatus
    private var _peers: [PeerInfo]
    private var _sink: (any InboundTaskSink)?
    private var _card: OwnCard
    private var _responded: [(id: String, result: InboundResult)] = []
    private var _handed: [String] = []
    private var _drains: [(reason: DrainReason, deadline: Deadline)] = []
    private var _pending: [InboundTask] = []
    private var _queuedWakes: [(aid: String, n: UInt64)] = []
    private var _wakes: [String: UInt64] = [:]
    private let continuation: AsyncStream<NodeStatus>.Continuation
    public let statusUpdates: AsyncStream<NodeStatus>
    /// Report returned by `drain` (counters are added to it from injected tasks).
    public var scriptedReport = DrainReport()
    /// When set, `pair`/`configureHub`/... throw this.
    public var scriptedError: (any Error)?

    public init(status: NodeStatus = NodeStatus(), peers: [PeerInfo] = [], card: OwnCard? = nil) {
        _status = status; _peers = peers
        _card = card ?? OwnCard(aid: "b" + String(repeating: "a", count: 58), hubURL: URL(string: "https://hub.example.org")!,
                                hubAID: "b" + String(repeating: "h", count: 58), name: "Phone")
        (statusUpdates, continuation) = AsyncStream<NodeStatus>.makeStream(bufferingPolicy: .bufferingNewest(8))
    }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    public func setStatus(_ s: NodeStatus) { locked { _status = s }; continuation.yield(s) }
    public func setPeers(_ p: [PeerInfo]) { locked { _peers = p } }
    /// Queue a task: it is offered to the sink at the next `drain`.
    public func enqueueInbound(_ t: InboundTask) { locked { _pending.append(t) } }
    /// Offer a task to the sink immediately (as a poll would). Throws what the sink throws.
    public func injectInbound(_ t: InboundTask) async throws {
        guard let sink = locked({ _sink }) else { return }
        try await sink.accept(t)
        locked { if !_handed.contains(t.id) { _handed.append(t.id) } }
    }
    /// Queue an ANet Inbox's wake: it arrives with the next `drain` (counted in `fetched` and `inboxWakes`).
    public func queueInboxWake(from aid: String, n: UInt64) { locked { _queuedWakes.append((aid, n)) } }
    /// An ANet Inbox's wake that arrives now, as through a drain outside the runtime (an Inbox call waiting for its answer).
    public func receiveInboxWake(from aid: String, n: UInt64) { locked { _wakes[aid] = n } }
    public func takeInboxWakes() async -> [String: UInt64] { locked { let w = _wakes; _wakes = [:]; return w } }
    public var responded: [(id: String, result: InboundResult)] { locked { _responded } }
    public var drainCalls: [(reason: DrainReason, deadline: Deadline)] { locked { _drains } }

    public func status() async -> NodeStatus { locked { _status } }
    public func configureHub(_ url: URL, expectedHubAID: String?) async throws {
        if let e = scriptedError { throw e }
        let u = try HubURLPolicy.validate(url)
        var s = locked { _status }; s.hubURL = u; s.hubAID = expectedHubAID; s.state = .joining(.pinHub); setStatus(s)
    }
    public func ownCard() async throws -> OwnCard { if let e = scriptedError { throw e }; return locked { _card } }
    public func pair(_ invite: PairInvite) async throws -> PeerInfo {
        if let e = scriptedError { throw e }
        let p: PeerInfo = locked {
            let role: PeerRole = _peers.contains { $0.role == .owner } ? .trust : .owner
            let p = PeerInfo(aid: invite.peerAID, name: invite.name ?? "Computer", role: role, pairing: .invited)
            _peers.removeAll { $0.aid == p.aid }; _peers.append(p)
            return p
        }
        return p
    }
    public func peers() async -> [PeerInfo] { locked { _peers } }
    public func removePeer(aid: String) async throws { locked { _peers.removeAll { $0.aid == aid } } }
    public func setPolicy(_ p: InboundPolicyMode) async throws { var s = locked { _status }; s.policy = p; setStatus(s) }
    public func setSink(_ sink: (any InboundTaskSink)?) async { locked { _sink = sink } }
    public func respond(to inboundID: String, _ r: InboundResult) async throws {
        locked { if !_responded.contains(where: { $0.id == inboundID }) { _responded.append((inboundID, r)) } }
    }
    public func unrespondedInbound() async -> [String] { locked { _handed.filter { id in !_responded.contains { $0.id == id } } } }
    public func drain(reason: DrainReason, deadline: Deadline) async -> DrainReport {
        let (sink, pending) = locked { () -> ((any InboundTaskSink)?, [InboundTask]) in
            _drains.append((reason, deadline)); let p = _pending; _pending = []; return (_sink, p)
        }
        var report = locked { scriptedReport }
        let wakes = locked { () -> [(aid: String, n: UInt64)] in let w = _queuedWakes; _queuedWakes = []; for x in w { _wakes[x.aid] = x.n }; return w }
        report.fetched += wakes.count; report.inboxWakes += wakes.count; report.acked += wakes.count
        for t in pending {
            report.fetched += 1
            do {
                try await sink?.accept(t)
                locked { if !_handed.contains(t.id) { _handed.append(t.id) } }
                report.tasksReceived += 1; report.acked += 1
            } catch {
                report.errors.append("accept_failed"); report.finishedCleanly = false
                locked { _pending.append(t) }
            }
        }
        var s = locked { _status }; s.lastPollAt = Date(); setStatus(s)
        return report
    }
    public func forgetHub() async throws {
        var s = locked { _status }; s.hubURL = nil; s.hubAID = nil; s.state = .notSetUp; setStatus(s)
    }
}

/// Scripted `HarnessEngine`. Event order for a submit: runStarted, progress(1/1), runEnded (or parked when `parkNext` is set).
public final class FakeHarnessEngine: HarnessEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var runs: [String: HarnessRunID] = [:]
    private var outcomes: [String: HarnessOutcome] = [:]
    private var _inputs: [HarnessInput] = []
    private var _calls: [String] = []
    private var _nextWake: Date?
    private var counter = 0
    private let continuation: AsyncStream<HarnessEvent>.Continuation
    public let events: AsyncStream<HarnessEvent>
    /// Outcome of every run. `.parked` makes the run wait for `deliverApproval`.
    public var scriptedOutcome: HarnessOutcome = .done(text: "ok")
    public var scriptedWake = WakeReport()
    public var submitError: (any Error)?
    /// When false, runs stay unfinished until `finish(requestID:_:)`.
    public var autoComplete = true

    public init() { (events, continuation) = AsyncStream<HarnessEvent>.makeStream(bufferingPolicy: .unbounded) }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    public var submitted: [HarnessInput] { locked { _inputs } }
    public var calls: [String] { locked { _calls } }
    public func setNextWake(_ d: Date?) { locked { _nextWake = d } }

    public func recover() async { locked { _calls.append("recover") } }
    public func submit(_ input: HarnessInput) async throws -> HarnessRunID {
        if let e = submitError { throw e }
        let (id, isNew): (HarnessRunID, Bool) = locked {
            _calls.append("submit")
            if let r = runs[input.requestID] { return (r, false) }
            counter += 1
            let r = HarnessRunID(raw: "run\(counter)")
            runs[input.requestID] = r; _inputs.append(input)
            return (r, true)
        }
        guard isNew else { return id }
        continuation.yield(.runStarted(id, requestID: input.requestID))
        if autoComplete { finish(requestID: input.requestID, scriptedOutcome) }
        return id
    }
    /// Ends (or parks) a run. Emits progress then `runEnded`, or `parked`.
    public func finish(requestID: String, _ outcome: HarnessOutcome) {
        guard let id = locked({ runs[requestID] }) else { return }
        if case .parked(let a) = outcome { continuation.yield(.parked(id, approvalID: a)); return }
        continuation.yield(.progress(id, done: 1, planned: 1))
        locked { outcomes[requestID] = outcome }
        continuation.yield(.runEnded(id, requestID: requestID, outcome))
    }
    public func wake(_ reason: WakeReason, deadline: Deadline) async -> WakeReport { locked { _calls.append("wake:\(reason.rawValue)") }; return locked { scriptedWake } }
    public func quiesce() async { locked { _calls.append("quiesce") } }
    public func deliverApproval(approvalID: String, allow: Bool, scope: ApprovalRecord.Scope) async {
        locked { _calls.append("approval:\(approvalID):\(allow)") }
    }
    public func abort(_ run: HarnessRunID) async { locked { _calls.append("abort:\(run.raw)") } }
    public func outcome(for requestID: String) async -> HarnessOutcome? { locked { outcomes[requestID] } }
    public var nextWake: Date? { get async { locked { _nextWake } } }
}
