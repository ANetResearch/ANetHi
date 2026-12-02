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

/// User taps Run on a task, then leaves the app: `BGContinuedProcessingTask` `chat.anet.hi.run.<runId>` (spec 4.1, Doc13 s4.3).
/// One continued run at a time; never for mailbox drains; never resubmitted by us. Progress is the kernel's own
/// `HarnessEvent.progress` (steps done of planned), never invented. System expiry marks the run paused, not failed, and the
/// run resumes from its checkpoint at the next wake.
@MainActor
@Observable
final class ContinuedRunController {
    enum RunState: Equatable { case idle, running(runID: String), paused(runID: String), finished(runID: String, success: Bool) }

    private(set) var state: RunState = .idle
    /// Set by the host: true while a continued task owns the run, so `LiveActivityBridge` does not start a second surface (Doc13 s2.6).
    var onOwnership: ((Bool) -> Void)?

    @ObservationIgnored private let runtime: () -> HarnessRuntime?
    @ObservationIgnored private var finisher: TaskFinisher?
    @ObservationIgnored private var handle: (any ContinuedTaskHandle)?
    @ObservationIgnored private var observerToken: Int?
    @ObservationIgnored private var observed: HarnessRuntime?
    @ObservationIgnored private(set) var supported = true

    init(runtime: @escaping () -> HarnessRuntime?) { self.runtime = runtime }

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

    // MARK: Start (user action)

    /// Registers the handler (allowed at intent time, Doc13 s2.3) and submits with strategy `.queue`. A failure to submit
    /// (simulator, not permitted) means "no background": the run simply continues while the app is on screen.
    @discardableResult
    func start(runID: String, title: String, subtitle: String, settings: HarnessSettings = .shared) -> Bool {
        guard settings.enabled, state == .idle || isTerminal else { return false }
        let id = Self.identifier(for: runID)
        // Registering one identifier twice raises: a paused run that is started again reuses the handler it registered the first time.
        let ok = Self.registeredIDs.claim(id) ? BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { [weak self] t in
            guard let t = t as? BGContinuedProcessingTask else { return }
            let h = SystemContinuedHandle(t)
            Task { @MainActor in self?.begin(runID: runID, handle: h) }
        } : true
        guard ok else { Self.registeredIDs.release(id); supported = false; return false }
        let req = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: subtitle)
        req.strategy = .queue
        do { try BGTaskScheduler.shared.submit(req); state = .running(runID: runID); return true }
        catch { supported = false; return false }
    }

    private var isTerminal: Bool {
        switch state { case .finished, .paused: true; default: false }
    }

    private func stopObserving() {
        if let t = observerToken { observed?.observers.remove(t) }
        observerToken = nil; observed = nil
    }

    // MARK: The handler body (the system calls it; so does `-HiSimulateWake continued`)

    /// Runs the task: engine turns for this run only, progress mirrored from `HarnessEvent.progress`. Returns when the run
    /// ended, the task expired, or the budget ran out.
    func begin(runID: String, handle h: any ContinuedTaskHandle, title: String? = nil, subtitle: String? = nil) {
        guard let rt = runtime() else { h.setTaskCompleted(success: false); return }
        let fin = TaskFinisher(h)
        finisher = fin; handle = h; observed = rt; state = .running(runID: runID); onOwnership?(true)
        h.progress.totalUnitCount = 5                       // a floor until the kernel reports its plan (Doc13 s4.3 item 3)
        h.progress.completedUnitCount = 0
        if let title, let subtitle { h.updateTitle(title, subtitle: subtitle) }

        h.setExpirationHandler { [weak self] in
            rt.expireNow()                                  // cancel flag + one quiesce; no await on the main actor
            fin.finish(success: false)
            Task { @MainActor in self?.markPaused(runID: runID) }
        }

        // The kernel's events reach us through the runtime's observers (the bridge owns the engine's stream).
        observerToken = rt.observers.add { [weak self] signal in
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
            _ = await rt.wake(reason: .continued, deadline: .after(Self.budget))
            await self?.wakeReturned(runID: runID)
        }
    }

    private func ended(runID: String, _ o: HarnessOutcome) {
        let success: Bool
        switch o { case .done: success = true; default: success = false }
        if case .parked = o { return }                      // waiting for approval: the task stays open until the wake returns
        handle?.progress.completedUnitCount = handle?.progress.totalUnitCount ?? 0
        finisher?.finish(success: success)
        state = .finished(runID: runID, success: success); onOwnership?(false)
        stopObserving()
    }

    /// The wake ended without the run ending (parked on an approval, or out of time): hand the task back, resumable.
    private func wakeReturned(runID: String) async {
        // The kernel's last events reach us through the bridge's pump a moment after `wake` returns: give them 2 s.
        for _ in 0..<40 {
            guard case .running(let r) = state, r == runID else { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard case .running(let r) = state, r == runID else { return }
        finisher?.finish(success: false)
        state = .paused(runID: runID); onOwnership?(false)
        stopObserving()
    }

    private func markPaused(runID: String) {
        if case .finished = state { return }
        state = .paused(runID: runID); onOwnership?(false)
        stopObserving()
    }
}
