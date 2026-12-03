import Foundation
import HiCore
import UIKit

nonisolated enum HostScenePhase: Sendable { case active, inactive, background }

/// `UIApplication`'s background-time API behind a protocol, so the grace rules are unit tested.
@MainActor protocol BackgroundTimeProviding: AnyObject {
    var backgroundTimeRemaining: TimeInterval { get }
    /// Returns nil when the system refused. `expiration` may run on any queue.
    func beginTask(name: String, expiration: @escaping @Sendable () -> Void) -> Int?
    func endTask(_ id: Int)
}

@MainActor final class UIKitBackgroundTime: BackgroundTimeProviding {
    var backgroundTimeRemaining: TimeInterval { UIApplication.shared.backgroundTimeRemaining }
    func beginTask(name: String, expiration: @escaping @Sendable () -> Void) -> Int? {
        let id = UIApplication.shared.beginBackgroundTask(withName: name, expirationHandler: expiration)
        return id == .invalid ? nil : id.rawValue
    }
    func endTask(_ id: Int) { UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: id)) }
}

/// Scene phase -> harness phase (spec 4.1 table).
///
/// - `.active`: foreground. `PollLoop` runs; the first tick is a full wake.
/// - `.inactive`: NOTHING. The Face ID prompt, Control Center and system alerts make the scene inactive while an approval or an
///   LLM request is in flight; quiescing there would kill both.
/// - `.background` only: one grace period. `min(25 s, backgroundTimeRemaining - 3 s)`, read at entry and again in the
///   expiration handler (the 25 s is a guess, not a promise): quiesce, flush the outbox, ack, stop the poll, schedule the
///   next wake. One `beginBackgroundTask` per transition, never chained.
@MainActor
final class WakeHost {
    private let runtime: HarnessRuntime
    private let poll: PollLoop
    private let time: any BackgroundTimeProviding
    private let settings: HarnessSettings
    private(set) var phase: HostScenePhase?
    private var graceTask: Int?
    private var graceRun: Task<Void, Never>?
    /// The `.active` start (phase + poll start) still in flight. A grace period that begins right after it must wait for it,
    /// or the poll can start after the grace period stopped it and keep running in the background.
    private var activation: Task<Void, Never>?
    /// Budget the grace period was given at entry, and what the system still allowed when the handler fired (status/debug).
    private(set) var lastGraceBudget: TimeInterval?
    private(set) var remainingAtExpiry: TimeInterval?

    init(runtime: HarnessRuntime, poll: PollLoop, time: any BackgroundTimeProviding, settings: HarnessSettings = .shared) {
        self.runtime = runtime; self.poll = poll; self.time = time; self.settings = settings
    }

    static func graceBudget(remaining: TimeInterval) -> TimeInterval {
        max(0, min(HarnessSchedule.graceBudget, remaining - HarnessSchedule.refillFloor))
    }

    /// Returns the work started for this transition (tests await it; the app does not).
    @discardableResult
    func scenePhaseChanged(_ p: HostScenePhase) -> Task<Void, Never>? {
        defer { phase = p }
        switch p {
        case .inactive: return nil
        case .active:
            guard settings.enabled, phase != .active else { return nil }
            graceRun?.cancel()
            endGrace()
            let a = Task { [runtime, poll] in await runtime.setPhase(.foreground); await poll.start() }
            activation = a
            return a
        case .background:
            guard settings.enabled, settings.pairedCache, phase != .background else { return nil }
            return beginGrace()
        }
    }

    /// The harness was switched off: end any grace period, stop the poll and forget the phase so a later enable starts it again.
    func stopForDisable() {
        graceRun?.cancel()
        endGrace()
        phase = nil
        let p = poll
        Task { await p.stop() }
    }

    private func beginGrace() -> Task<Void, Never>? {
        guard graceTask == nil else { return nil }
        let rt = runtime
        let id = time.beginTask(name: "chat.anet.hi.grace", expiration: { [weak self] in
            rt.expireNow()                                   // flag + one quiesce, nothing awaited
            Task { @MainActor in self?.graceExpired() }
        })
        // Refused by the system: no time to flush, but the next wake is still scheduled (budget 0 skips the drain only).
        let budget = id == nil ? 0 : Self.graceBudget(remaining: time.backgroundTimeRemaining)
        lastGraceBudget = budget
        graceTask = id
        let p = poll
        let pendingActivation = activation
        let t = Task { [weak self] in
            await pendingActivation?.value
            await p.stop()
            // The runtime keeps 3 s back itself; the budget above already did, so hand it the system-side figure.
            _ = await rt.grace(deadline: .after(budget + HarnessSchedule.refillFloor))
            await MainActor.run { self?.endGrace() }
        }
        graceRun = t
        return t
    }

    private func graceExpired() {
        remainingAtExpiry = time.backgroundTimeRemaining     // second read of the budget, for the status line
        endGrace()
    }

    private func endGrace() {
        guard let id = graceTask else { return }
        graceTask = nil
        time.endTask(id)
        PlaceTracker.post(.wakeEnded)
    }
}
