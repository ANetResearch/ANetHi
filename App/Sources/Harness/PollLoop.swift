import Foundation
import HiCore

/// Foreground-only poll loop (spec 4.1: "only the foreground has a poll loop"; D3 cadence in `PollSchedule`).
/// The first tick is a full wake (`.foreground`: recover, drain, engine turns); later ticks are `runtime.poll()`.
/// Started on `.active`, stopped on `.background` before the grace period begins. Never faster than `PollSchedule.minimum`.
actor PollLoop {
    typealias Sleeper = @Sendable (TimeInterval) async -> Void
    private let runtime: HarnessRuntime
    private let isActive: @Sendable () async -> Bool
    private let sleep: Sleeper
    private var task: Task<Void, Never>?
    private(set) var ticks = 0
    private(set) var consecutiveErrors = 0
    private(set) var lastDelay: TimeInterval?

    /// `isActive`: a task awaits a reply, or the Tasks page is open (-> 2 s instead of 20 s).
    init(runtime: HarnessRuntime, isActive: @escaping @Sendable () async -> Bool = { false },
         sleep: @escaping Sleeper = { try? await Task.sleep(for: .seconds($0)) }) {
        self.runtime = runtime; self.isActive = isActive; self.sleep = sleep
    }

    var isRunning: Bool { task != nil }

    func start() {
        guard task == nil else { return }
        ticks = 0; consecutiveErrors = 0                // a new foreground stay begins with a full wake (recover)
        task = Task { [weak self] in await self?.loop() }
    }

    func stop() { task?.cancel(); task = nil }

    private func loop() async {
        while !Task.isCancelled {
            await tick()
            let delay = PollSchedule.interval(active: await isActive(), consecutiveErrors: consecutiveErrors)
            lastDelay = delay
            await sleep(delay)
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
