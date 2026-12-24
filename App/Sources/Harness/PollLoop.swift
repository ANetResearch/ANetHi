import Foundation
import HiCore

/// What the foreground loop needs of the node's foreground channels (connectivity v2 7.3 phase K1: the hub's push WebSocket and the
/// watch channel, `ANetHiBridge.NodeForegroundChannel`). Opened when the loop starts, closed when it stops (before the background
/// grace period begins); background wakes keep the drain by `POST /relay/poll` unchanged.
nonisolated protocol ForegroundChannel: AnyObject, Sendable {
    func open() async
    /// Synchronous: the node stops trusting the channel at once (a background drain must poll), before `close` completes.
    func markClosing()
    func close() async
    /// Rings when pushed mail was decided or acked, and when the channel goes up or down.
    var doorbell: AsyncStream<Void> { get }
    /// True while the hub's push channel carries this phone's mailbox.
    var isLive: Bool { get }
}

/// Foreground-only loop (spec 4.1: "only the foreground has a poll loop"). The first tick is a full wake (`.foreground`: recover, drain,
/// engine turns); later ticks are `runtime.poll()`. With a foreground channel that is live, a tick follows the channel's doorbell (at
/// the latest after `pushIdle`, or `inboxIdle` while an ANet Inbox is paired), and the drain it runs polls nothing; without one, or
/// while it is not live, the D3 cadence of `PollSchedule` applies as before. Started on `.active`, stopped on `.background` before the grace period begins.
actor PollLoop {
    typealias Sleeper = @Sendable (TimeInterval) async -> Void
    /// The longest a live channel leaves the loop without a tick (engine timers, the outbox, held items).
    static let pushIdle: TimeInterval = 300
    /// The same while an ANet Inbox is paired (design "Audible push" 4.3.9): a task that starts outside a session rings no doorbell (its
    /// `started` status has priority 0), so the Inbox's sync follows within about 10 s.
    static let inboxIdle: TimeInterval = 10

    /// How long a tick waits for the doorbell.
    static func bellTimeout(inboxPaired: Bool) -> TimeInterval { inboxPaired ? inboxIdle : pushIdle }

    private let runtime: HarnessRuntime
    private let isActive: @Sendable () async -> Bool
    private let sleep: Sleeper
    private let channel: (any ForegroundChannel)?
    private let inboxPaired: @Sendable () async -> Bool
    private var task: Task<Void, Never>?
    private var bellTask: Task<Void, Never>?
    private var rung = false
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var ticks = 0
    private(set) var consecutiveErrors = 0
    private(set) var lastDelay: TimeInterval?
    private(set) var bellTicks = 0
    /// The doorbell wait of the latest tick (nil without a live channel).
    private(set) var lastBellTimeout: TimeInterval?

    /// `isActive`: a task awaits a reply, or the Tasks page is open (-> 2 s instead of 20 s).
    init(runtime: HarnessRuntime, isActive: @escaping @Sendable () async -> Bool = { false },
         sleep: @escaping Sleeper = { try? await Task.sleep(for: .seconds($0)) }, channel: (any ForegroundChannel)? = nil,
         inboxPaired: @escaping @Sendable () async -> Bool = { false }) {
        self.runtime = runtime; self.isActive = isActive; self.sleep = sleep; self.channel = channel; self.inboxPaired = inboxPaired
    }

    var isRunning: Bool { task != nil }

    func start() {
        guard task == nil else { return }
        ticks = 0; consecutiveErrors = 0                // a new foreground stay begins with a full wake (recover)
        rung = false
        if let ch = channel {
            let bell = ch.doorbell
            bellTask = Task { [weak self] in for await _ in bell { await self?.ring() } }
        }
        task = Task { [weak self] in await self?.loop() }
    }

    func stop() {
        task?.cancel(); task = nil
        bellTask?.cancel(); bellTask = nil
        ring()
        if let ch = channel { ch.markClosing(); Task { await ch.close() } }
    }

    private func ring() {
        rung = true
        if let w = waiter { waiter = nil; w.resume() }
    }

    /// Returns when the doorbell rings or after `timeout`, whichever is first.
    private func waitForBell(timeout: TimeInterval) async {
        if rung { rung = false; return }
        let timer = Task { [weak self] in try? await Task.sleep(for: .seconds(timeout)); if !Task.isCancelled { await self?.ring() } }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in waiter = c }
        timer.cancel()
        rung = false
    }

    private func loop() async {
        if let ch = channel { await ch.open() }
        while !Task.isCancelled {
            await tick()
            if let ch = channel, ch.isLive {
                lastDelay = nil
                let timeout = Self.bellTimeout(inboxPaired: await inboxPaired())
                lastBellTimeout = timeout
                await waitForBell(timeout: timeout)
                bellTicks += 1
            } else {
                let delay = PollSchedule.interval(active: await isActive(), consecutiveErrors: consecutiveErrors)
                lastDelay = delay
                if channel != nil { await waitForBell(timeout: delay) } else { await sleep(delay) }
            }
        }
    }

    /// One tick. Exposed so tests drive the loop without time.
    @discardableResult func tick() async -> WakeSummary {
        let s = ticks == 0 ? await runtime.wake(reason: .foreground, deadline: .none) : await runtime.poll()
        // A first tick that merely joined a grace wake did not run `recover()`: do it again next tick.
        if !(s.joinedExisting && s.mode != .full(.foreground)) { ticks += 1 }
        if let d = s.drain, !d.finishedCleanly || (!d.errors.isEmpty && d.fetched == 0) { consecutiveErrors += 1 } else { consecutiveErrors = 0 }
        return s
    }
}
