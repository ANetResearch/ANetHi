import Foundation
import HiCore

/// The one entry every wake source goes through (spec 4.1): `wake(reason:deadline:)`.
///
///     recover -> drain -> route inbound -> engine turns -> respond -> account -> notify -> schedule next
///
/// Single flight (4.1a item 1): `WakeCoordinator` makes a second caller join the wake in flight. Budgets are enforced here,
/// 3 s before the system's (`HarnessSchedule.refillFloor`). Nothing runs when `harness.enabled` is false or the phone is
/// unpaired; nothing is scheduled then either.
actor HarnessRuntime {
    nonisolated let node: any ANetNodeControl
    nonisolated let engine: any HarnessEngine
    nonisolated let router: InboundTaskRouter
    nonisolated let bridge: NodeEventBridge
    nonisolated let coordinator = WakeCoordinator()
    private nonisolated let gate = QuiesceGate()
    /// Progress, end and park signals of runs, for listeners other than the bridge.
    nonisolated var observers: RunObservers { bridge.observers }
    private let settings: HarnessSettings
    private let scheduler: any WakeScheduling
    private let notifier: any WakeNotifying
    private let env: RuntimeEnvironment
    /// Where this process runs the agent (doc 17 s2): a refresh / processing / intent wake opens a bounded window and closes it again.
    private nonisolated let placeSink: @Sendable (PlaceEvent) -> Void
    private(set) var residency: ResidencyStatus
    private let residencyContinuation: AsyncStream<ResidencyStatus>.Continuation
    nonisolated let residencyUpdates: AsyncStream<ResidencyStatus>
    private var started = false
    /// Told after every finished wake that is not a poll tick (the push registration and the extension's mirror follow the node).
    private let afterWake: (@Sendable (WakeSummary) -> Void)?
    /// The paired ANet Inboxes (phase 4.1): the phone pulls what they queued for it in every wake.
    private nonisolated let inbox: (any InboxPulling)?
    private var lastInboxSync: Date?

    init(node: any ANetNodeControl, engine: any HarnessEngine, mirror: any InboundMirroring = NullInboundMirror(),
         scheduler: any WakeScheduling, notifier: any WakeNotifying, env: RuntimeEnvironment = .neutral,
         settings: HarnessSettings = .shared, inbox: (any InboxPulling)? = nil,
         placeSink: @escaping @Sendable (PlaceEvent) -> Void = { PlaceTracker.post($0) },
         afterWake: (@Sendable (WakeSummary) -> Void)? = nil) {
        self.node = node; self.engine = engine; self.scheduler = scheduler; self.notifier = notifier; self.inbox = inbox
        self.env = env; self.settings = settings; self.placeSink = placeSink; self.afterWake = afterWake
        router = InboundTaskRouter(engine: engine, mirror: mirror)
        bridge = NodeEventBridge(node: node, engine: engine, mirror: mirror)
        residency = ResidencyStatus(lastDrainAt: settings.lastDrainAt)
        (residencyUpdates, residencyContinuation) = AsyncStream<ResidencyStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let b = bridge
        router.onFirstAccept = { t in b.emitInbound(t) }
    }

    /// Wires the sink and the event pump. Idempotent. A runtime without `start()` still drains, but no task is handed on.
    func start() async {
        guard !started else { return }
        started = true
        await node.setSink(router)
        await bridge.setOnParked { [weak self] in await self?.parkedApproval() }
        await bridge.start()
    }

    // MARK: Entry points

    /// Every wake source calls this. Safe to call concurrently: callers join the one in flight.
    func wake(reason: WakeReason, deadline: Deadline) async -> WakeSummary {
        await run(.full(reason), deadline)
    }

    /// The foreground poll tick (`PollLoop`): drain and route only.
    func poll() async -> WakeSummary { await run(.poll, .none) }

    /// `.background` grace period (`WakeHost`): quiesce, flush the outbox, ack, schedule. `deadline` is already inside the system's.
    func grace(deadline: Deadline) async -> WakeSummary {
        // The engine must stop even when this joins a foreground wake in flight: cancel that one, quiesce once, then flush.
        coordinator.flight.current?.cancel()
        if gate.claim() { await engine.quiesce() }
        var s = await run(.grace, deadline)
        if s.mode != .grace { s = await run(.grace, deadline) }       // we only joined another wake: the flush is still owed
        return s
    }

    private func run(_ mode: WakeMode, _ deadline: Deadline) async -> WakeSummary {
        let window = Self.opensWakeWindow(mode)
        if window { placeSink(.wakeGranted) }
        let s = await coordinator.run(deadline: deadline) { [self] budget in await perform(mode, budget) }
        if window { placeSink(.wakeEnded) }
        if !s.joinedExisting, s.mode != .poll, s.skip == nil { afterWake?(s) }
        return s
    }

    /// A bounded wake that the system or the owner started while the app is not on screen: refresh, processing, intent, notification.
    /// (`.continued` has its own place; `.grace` is the scene leaving; the foreground ones are the place `localForeground`.)
    static func opensWakeWindow(_ m: WakeMode) -> Bool {
        guard case .full(let r) = m else { return false }
        switch r {
        case .refresh, .processing, .intent, .notification: return true
        case .launch, .foreground, .schedule, .continued: return false
        }
    }

    /// For `expirationHandler`s: synchronous, on any queue, never awaits. Flips the cancel flag of the wake in flight and
    /// starts at most one `engine.quiesce()` for it. Returns true when this call started the quiesce.
    @discardableResult
    nonisolated func expireNow() -> Bool {
        guard let b = coordinator.flight.current else { return false }
        b.cancel()
        guard gate.claim() else { return false }
        let e = engine
        Task { await e.quiesce() }
        return true
    }

    func setPhase(_ p: HarnessPhase) { residency.phase = p; publish() }
    func setBackgroundRefreshAvailable(_ v: Bool) { residency.backgroundRefreshAvailable = v; publish() }
    private func publish() { residencyContinuation.yield(residency) }

    // MARK: The wake

    private func perform(_ mode: WakeMode, _ budget: WakeBudget) async -> WakeSummary {
        var s = WakeSummary(mode: mode)
        guard settings.enabled else { s.skip = .disabled; return s }

        // 6. Protected data first (spec 4.1a item 6): a locked read error is never read as "missing".
        let unlocked = await env.protectedDataAvailable()
        residency.protectedDataAvailable = unlocked
        if !unlocked {
            residency.phase = .suspended; publish()
            s.skip = .locked
            if settings.pairedCache { await scheduleNext(&s, status: nil, backlog: 0) }
            return s
        }
        let inboxPaired = inbox?.isPaired ?? false
        let paired = await isPaired() || inboxPaired
        if paired != settings.pairedCache { settings.pairedCache = paired }
        let active = await node.peers().contains { $0.pairing == .active && ($0.role == .owner || $0.role == .trust) }
        if active != settings.activeCache { settings.activeCache = active }
        guard paired else { s.skip = .unpaired; residency.phase = .suspended; publish(); return s }

        residency.phase = Self.phase(for: mode); publish()
        defer { if !Self.isForeground(mode) { residency.phase = .suspended; publish() } }

        // Doc12 s6.3: every wake begins with recover (counts a restart only when quiesced == 0).
        if case .full = mode { gate.reset(); await engine.recover() }

        let status = await node.status()
        let reason = mode.reason

        // 2. Join (PoW, register, key publish) is foreground only; a BG wake just records that it could not.
        if !Self.isForeground(mode), Self.needsJoin(status.state) {
            s.skip = .needsForegroundJoin
            await scheduleNext(&s, status: status, backlog: 0)
            return s
        }

        // Mailbox. A continued run is for one user-started run, never for mailbox drains (Doc13 s2.3).
        var drain: DrainReport?
        if reason != .continued {
            if budget.shouldStop { s.stoppedByDeadline = true }
            else { drain = await node.drain(reason: Self.drainReason(for: mode), deadline: budget.workDeadline) }
        }
        s.drain = drain

        // Engine turns (refresh: refuse a new provider request with < 10 s left, Doc13 s5).
        if let reason {
            let floor = reason == .refresh ? HarnessSchedule.minProviderTimeInRefresh : 0
            if budget.shouldStop || budget.workDeadline.remaining < floor { s.stoppedByDeadline = true }
            else { s.engine = await engine.wake(reason, deadline: budget.workDeadline) }
        }

        // Answer peers (idempotent; the event pump usually got there first).
        await bridge.reconcile()

        if let d = drain { account(d, mode: mode, &s) }
        if inboxPaired, let inbox { await syncInbox(inbox, mode: mode, budget: budget, &s) }
        if budget.isCancelled { s.stoppedByDeadline = true }

        await notifyIfNeeded(&s, drain: drain)

        if mode != .poll {
            let backlog = status.outboxPending + status.inboundHeld + (drain?.held ?? 0)
            await scheduleNext(&s, status: status, backlog: backlog)
        }
        return s
    }

    // MARK: Pieces

    /// The ANet Inbox (phase 4.1, design 6.2): fetch and apply what every paired Inbox queued for this phone, within the wake's budget.
    /// A foreground poll tick syncs at most every `inboxPollSpacing`; the scene leaving (grace) and a continued run do not sync. A wake by
    /// a content-free push (`.notification`, item 4.4) is an ordinary wake here: it syncs, and the client posts the notifications.
    private func syncInbox(_ inbox: any InboxPulling, mode: WakeMode, budget: WakeBudget, _ s: inout WakeSummary) async {
        if mode == .grace || mode.reason == .continued { return }
        let now = env.now()
        if mode == .poll, let last = lastInboxSync, now.timeIntervalSince(last) < Self.inboxPollSpacing { return }
        if budget.shouldStop { s.stoppedByDeadline = true; return }
        let end = min(budget.workDeadline.at, now.addingTimeInterval(mode == .poll ? Self.inboxPollWindow : Self.inboxWakeWindow))
        lastInboxSync = now
        let r = await inbox.sync(deadline: end, background: !Self.isForeground(mode))
        s.inbox = r
        if r.notified > 0 { s.notified = true }
        if r.applied > 0 { s.mailFound = true; settings.emptyDrains = 0 }
        if r.stoppedByDeadline, mode != .poll { s.stoppedByDeadline = true }
    }

    /// Foreground: one Inbox sync every 6 s at most, each given 12 s; any other wake gives it up to 25 s of its budget.
    static let inboxPollSpacing: TimeInterval = 6
    static let inboxPollWindow: TimeInterval = 12
    static let inboxWakeWindow: TimeInterval = 25

    private func isPaired() async -> Bool {
        await node.peers().contains { $0.pairing != .refused && ($0.role == .owner || $0.role == .trust) }
    }

    private func account(_ d: DrainReport, mode: WakeMode, _ s: inout WakeSummary) {
        s.mailFound = d.fetched > 0 || d.tasksReceived > 0
        residency.lastDrainAt = env.now(); residency.lastDrainReport = d
        settings.lastDrainAt = residency.lastDrainAt
        if s.mailFound { settings.emptyDrains = 0 }
        else if d.finishedCleanly, Self.countsTowardsBackoff(mode) { settings.emptyDrains += 1 }
        publish()
    }

    private func notifyIfNeeded(_ s: inout WakeSummary, drain: DrainReport?) async {
        guard settings.remind, !(await env.isForeground()) else { return }
        if case .full(let r) = s.mode, r == .refresh || r == .processing, let d = drain, s.mailFound {
            await notifier.notifyWaiting(count: max(d.fetched, d.tasksReceived)); s.notified = true
        }
        if let e = s.engine, e.stillParked > 0 { await notifier.notifyApprovalWaiting(); s.notified = true }
        if s.engine != nil {
            if let next = await engine.nextWake { await notifier.scheduleFloor(at: next) } else { await notifier.clearFloor() }
        }
    }

    private func scheduleNext(_ s: inout WakeSummary, status: NodeStatus?, backlog: Int) async {
        guard settings.enabled else { return }
        let earliest = env.now().addingTimeInterval(Self.refreshInterval(emptyDrains: settings.emptyDrains))
        let ok = await scheduler.scheduleRefresh(earliest: earliest)
        s.nextRefresh = ok ? earliest : nil
        if backlog > HarnessSchedule.processingBacklogThreshold { s.scheduledProcessing = await scheduler.scheduleProcessing() }
        let systemAllows = await env.backgroundRefreshAvailable()
        residency.backgroundRefreshAvailable = ok && systemAllows; publish()
    }

    private func parkedApproval() async {
        guard settings.enabled, settings.remind, !(await env.isForeground()) else { return }
        await notifier.notifyApprovalWaiting()
    }

    // MARK: Pure rules (unit tested)

    /// 15 min; after 3 empty drains it doubles with every further empty one, capped at 4 h. Any hit resets the count (spec 4.1).
    static func refreshInterval(emptyDrains n: Int) -> TimeInterval {
        guard n >= HarnessSchedule.emptyDrainsBeforeBackoff else { return HarnessSchedule.refreshEarliest }
        let doublings = n - HarnessSchedule.emptyDrainsBeforeBackoff + 1
        return min(HarnessSchedule.emptyDrainBackoffCap, HarnessSchedule.refreshEarliest * pow(2, Double(doublings)))
    }

    static func needsJoin(_ s: NodeState) -> Bool {
        switch s { case .notSetUp, .joining, .awaitingAdmission: true; default: false }
    }

    static func isForeground(_ m: WakeMode) -> Bool {
        switch m {
        case .poll: true
        case .grace: false
        case .full(let r): r == .launch || r == .foreground || r == .schedule
        }
    }

    static func countsTowardsBackoff(_ m: WakeMode) -> Bool {
        if case .full(let r) = m { return r == .refresh || r == .processing || r == .intent }
        return false
    }

    static func phase(for m: WakeMode) -> HarnessPhase {
        switch m {
        case .poll: .foreground
        case .grace: .grace
        case .full(let r):
            switch r {
            case .launch, .foreground, .schedule: .foreground
            case .refresh, .notification: .refresh
            case .processing: .processing
            case .continued: .continued
            case .intent: .intent
            }
        }
    }

    static func drainReason(for m: WakeMode) -> DrainReason {
        switch m {
        case .poll: .foreground
        case .grace: .grace
        case .full(let r):
            switch r {
            case .launch: .launch
            case .foreground, .schedule: .foreground
            case .refresh: .refresh
            case .processing: .processing
            case .continued: .continued
            case .intent: .intent
            case .notification: .manual
            }
        }
    }
}

/// What the runtime needs of the ANet Inbox client (`InboxANetClient`; a fake in tests).
nonisolated protocol InboxPulling: Sendable {
    var isPaired: Bool { get }
    func sync(deadline: Date, background: Bool) async -> InboxSyncReport
}

extension InboxANetClient: InboxPulling {}
