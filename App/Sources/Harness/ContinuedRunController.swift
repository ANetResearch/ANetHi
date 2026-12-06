import BackgroundTasks
import Foundation
import HiCore

/// What `BGContinuedProcessingTask` offers beyond a plain task: a `Progress` the system shows, and a title. Behind a protocol
/// so tests and `-HiSimulateWake continued` drive the controller without the system.
nonisolated protocol ContinuedTaskHandle: BackgroundTaskHandle {
    var progress: Progress { get }
    func updateTitle(_ title: String, subtitle: String)
}

nonisolated final class SystemContinuedHandle: ContinuedTaskHandle, @unchecked Sendable {
    let task: BGContinuedProcessingTask
    init(_ t: BGContinuedProcessingTask) { task = t }
    var identifier: String { task.identifier }
    var progress: Progress { task.progress }
    func setExpirationHandler(_ h: @escaping @Sendable () -> Void) { task.expirationHandler = h }
    func setTaskCompleted(success: Bool) { task.setTaskCompleted(success: success) }
    func updateTitle(_ title: String, subtitle: String) { task.updateTitle(title, subtitle: subtitle) }
}

/// What the controller needs from "the thing that runs the agent": events, one bounded drive, and what to do when the time is up.
/// Two implementations: the node runtime (runs arriving from a computer) and the bare kernel (runs the owner started on the phone, with or
/// without `harness.enabled`).
nonisolated protocol ContinuedRunDriving: Sendable {
    /// Progress / end / park signals of runs; returns a token for `removeObserver`.
    func observe(_ f: @escaping @Sendable (RunSignal) -> Void) -> Int
    func removeObserver(_ token: Int)
    /// One bounded drive of the engine (`WakeReason.continued`). Returns when the work is done, parked, or `deadline` passed.
    func drive(deadline: Deadline) async
    /// The system took the time away (expiry, or the owner's Cancel: the two cannot be told apart). Synchronous start, safe on any queue:
    /// cancels what is in flight, quiesces once, and pauses `runID` (owner decision D2: no silent restart at the next wake). The task finishes when the pause is journaled.
    func expire(runID: String) -> Task<Void, Never>
}

/// Runs arriving over ANet (and, with the node on, local runs too): the existing `HarnessRuntime` wake.
nonisolated struct RuntimeDriver: ContinuedRunDriving {
    let runtime: HarnessRuntime
    func observe(_ f: @escaping @Sendable (RunSignal) -> Void) -> Int { runtime.observers.add(f) }
    func removeObserver(_ token: Int) { runtime.observers.remove(token) }
    func drive(deadline: Deadline) async { _ = await runtime.wake(reason: .continued, deadline: deadline) }
    func expire(runID: String) -> Task<Void, Never> {
        runtime.expireNow()                                   // cancel flag + one quiesce, no await on the main actor
        let engine = runtime.engine
        return Task {
            if let c = engine as? any HarnessControl { _ = await c.pause(HarnessRunID(raw: runID)) }
        }
    }
}

/// The kernel on its own: the owner started a run from the composer. No node, no `harness.enabled`.
nonisolated final class KernelDriver: ContinuedRunDriving, @unchecked Sendable {
    private let engine: any HarnessEngine
    private let observers = RunObservers()
    private let lock = NSLock()
    private var pump: Task<Void, Never>?
    private var tokens = 0

    init(engine: any HarnessEngine) { self.engine = engine }

    func observe(_ f: @escaping @Sendable (RunSignal) -> Void) -> Int {
        let t = observers.add(f)
        lock.withLock {
            tokens += 1
            if pump == nil {
                let stream = engine.events, obs = observers
                pump = Task {
                    for await e in stream {
                        switch e {
                        case .progress(let r, let done, let planned): obs.send(.progress(r, done: done, planned: planned))
                        case .runEnded(let r, let req, let o): obs.send(.ended(r, requestID: req, o))
                        case .parked(let r, let a): obs.send(.parked(r, approvalID: a))
                        default: break
                        }
                    }
                }
            }
        }
        return t
    }

    func removeObserver(_ token: Int) {
        observers.remove(token)
        lock.withLock {
            tokens -= 1
            if tokens <= 0 { pump?.cancel(); pump = nil; tokens = 0 }
        }
    }

    func drive(deadline: Deadline) async { _ = await engine.wake(.continued, deadline: deadline) }

    func expire(runID: String) -> Task<Void, Never> {
        let e = engine
        return Task {
            await e.quiesce()
            if let c = e as? any HarnessControl { _ = await c.pause(HarnessRunID(raw: runID)) }
        }
    }
}

/// `submit` on iOS 27 is `submitTaskRequest(_:)` (async, must not run on the main thread's critical path); the sync one is deprecated there.
nonisolated enum BackgroundTaskSubmitter {
    static func submit(_ request: BGTaskRequest) async throws {
        if #available(iOS 27, *) {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } else {
            try BGTaskScheduler.shared.submit(request)
        }
    }
}

/// The owner starts a run, then leaves the app: `BGContinuedProcessingTask` `chat.anet.hi.run.<runId>` (spec 4.1, Doc13 s4.3, doc 17 s9).
/// One continued run at a time; never for mailbox drains; never resubmitted by us. Progress is the kernel's own `HarnessEvent.progress`
/// (steps done of planned), never invented, and the system card's title and subtitle are the same words as our Live Activity (`mirror`).
///
/// Expiry and the owner's Cancel in the system card are the same callback: the run is quiesced and then PAUSED (owner decision D2), so it never
/// restarts by itself at the next wake; the Live Activity offers Resume. The controller's own `.paused` means "the task was handed back".
@MainActor
@Observable
final class ContinuedRunController {
    enum RunState: Equatable { case idle, running(runID: String), paused(runID: String), finished(runID: String, success: Bool) }

    private(set) var state: RunState = .idle
    /// Tells `PlaceTracker` (`continuedTaskStarted` / `continuedTaskExpired`). Replaceable for tests.
    @ObservationIgnored var raise: @Sendable (PlaceEvent) -> Void = { PlaceTracker.post($0) }

    @ObservationIgnored private let driver: () -> (any ContinuedRunDriving)?
    @ObservationIgnored private var finisher: TaskFinisher?
    @ObservationIgnored private var handle: (any ContinuedTaskHandle)?
    @ObservationIgnored private var observerToken: Int?
    @ObservationIgnored private var observing: (any ContinuedRunDriving)?
    @ObservationIgnored private var lastTitle: (String, String)?
    @ObservationIgnored private(set) var supported = true

    init(driver: @escaping () -> (any ContinuedRunDriving)?) { self.driver = driver }
    convenience init(runtime: @escaping () -> HarnessRuntime?) { self.init(driver: { runtime().map { RuntimeDriver(runtime: $0) } }) }

    /// Process-wide: `BGTaskScheduler.register` may be called once per identifier.
    nonisolated final class IDSet: @unchecked Sendable {
        private let lock = NSLock(); private var ids = Set<String>()
        /// true when `id` was not claimed before.
        func claim(_ id: String) -> Bool { lock.withLock { ids.insert(id).inserted } }
        func release(_ id: String) { lock.withLock { _ = ids.remove(id) } }
    }
    nonisolated static let registeredIDs = IDSet()

    static func identifier(for runID: String) -> String { BackgroundTaskCoordinator.continuedPrefix + runID }

    /// Time we ask for; the system decides, and may stop earlier. Minutes, not hours.
    static let budget: TimeInterval = 10 * 60

    var isActive: Bool { if case .running = state { true } else { false } }

    // MARK: Start (user action)

    /// Registers the handler (allowed at intent time, Doc13 s2.3) and submits with strategy `.queue`. A failure to submit
    /// (simulator, not permitted) means "no background": the run simply continues while the app is on screen.
    /// Works for any run, local or from a computer; it does not depend on `harness.enabled`.
    @discardableResult
    func start(runID: String, title: String, subtitle: String) async -> Bool {
        guard state == .idle || isTerminal else { return false }
        let id = Self.identifier(for: runID)
        // Registering one identifier twice raises: a paused run that is started again reuses the handler it registered the first time.
        let ok = Self.registeredIDs.claim(id) ? BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { @Sendable [weak self] t in
            // @Sendable: the system calls this on its own queue; an inferred @MainActor closure trapped there (device crash 2026-12-05).
            guard let t = t as? BGContinuedProcessingTask else { return }
            let h = SystemContinuedHandle(t)
            Task { @MainActor in self?.begin(runID: runID, handle: h, title: title, subtitle: subtitle) }
        } : true
        guard ok else { Self.registeredIDs.release(id); supported = false; return false }
        let req = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: subtitle)
        req.strategy = .queue
        do {
            state = .running(runID: runID)
            try await BackgroundTaskSubmitter.submit(req)
            return true
        } catch {
            if state == .running(runID: runID) { state = .idle }
            supported = false
            return false
        }
    }

    private var isTerminal: Bool {
        switch state { case .finished, .paused: true; default: false }
    }

    private func stopObserving() {
        if let t = observerToken { observing?.removeObserver(t) }
        observerToken = nil; observing = nil
    }

    // MARK: The handler body (the system calls it; so does `-HiSimulateWake continued`)

    /// Runs the task: engine turns, progress mirrored from `HarnessEvent.progress`. Returns when the run ended, the task expired, or the budget ran out.
    func begin(runID: String, handle h: any ContinuedTaskHandle, title: String? = nil, subtitle: String? = nil) {
        guard let d = driver() else { h.setTaskCompleted(success: false); return }
        let fin = TaskFinisher(h)
        finisher = fin; handle = h; observing = d; state = .running(runID: runID)
        raise(.continuedTaskStarted)
        h.progress.totalUnitCount = 5                       // a floor until the kernel reports its plan (Doc13 s4.3 item 3)
        h.progress.completedUnitCount = 0
        if let title, let subtitle { h.updateTitle(title, subtitle: subtitle); lastTitle = (title, subtitle) }

        h.setExpirationHandler { [weak self, raise] in
            guard fin.completions == 0 else { return }          // the task already ended on its own: a late expiry changes nothing
            raise(.continuedTaskExpired)                    // the card must stop saying "working" before iOS suspends us
            let pausing = d.expire(runID: runID)            // quiesce once, then pause (D2)
            fin.finish(success: false)
            Task { @MainActor in
                await pausing.value
                SystemPauses.shared.add(runID)              // continues by itself the next time Hi is opened (owner 2026-12-05)
                self?.markPaused(runID: runID)
            }
        }

        // The kernel's events reach us through the driver.
        observerToken = d.observe { [weak self] signal in
            switch signal {
            case .progress(let run, let done, let planned) where run.raw == runID:
                h.progress.totalUnitCount = Int64(max(planned, 1))
                h.progress.completedUnitCount = Int64(min(done, max(planned, 1)))
            case .ended(let run, _, let outcome) where run.raw == runID:
                Task { @MainActor in self?.ended(runID: runID, outcome) }
            default: break
            }
        }
        Task { [weak self] in
            await d.drive(deadline: .after(Self.budget))
            await self?.wakeReturned(runID: runID)
        }
    }

    /// The same words as the Live Activity. Called for every status the presence bridge sees; only the run this task owns is mirrored.
    func mirror(_ s: RunStatus, title: String, step: String) {
        guard case .running(let r) = state, r == s.run.raw, let h = handle else { return }
        if lastTitle?.0 != title || lastTitle?.1 != step { h.updateTitle(title, subtitle: step); lastTitle = (title, step) }
        h.progress.totalUnitCount = Int64(max(s.progress.planned, 1))
        h.progress.completedUnitCount = Int64(min(s.progress.done, max(s.progress.planned, 1)))
    }

    private func ended(runID: String, _ o: HarnessOutcome) {
        let success: Bool
        switch o { case .done: success = true; default: success = false }
        if case .parked = o { return }                      // waiting for approval: the task stays open until the wake returns
        handle?.progress.completedUnitCount = handle?.progress.totalUnitCount ?? 0
        finisher?.finish(success: success)
        state = .finished(runID: runID, success: success)
        stopObserving()
    }

    /// The wake ended without the run ending (parked on an approval, or out of time): hand the task back, resumable.
    private func wakeReturned(runID: String) async {
        // The kernel's last events reach us through the driver's pump a moment after `wake` returns: give them 2 s.
        for _ in 0..<40 {
            guard case .running(let r) = state, r == runID else { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard case .running(let r) = state, r == runID else { return }
        raise(.continuedTaskExpired)
        finisher?.finish(success: false)
        state = .paused(runID: runID)
        stopObserving()
    }

    private func markPaused(runID: String) {
        if case .finished = state { return }
        state = .paused(runID: runID)
        stopObserving()
    }
}
