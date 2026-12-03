import Foundation
import HiCore

/// What a wake push may report to iOS (`UIBackgroundFetchResult`, without importing UIKit so the rules are plain unit tests).
nonisolated enum PushWakeResult: Sendable, Equatable { case newData, noData, failed }

/// `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)` (design 18 section 7.3 item 3): one bounded wake. Poll the hub,
/// route inbound tasks, let the harness advance runs, quiesce, and answer the system exactly once, inside its ~30 s.
///
/// A silent push is a HINT: it may be late, dropped, coalesced or never come after a force-quit, so nothing depends on it. The wake joins
/// whatever wake is already running (`WakeCoordinator`), so a push during a foreground poll does not drain twice.
nonisolated enum PushWake {
    /// The work gets this long (it stops 3 s earlier still, `HarnessSchedule.refillFloor`); Apple gives about 30 s.
    static let budget: TimeInterval = 25
    /// After the budget the work gets this long to unwind before the handler is answered anyway.
    static let grace: TimeInterval = 2

    /// The relay's wake payload is exactly `{"aps":{"content-available":1}}`; anything else with the flag is accepted too (an alert push
    /// opens the same path when the app is in the foreground). A payload without the flag is not ours to act on.
    static func isWake(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let aps = userInfo["aps"] as? [String: Any] else { return false }
        if let n = aps["content-available"] as? NSNumber { return n.intValue == 1 }
        return (aps["content-available"] as? Int) == 1
    }

    static func result(for s: WakeSummary?) -> PushWakeResult {
        guard let s else { return .noData }                              // no runtime: harness off, or it could not be assembled
        switch s.skip {
        case .locked?: return .failed                                    // protected data unavailable: could not look
        case .disabled?, .unpaired?, .needsForegroundJoin?: return .noData
        case nil: break
        }
        if let d = s.drain, !d.finishedCleanly, d.fetched == 0 { return .failed }
        if s.mailFound || (s.engine.map { $0.ranTurns > 0 || $0.finishedRuns > 0 } ?? false) { return .newData }
        return .noData
    }

    /// Runs `wake` against `deadline` and answers through `finish` exactly once.
    /// - `expire`: the system's expiration handler or our own timer fired: flips the cancel flag and starts one quiesce, awaits nothing.
    /// - `settle`: after the wake returned, in the background only: quiesce, so nothing is half done when the process is suspended.
    /// Returns the task so a test can await it.
    @discardableResult
    static func run(budget: TimeInterval = PushWake.budget, grace: TimeInterval = PushWake.grace,
                    wake: @escaping @Sendable (Deadline) async -> WakeSummary?,
                    expire: @escaping @Sendable () -> Void,
                    settle: @escaping @Sendable () async -> Void,
                    finish: @escaping @Sendable (PushWakeResult) -> Void) -> Task<Void, Never> {
        let once = Once()
        let work = Task { () -> Void in
            let summary = await wake(.after(budget))
            await settle()
            if once.claim() { finish(result(for: summary)) }
        }
        let timer = Task { () -> Void in
            try? await Task.sleep(for: .seconds(budget + grace))
            guard !Task.isCancelled, once.claim() else { return }
            expire()
            finish(.failed)
            work.cancel()
        }
        return Task { await work.value; timer.cancel() }
    }

    nonisolated final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var done = false
        func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
    }
}
