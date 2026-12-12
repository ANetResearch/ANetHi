#if DEBUG
import Foundation
import HiAgent
import HiCore

// DEBUG-only doubles shared by `harness-selftest`, `-HiSimulateWake` and `ANetHiTests/HarnessRuntimeTests`.

nonisolated final class RecordingScheduler: WakeScheduling, @unchecked Sendable {
    private let lock = NSLock()
    private var _refreshes: [Date] = []
    private var _processing = 0
    var succeeds = true
    var refreshes: [Date] { lock.lock(); defer { lock.unlock() }; return _refreshes }
    var processingRequests: Int { lock.lock(); defer { lock.unlock() }; return _processing }
    func scheduleRefresh(earliest: Date) async -> Bool { lock.withLock { _refreshes.append(earliest) }; return succeeds }
    func scheduleProcessing() async -> Bool { lock.withLock { _processing += 1 }; return succeeds }
}

nonisolated final class RecordingNotifier: WakeNotifying, @unchecked Sendable {
    private let lock = NSLock()
    private var _waiting: [Int] = []
    private var _approvals = 0, _clears = 0
    private var _floors: [Date] = []
    var waiting: [Int] { lock.lock(); defer { lock.unlock() }; return _waiting }
    var approvals: Int { lock.lock(); defer { lock.unlock() }; return _approvals }
    var floors: [Date] { lock.lock(); defer { lock.unlock() }; return _floors }
    var clears: Int { lock.lock(); defer { lock.unlock() }; return _clears }
    func notifyWaiting(count: Int) async { lock.withLock { _waiting.append(count) } }
    func notifyApprovalWaiting() async { lock.withLock { _approvals += 1 } }
    func scheduleFloor(at date: Date) async { lock.withLock { _floors.append(date) } }
    func clearFloor() async { lock.withLock { _clears += 1 } }
}

/// Stands in for a `BGTask`: counts `setTaskCompleted` (the system crashes on a second call; the real code must never make one).
nonisolated final class RecordingTaskHandle: ContinuedTaskHandle, @unchecked Sendable {
    let identifier: String
    let progress = Progress()
    private let lock = NSLock()
    private var _completed: [Bool] = []
    private var expiration: (@Sendable () -> Void)?
    private var _titles: [String] = []
    init(identifier: String) { self.identifier = identifier }
    var completed: [Bool] { lock.lock(); defer { lock.unlock() }; return _completed }
    var titles: [String] { lock.lock(); defer { lock.unlock() }; return _titles }
    func setExpirationHandler(_ h: @escaping @Sendable () -> Void) { lock.lock(); expiration = h; lock.unlock() }
    func setTaskCompleted(success: Bool) { lock.lock(); _completed.append(success); lock.unlock() }
    func updateTitle(_ title: String, subtitle: String) { lock.lock(); _titles.append(title); lock.unlock() }
    /// What the system does when the time is up (or the user stops the task).
    func fireExpiration() { lock.lock(); let h = expiration; lock.unlock(); h?() }
}

/// Wraps a node and delays `drain`, so tests can overlap wakes and fire an expiration mid-drain.
nonisolated final class DelayedNode: ANetNodeControl, @unchecked Sendable {
    let inner: FakeNodeControl
    var drainDelay: TimeInterval
    init(_ inner: FakeNodeControl, drainDelay: TimeInterval) { self.inner = inner; self.drainDelay = drainDelay }
    func status() async -> NodeStatus { await inner.status() }
    var statusUpdates: AsyncStream<NodeStatus> { inner.statusUpdates }
    func configureHub(_ url: URL, expectedHubAID: String?) async throws { try await inner.configureHub(url, expectedHubAID: expectedHubAID) }
    func ownCard() async throws -> OwnCard { try await inner.ownCard() }
    func pair(_ invite: PairInvite) async throws -> PeerInfo { try await inner.pair(invite) }
    func peers() async -> [PeerInfo] { await inner.peers() }
    func removePeer(aid: String) async throws { try await inner.removePeer(aid: aid) }
    func setPolicy(_ p: InboundPolicyMode) async throws { try await inner.setPolicy(p) }
    func setSink(_ sink: (any InboundTaskSink)?) async { await inner.setSink(sink) }
    func respond(to inboundID: String, _ r: InboundResult) async throws { try await inner.respond(to: inboundID, r) }
    func unrespondedInbound() async -> [String] { await inner.unrespondedInbound() }
    func drain(reason: DrainReason, deadline: Deadline) async -> DrainReport {
        try? await Task.sleep(for: .seconds(drainDelay))
        return await inner.drain(reason: reason, deadline: deadline)
    }
    func forgetHub() async throws { try await inner.forgetHub() }
    func takeInboxWakes() async -> [String: UInt64] { await inner.takeInboxWakes() }
}

@MainActor final class FakeBackgroundTime: BackgroundTimeProviding {
    var backgroundTimeRemaining: TimeInterval
    private(set) var begun: [String] = []
    private(set) var ended: [Int] = []
    private(set) var expirations: [@Sendable () -> Void] = []
    var refuse = false
    init(remaining: TimeInterval) { backgroundTimeRemaining = remaining }
    func beginTask(name: String, expiration: @escaping @Sendable () -> Void) -> Int? {
        guard !refuse else { return nil }
        begun.append(name); expirations.append(expiration); return begun.count
    }
    func endTask(_ id: Int) { ended.append(id) }
}

/// Scripted node and kernel for DEBUG runs of the real runtime (C1). C3 swaps these for the real ones through `HarnessHost.assembly`.
nonisolated enum DebugHarnessParts {
    static let ownerAID = "b" + String(repeating: "o", count: 58)

    static func sampleInbound(_ n: Int, now: Date = Date()) -> [InboundTask] {
        (1..<(n + 1)).map { i in
            InboundTask(id: "in\(i)", fromAID: ownerAID, fromName: "Office computer", role: i == 1 ? .owner : .trust,
                        text: "Sample task \(i)", receivedAt: now)
        }
    }

    static func peers(paired: Bool) -> [PeerInfo] {
        paired ? [PeerInfo(aid: ownerAID, name: "Office computer", role: .owner, pairing: .active)] : []
    }

    static func make() -> HarnessParts {
        let paired = HarnessSettings.launchArgument("-HiHarnessPaired") == "1" || HarnessSettings.launchArgument("-HiSimulateWake") != nil
        let inbound = Int(HarnessSettings.launchArgument("-HiHarnessInbound") ?? "") ?? (HarnessSettings.launchArgument("-HiSimulateWake") != nil ? 3 : 0)
        let node = FakeNodeControl(status: NodeStatus(aid: "b" + String(repeating: "p", count: 58), state: paired ? .ready : .notSetUp),
                                   peers: peers(paired: paired))
        for t in sampleInbound(inbound) { node.enqueueInbound(t) }
        return HarnessParts(node: node, engine: FakeHarnessEngine())
    }
}
#endif

#if DEBUG
/// A model that needs no network or key: every request is answered with one short text message (`-HiHarnessFaux 1`).
/// Used by the end-to-end run against the local rig and by `harness-selftest` on the real kernel.
nonisolated enum FauxModelTransport {
    static let reply = "Faux model: done."
    static func make() -> HTTPTransport {
        { _ in
            let chunk1 = #"data: {"id":"faux","object":"chat.completion.chunk","created":1,"model":"deepseek-flash","choices":[{"index":0,"delta":{"role":"assistant","content":"\#(reply)"},"finish_reason":null}],"usage":null}"#
            let chunk2 = #"data: {"id":"faux","object":"chat.completion.chunk","created":1,"model":"deepseek-flash","choices":[{"index":0,"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15}}"#
            return HTTPExchange(status: 200, lines: AsyncThrowingStream { c in
                for l in [chunk1, "", chunk2, "", "data: [DONE]", ""] { c.yield(l) }
                c.finish()
            })
        }
    }
}
#endif

#if DEBUG
/// A kernel that records what the presence wiring asks of it (doc 17 s10). No journal, no model, no network.
nonisolated final class FakeControlEngine: HarnessEngine, HarnessControl, HarnessConnectivity, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    private var _statuses: [String: RunStatus] = [:]
    private var order: [String] = []
    private var subscribers: [UUID: (run: String?, cont: AsyncStream<RunStatus>.Continuation)] = [:]
    private var eventConts: [UUID: AsyncStream<HarnessEvent>.Continuation] = [:]
    var pauseResult: ControlResult = .applied
    var resumeResult: ControlResult = .applied
    var restored = 1
    /// Called on every `activeStatuses()`; lets a test change the world while `settle` polls.
    var onPoll: (() -> Void)?

    var calls: [String] { lock.withLock { _calls } }
    func record(_ s: String) { lock.withLock { _calls.append(s) } }

    // status
    func set(_ s: RunStatus) {
        let targets: [AsyncStream<RunStatus>.Continuation] = lock.withLock {
            if _statuses[s.run.raw] == nil { order.append(s.run.raw) }
            _statuses[s.run.raw] = s
            return subscribers.values.filter { $0.run == nil || $0.run == s.run.raw }.map(\.cont)
        }
        for c in targets { c.yield(s) }
    }
    /// Changes a status without telling the subscribers (a change the stream missed).
    func setSilently(_ s: RunStatus) {
        lock.withLock {
            if _statuses[s.run.raw] == nil { order.append(s.run.raw) }
            _statuses[s.run.raw] = s
        }
    }
    func status(of run: HarnessRunID) async -> RunStatus? { lock.withLock { _statuses[run.raw] } }
    func activeStatuses() async -> [RunStatus] {
        onPoll?()
        return lock.withLock { order.compactMap { _statuses[$0] }.filter { !$0.isFinished } }
    }
    func statusUpdates(for run: HarnessRunID?) -> AsyncStream<RunStatus> {
        let (stream, cont) = AsyncStream<RunStatus>.makeStream(bufferingPolicy: .bufferingNewest(32))
        let id = UUID()
        let current: [RunStatus] = lock.withLock {
            subscribers[id] = (run?.raw, cont)
            return order.compactMap { _statuses[$0] }.filter { (run == nil && !$0.isFinished) || $0.run == run }
        }
        for s in current { cont.yield(s) }
        cont.onTermination = { [weak self] _ in self?.lock.withLock { self?.subscribers[id] = nil } }
        return stream
    }

    // control
    func pause(_ run: HarnessRunID) async -> ControlResult { record("pause:\(run.raw)"); return pauseResult }
    func resume(_ run: HarnessRunID) async -> ControlResult { record("resume:\(run.raw)"); return resumeResult }
    func steer(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult { record("steer:\(run.raw)"); return .applied }
    func followUp(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult { record("followUp:\(run.raw)"); return .applied }
    func connectivityRestored() async -> Int { record("restored"); return restored }

    // engine
    func recover() async { record("recover") }
    func submit(_ input: HarnessInput) async throws -> HarnessRunID { HarnessRunID(raw: "run_" + input.requestID) }
    func wake(_ reason: WakeReason, deadline: Deadline) async -> WakeReport { record("wake:\(reason.rawValue)"); return WakeReport() }
    func quiesce() async { record("quiesce") }
    func deliverApproval(approvalID: String, allow: Bool, scope: ApprovalRecord.Scope) async { record("approval:\(approvalID):\(allow)") }
    func abort(_ run: HarnessRunID) async { record("abort:\(run.raw)") }
    func outcome(for requestID: String) async -> HarnessOutcome? { nil }
    var events: AsyncStream<HarnessEvent> {
        let (stream, cont) = AsyncStream<HarnessEvent>.makeStream(bufferingPolicy: .unbounded)
        let id = UUID()
        lock.withLock { eventConts[id] = cont }
        cont.onTermination = { [weak self] _ in self?.lock.withLock { self?.eventConts[id] = nil } }
        return stream
    }
    func emit(_ e: HarnessEvent) { for c in lock.withLock({ Array(eventConts.values) }) { c.yield(e) } }
    var nextWake: Date? { get async { nil } }
}

#endif
