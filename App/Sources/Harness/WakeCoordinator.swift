import Foundation
import HiCore

/// A running wake's time budget. Shared between the wake itself, a joiner that extends it (spec 4.1a item 1) and the
/// expiration handler, which runs on an arbitrary queue and must not await anything: so everything here is a lock and a flag.
nonisolated final class WakeBudget: @unchecked Sendable {
    private let lock = NSLock()
    private var at: Date
    private var cancelled = false

    init(_ deadline: Deadline) { at = deadline.at }

    /// The system-side deadline (before the 3 s safety margin is taken off).
    var deadline: Deadline { lock.lock(); defer { lock.unlock() }; return Deadline(at: at) }

    /// The deadline the work itself obeys: `HarnessSchedule.refillFloor` before the system's.
    var workDeadline: Deadline { Deadline(at: deadline.at.addingTimeInterval(-HarnessSchedule.refillFloor)) }

    /// A second wake that joins this one: the later deadline wins.
    func extend(to d: Deadline) { lock.lock(); at = max(at, d.at); lock.unlock() }

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// Atomic cancel flag (spec 4.1: "flips an atomic cancel flag on the Deadline").
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }

    /// Work should stop: cancelled, or inside the safety margin.
    var shouldStop: Bool { isCancelled || workDeadline.remaining <= 0 }
}

/// At most one `engine.quiesce()` between two `recover()`s: the expiration handler, the grace period and a cancelled wake can
/// all ask, and the kernel is told once (spec 7.4: "expiration -> quiesce() called once").
nonisolated final class QuiesceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var quiesced = false
    /// True for the first caller since the last `reset()`; that caller starts the quiesce.
    func claim() -> Bool { lock.withLock { if quiesced { return false }; quiesced = true; return true } }
    func reset() { lock.withLock { quiesced = false } }
}

/// What one wake did. Plain data so tests and the self-test can assert on it.
nonisolated enum WakeMode: Sendable, Equatable {
    case full(WakeReason)       // recover, drain, route, engine turns, respond, schedule
    case poll                   // foreground tick: drain and route only (the engine runs freely in the foreground)
    case grace                  // `.background` grace period: quiesce, flush, ack, schedule
}

nonisolated extension WakeMode {
    var reason: WakeReason? { if case .full(let r) = self { return r } else { return nil } }
}

nonisolated struct WakeSummary: Sendable, Equatable {
    enum Skip: String, Sendable { case disabled, unpaired, locked, needsForegroundJoin }
    var mode: WakeMode
    var skip: Skip?
    var drain: DrainReport?
    var engine: WakeReport?
    var stoppedByDeadline = false
    var mailFound = false
    var notified = false
    /// `earliestBeginDate` handed to the scheduler at the end of this wake (nil: nothing scheduled).
    var nextRefresh: Date?
    var scheduledProcessing = false
    var joinedExisting = false
    /// What the ANet Inbox sync of this wake did (nil: no Inbox paired, or not this kind of wake).
    var inbox: InboxSyncReport?
    /// ANet Inbox wakes (item 4.4) that this wake's sync answered.
    var inboxWakes = 0
    init(mode: WakeMode) { self.mode = mode }
}

/// Spec 4.1a item 1: `HarnessRuntime.wake` is serialised here. A second caller joins the wake in flight (its deadline
/// extends the budget) and gets the same summary; it never starts a second drain.
actor WakeCoordinator {
    private var current: (budget: WakeBudget, task: Task<WakeSummary, Never>)?
    private let registry = FlightRegistry()
    private(set) var joins = 0

    /// Synchronous view of the wake in flight, for the expiration handler.
    nonisolated var flight: FlightRegistry { registry }

    func run(deadline: Deadline, _ body: @escaping @Sendable (WakeBudget) async -> WakeSummary) async -> WakeSummary {
        if let c = current {
            c.budget.extend(to: deadline)
            joins += 1
            var s = await c.task.value
            s.joinedExisting = true
            return s
        }
        let budget = WakeBudget(deadline)
        let task = Task { await body(budget) }
        current = (budget, task)
        registry.set(budget)
        let s = await task.value
        current = nil
        registry.set(nil)
        return s
    }
}

nonisolated final class FlightRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var budget: WakeBudget?
    func set(_ b: WakeBudget?) { lock.lock(); budget = b; lock.unlock() }
    var current: WakeBudget? { lock.lock(); defer { lock.unlock() }; return budget }
}

// MARK: Seams (the real ones are BackgroundTaskCoordinator, LocalNotifier and UIKit; tests use recorders)

nonisolated protocol WakeScheduling: Sendable {
    /// Returns false when the system refused (simulator, Background App Refresh off, too many requests): "no background", never fatal.
    @discardableResult func scheduleRefresh(earliest: Date) async -> Bool
    @discardableResult func scheduleProcessing() async -> Bool
}

nonisolated protocol WakeNotifying: Sendable {
    /// Generic text, count only (spec 4.1a item 5). Never a peer name, task text or approval title.
    func notifyWaiting(count: Int) async
    func notifyApprovalWaiting() async
    /// Floor for `schedule_wake` and parked approvals: one local notification at `date` (replaces the previous one).
    func scheduleFloor(at date: Date) async
    func clearFloor() async
}

nonisolated struct RuntimeEnvironment: Sendable {
    var protectedDataAvailable: @Sendable () async -> Bool
    var isForeground: @Sendable () async -> Bool
    var backgroundRefreshAvailable: @Sendable () async -> Bool
    var now: @Sendable () -> Date
    static let neutral = RuntimeEnvironment(protectedDataAvailable: { true }, isForeground: { false },
                                            backgroundRefreshAvailable: { true }, now: { Date() })
}
