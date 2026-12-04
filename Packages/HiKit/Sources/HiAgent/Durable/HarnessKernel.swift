import Foundation
import HiAgentCore
import HiCore

/// Everything the kernel needs from its surroundings, per run. `KernelServices.production` (HiKernelFactory) wires the real ones;
/// tests supply scripted tools, gate and provider.
public struct KernelServices: Sendable {
    public var tools: @Sendable (RunContext) -> [any HiTool]
    public var gate: @Sendable (RunContext) -> (@Sendable (BeforeToolCallContext) async -> GateDecision)?
    public var stream: @Sendable (RunContext) -> StreamFn
    public var summarizer: @Sendable (RunContext) -> Summarizer?
    /// Trust the run may use right now: min(cap, grant state), 0 when Hi is locked.
    public var effectiveTrust: @Sendable (RunContext) async -> TrustLevel
    /// Called when a run ends so the host can retire the hidden pseudo task and expire pending approvals.
    public var runEnded: @Sendable (RunContext, HarnessOutcome) async -> Void

    public init(tools: @escaping @Sendable (RunContext) -> [any HiTool], gate: @escaping @Sendable (RunContext) -> (@Sendable (BeforeToolCallContext) async -> GateDecision)? = { _ in nil },
                stream: @escaping @Sendable (RunContext) -> StreamFn, summarizer: @escaping @Sendable (RunContext) -> Summarizer? = { _ in nil },
                effectiveTrust: @escaping @Sendable (RunContext) async -> TrustLevel = { TrustLevel(clamping: $0.trustCap) },
                runEnded: @escaping @Sendable (RunContext, HarnessOutcome) async -> Void = { _, _ in }) {
        self.tools = tools; self.gate = gate; self.stream = stream; self.summarizer = summarizer; self.effectiveTrust = effectiveTrust; self.runEnded = runEnded
    }
}

public struct RunContext: Sendable, Equatable {
    public var runID: String, sessionID: String, requestID: String
    public var origin: HarnessOrigin
    public var trustCap: Int
    public var tainted: Bool
    public var goal: String
}

public struct HarnessKernelConfig: Sendable {
    public var model: ModelInfo
    public var thinking: ThinkingLevel = .off
    public var systemPrompt: String = KernelPrompt.system
    /// Date, time zone and the app's language, read when a run is submitted and added to its system message (`KernelPrompt.environment`). nil = none.
    public var promptEnvironment: (@Sendable () -> PromptEnvironment)?
    public var compaction = CompactionSettings()
    public var restartLimit = Recovery.restartLimit
    /// A run that needs more provider turns than this fails with `turn_limit` (runaway guard).
    public var maxTurns = 24
    /// `submit` starts driving by itself. Tests turn it off and call `wake`.
    public var autoStart = true
    /// A transient provider failure parks the run on a sleep this long instead of failing it (Doc12 s9.4).
    public var transientRetryDelay: TimeInterval = 60
    /// Consecutive failed provider attempts (no progress between them) before the run fails with the provider's error. The delay doubles each
    /// time up to `transientRetryCap`, so a phone that is offline for a while keeps its run parked on its last checkpoint (doc 17 s5).
    public var transientRetryLimit = 12
    public var transientRetryCap: TimeInterval = 900
    /// Tools whose execution is a hand-over to another ANet agent (presence `delegating` while they run).
    public var delegatingTools: Set<String> = ["send_task"]
    /// Read-only, replay-safe and slow (20-40 s): a pause cancels a call of these at once instead of waiting for it (round 5).
    public var interruptibleTools: Set<String> = ["web_search", "web_fetch"]
    public var maxTokens: Int? = 4096
    public init(model: ModelInfo) { self.model = model }
}

/// The resident kernel: `HarnessEngine` over the journal, session store, signals and wake rows. One instance per process; the main app is the
/// single writer (spec D1). Methods are safe to call from any task.
public final class HarnessKernel: HarnessEngine, HarnessControl, @unchecked Sendable {
    public let database: HarnessDatabase
    public let store: SessionStore
    public let journal: Journal
    public let signals: SignalStore
    public let wakes: WakeScheduler
    let inbox: RunInbox
    let services: KernelServices
    let config: HarnessKernelConfig
    let clock: @Sendable () -> Date
    var crashHook: CrashHook?

    public let events: AsyncStream<HarnessEvent>
    private let continuation: AsyncStream<HarnessEvent>.Continuation

    let lock = NSLock()
    private var activeRuns: [String: ActiveRun] = [:]
    private var quiescing = false
    private var aborting: Set<String> = []
    private let mutex = AsyncMutex()
    private var autoTask: Task<Void, Never>?
    private var rerun = false
    /// Runs the owner paused (mirror of `h_control`, loaded at open; the kernel is the only writer).
    private var paused: Set<String> = []
    var live: [String: LiveRun] = [:]
    var lastStatus: [String: RunStatus] = [:]
    var subscribers: [UUID: (run: String?, cont: AsyncStream<RunStatus>.Continuation)] = [:]

    /// A drive that is under way. `agent` is set once the loop exists; before that (finishing pending tool calls) `cancel` stops the work.
    final class ActiveRun: @unchecked Sendable {
        private let lock = NSLock()
        private var _agent: Agent?, _cancel: (@Sendable () -> Void)?, _flags: DriveFlags?
        init(_ a: Agent? = nil) { _agent = a }
        var agent: Agent? { get { lock.withLock { _agent } } set { lock.withLock { _agent = newValue } } }
        var cancel: (@Sendable () -> Void)? { get { lock.withLock { _cancel } } set { lock.withLock { _cancel = newValue } } }
        var flags: DriveFlags? { get { lock.withLock { _flags } } set { lock.withLock { _flags = newValue } } }
        /// Tool calls a pause cut short in this drive (an interruptible call cancelled, or a call refused between two calls of a batch). Their
        /// pause-marker result is never committed, whatever the pause flag says by the time the listener sees it: a quick Resume must not turn
        /// the marker into a real error result (the call would never be repeated).
        private var _cut: Set<String> = []
        func markCut(_ callID: String) { lock.withLock { _ = _cut.insert(callID) } }
        /// True (once) when `callID` was cut by a pause.
        func takeCut(_ callID: String) -> Bool { lock.withLock { _cut.remove(callID) != nil } }
    }

    public init(database: HarnessDatabase, services: KernelServices, config: HarnessKernelConfig, clock: @escaping @Sendable () -> Date = { Date() }, crashHook: CrashHook? = nil) {
        self.database = database; self.services = services; self.config = config; self.clock = clock; self.crashHook = crashHook
        store = SessionStore(database: database, clock: clock)
        journal = Journal(database: database, clock: clock)
        signals = SignalStore(database: database, clock: clock)
        wakes = WakeScheduler(database: database, clock: clock)
        inbox = RunInbox(journal: journal, store: store)
        (events, continuation) = AsyncStream<HarnessEvent>.makeStream(bufferingPolicy: .unbounded)
        paused = (try? journal.pausedRuns()) ?? []
    }

    public func setCrashHook(_ h: CrashHook?) { crashHook = h }
    func setAutoStartForTests(_ on: Bool) { autoStartOverride = on }
    var autoStartOverride: Bool?
    var autoStart: Bool { autoStartOverride ?? config.autoStart }

    // MARK: HarnessEngine

    public var nextWake: Date? { get async { wakes.next } }

    public func outcome(for requestID: String) async -> HarnessOutcome? {
        guard let r = try? journal.run(requestID: requestID) else { return nil }
        switch r.state { case .done, .failed: return r.outcome; case .parked: if case .needsInput? = r.outcome { return r.outcome }; return nil; case .running: return nil }
    }

    public func submit(_ input: HarnessInput) async throws -> HarnessRunID {
        if let r = try journal.run(requestID: input.requestID) { return HarnessRunID(raw: r.id) }
        let runID = "run_" + String(UUID().uuidString.lowercased().prefix(12))
        let provisional = RunContext(runID: runID, sessionID: "sess_" + runID, requestID: input.requestID, origin: input.origin, trustCap: min(3, max(0, input.trustCap)), tainted: input.tainted, goal: input.text)
        let trust = await services.effectiveTrust(provisional)
        let tools = services.tools(provisional).filter { $0.minTrust <= trust }.map(\.declaration)
        let prompt = config.systemPrompt + (config.promptEnvironment.map { "\n\n" + KernelPrompt.environment(now: clock(), $0()) } ?? "")
        let sys = Transcript.initialSystemMessage(prompt: prompt, tools: tools, timestamp: clock())
        let (run, isNew) = try inbox.submitNew(input, runID: runID, system: sys)
        if isNew {
            continuation.yield(.runStarted(HarnessRunID(raw: run.id), requestID: run.requestID))
            publishStatus(run.id)
            if autoStart { startAuto(reason: .foreground) }
        }
        return HarnessRunID(raw: run.id)
    }

    public func recover() async {
        await mutex.withLock { await self.recoverLocked() }
    }

    public func wake(_ reason: WakeReason, deadline: Deadline) async -> WakeReport {
        await mutex.withLock { await self.wakeLocked(reason, deadline) }
    }

    public func quiesce() async {
        let (agents, ids) = lock.withLock { () -> ([ActiveRun], [String]) in quiescing = true; return (Array(activeRuns.values), Array(activeRuns.keys)) }
        autoTask?.cancel()
        for a in agents { a.cancel?(); await a.agent?.abort() }
        // wait for drivers to unwind (they hold the mutex)
        await mutex.withLock { }
        for id in ids { try? journal.update(run: id, quiesced: true) }
        lock.withLock { quiescing = false }
    }

    public func deliverApproval(approvalID: String, allow: Bool, scope: ApprovalRecord.Scope) async {
        let key = "approval:" + approvalID
        let value: JSONValue = ["allow": .bool(allow), "scope": .string(scope.rawValue)]
        guard let r = try? signals.deliver(key: key, kind: "approval", value: value), r == .delivered else { return }
        do { try await crashHook?(.afterSignalBeforeWake) } catch { return }
        if autoStart { startAuto(reason: .notification) }
    }

    /// Delivers the owner's answer to an `ask` park. Not part of `HarnessEngine` (the frozen contract has no answer path); WP-C calls it.
    public func deliverAnswer(askKey: String, text: String) async -> DeliverResult {
        let r = (try? signals.deliver(key: askKey, kind: "ask", value: ["answer": .string(text)])) ?? .notFound
        if r == .delivered, autoStart { startAuto(reason: .notification) }
        return r
    }

    public func abort(_ run: HarnessRunID) async {
        lock.withLock { _ = aborting.insert(run.raw) }
        let a = lock.withLock { activeRuns[run.raw] }
        if let a { a.cancel?(); await a.agent?.abort(); return }
        // not driving: parked or waiting. End it here.
        guard let r = try? journal.run(id: run.raw), r.state == .running || r.state == .parked else { lock.withLock { _ = aborting.remove(run.raw) }; return }
        await mutex.withLock { await self.abortIdle(r) }
        lock.withLock { _ = aborting.remove(run.raw) }
    }

    // MARK: auto start

    func startAuto(reason: WakeReason) {
        lock.lock(); defer { lock.unlock() }
        if autoTask != nil { rerun = true; return }
        autoTask = Task { [weak self] in
            guard let self else { return }
            while true {
                _ = await self.wake(reason, deadline: .none)
                let again: Bool = self.lock.withLock {
                    if self.rerun && !Task.isCancelled { self.rerun = false; return true }
                    self.rerun = false; self.autoTask = nil; return false
                }
                if !again { return }
            }
        }
    }

    /// Awaits the auto-started driver (tests and the runtime's own `wake` calls use it to settle).
    public func settle() async { await autoTask?.value; await mutex.withLock { } }

    func emit(_ e: HarnessEvent) { continuation.yield(e) }
    func isQuiescing() -> Bool { lock.withLock { quiescing } }
    func isPaused(_ id: String) -> Bool { lock.withLock { paused.contains(id) } }
    func setPausedMirror(_ id: String, _ on: Bool) { lock.withLock { if on { _ = paused.insert(id) } else { paused.remove(id) } } }
    /// True when this run must stop at its next safe point: the process is suspending, or the owner paused this run.
    func isStopping(_ id: String) -> Bool { lock.withLock { quiescing || paused.contains(id) } }
    func activeRun(_ id: String) -> ActiveRun? { lock.withLock { activeRuns[id] } }
    func isAborting(_ id: String) -> Bool { lock.withLock { aborting.contains(id) } }
    func register(_ id: String, _ a: ActiveRun) { lock.withLock { activeRuns[id] = a } }
    func unregister(_ id: String) { lock.withLock { activeRuns[id] = nil } }
    func isActive(_ id: String) -> Bool { lock.withLock { activeRuns[id] != nil } }
}

/// FIFO async mutex: `wake`, `recover` and the auto driver never overlap.
final class AsyncMutex: @unchecked Sendable {
    private let lock = NSLock()
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func withLock<T>(_ body: @Sendable () async -> T) async -> T {
        await acquire()
        defer { release() }
        return await body()
    }
    private func acquire() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if !locked { locked = true; lock.unlock(); c.resume() }
            else { waiters.append(c); lock.unlock() }
        }
    }
    private func release() {
        lock.lock()
        if waiters.isEmpty { locked = false; lock.unlock() }
        else { let n = waiters.removeFirst(); lock.unlock(); n.resume() }
    }
}

extension RunInbox {
    /// Variant with caller-chosen ids (the kernel needs the id before the transaction to build the tool declarations).
    func submitNew(_ input: HarnessInput, runID: String, system: SystemMessage?) throws -> (run: RunRecord, isNew: Bool) {
        try journal.database.db.transaction {
            if let r = try journal.run(requestID: input.requestID) { return (r, false) }
            let sessionID = "sess_" + runID
            let cap = min(3, max(0, input.trustCap))
            let (run, isNew) = try journal.createRun(id: runID, sessionID: sessionID, requestID: input.requestID, origin: input.origin, trustCap: cap, tainted: input.tainted, goal: input.text)
            guard isNew else { return (run, false) }
            let h = try store.createSession(id: sessionID, trust: cap)
            if let system { try store.append(.message(.llm(.system(system))), to: h) }
            return (run, true)
        }
    }
}
