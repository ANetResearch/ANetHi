import Foundation

// Presence and run control (docs/design/harness/17-agent-presence.md). Additive to the frozen WP0 contract: `HarnessEngine` and
// `HarnessEvent` are untouched; a kernel that can pause, steer and report status also conforms to `HarnessControl`.

/// What the agent is doing for the owner, in the words the Dynamic Island and the Lock Screen use. Derived, never stored.
public enum PresenceState: String, Sendable, Codable, CaseIterable {
    /// A request to the model is in flight (or the next step is being prepared).
    case thinking
    /// One of this phone's tools is running.
    case working
    /// The work is with another ANet agent (the `send_task` call, or a park on a `task:` signal).
    case delegating
    /// Nothing for the owner to do: a sleep, a retry after a network failure, or no process is driving the run right now.
    case waiting
    /// The run needs the owner: an approval or a question. The only presence that may use the interface red.
    case needsAttention
    /// The owner paused the run. It stays paused across relaunch until `resume`.
    case paused
    /// The run delivered its result.
    case completed
    /// The run ended without a result: an error, the restart limit, or the owner stopped it (see `RunEnding`).
    case failed
}

/// How a finished run ended. `stopped` is the owner's Stop (the kernel's `abort`): steps that already completed are kept.
public enum RunEnding: Sendable, Equatable, Codable {
    case done, failed(reason: String), stopped
}

/// Where the run is, finer than `PresenceState`, so the app can phrase a short step line from its own localized strings.
/// The kernel never emits user-facing text.
public enum RunStep: Sendable, Equatable, Codable {
    /// Not finished, and no driver in this process right now (suspended, or waiting for the next wake).
    case queued
    case model
    case tool(name: String)
    case delegate(name: String)
    case approval(id: String)
    case question
    /// Parked until `until` (a sleep, or the retry after a provider failure).
    case sleeping(until: Date?)
    case paused
    case finished(RunEnding)
}

public extension RunStep {
    /// The one mapping from step to presence (doc 17 s3). Paused wins over a pending approval: the owner stopped the run on purpose.
    var presence: PresenceState {
        switch self {
        case .queued: .waiting
        case .model: .thinking
        case .tool: .working
        case .delegate: .delegating
        case .approval, .question: .needsAttention
        case .sleeping: .waiting
        case .paused: .paused
        case .finished(.done): .completed
        case .finished: .failed
        }
    }
    var isFinished: Bool { if case .finished = self { true } else { false } }
}

/// Steps are settled tool calls plus the final reply. `planned` is an estimate: what is known to remain (calls the model has announced and
/// not finished) plus the final reply. It only grows while the run works and equals `done` once the run is over.
public struct RunProgress: Sendable, Equatable, Codable {
    public var done: Int
    public var planned: Int
    public init(done: Int, planned: Int) { self.done = done; self.planned = max(planned, done) }
    /// 0...1, never 1 before the run ends successfully.
    public var fraction: Double { planned <= 0 ? 0 : Double(done) / Double(planned) }
}

/// One snapshot of one run. Equatable so a subscriber can ignore repeats; `since` is when `presence` last changed (for `Text(timerInterval:)`).
public struct RunStatus: Sendable, Equatable, Codable {
    public var run: HarnessRunID
    public var requestID: String
    public var origin: HarnessOrigin
    public var presence: PresenceState
    public var step: RunStep
    public var progress: RunProgress
    /// The task in the owner's words. Treat as private: a Lock Screen may show it only if the owner allows.
    public var goal: String
    /// Pause was requested and a model request or tool call is still finishing. Presence is already `paused`.
    public var stopping: Bool
    /// Steering and follow-up messages journaled and not yet delivered to the model.
    public var queuedMessages: Int
    public var since: Date
    public init(run: HarnessRunID, requestID: String, origin: HarnessOrigin, presence: PresenceState, step: RunStep, progress: RunProgress, goal: String,
                stopping: Bool = false, queuedMessages: Int = 0, since: Date) {
        self.run = run; self.requestID = requestID; self.origin = origin; self.presence = presence; self.step = step; self.progress = progress
        self.goal = goal; self.stopping = stopping; self.queuedMessages = queuedMessages; self.since = since
    }
    public var isFinished: Bool { presence == .completed || presence == .failed }
}

public enum ControlResult: Sendable, Equatable {
    /// Journaled; takes effect at the next safe point (immediately when the run is idle).
    case applied
    /// Same request id seen before (steer, follow-up) or already in that state (pause, resume): nothing changed.
    case duplicate
    /// The run is finished; start a new run instead.
    case ended
    /// Unknown run, or the journal is unavailable.
    case notFound
    /// Empty or oversized message text.
    case invalid
}

/// Interrupt and observe a run (doc 17 s4, s6). `abort(_:)` of `HarnessEngine` is Stop.
public protocol HarnessControl: Sendable {
    /// Stops the run at the next safe point (after the tool call in flight; a model request in flight is cancelled and repeated on resume).
    /// Journaled: a relaunch finds the run still paused.
    func pause(_ run: HarnessRunID) async -> ControlResult
    func resume(_ run: HarnessRunID) async -> ControlResult
    /// Redirect: delivered as a user message at the next turn boundary, before the next model request. Journaled; idempotent by `requestID`.
    func steer(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult
    /// Inject: delivered as a user message when the agent would otherwise stop, so the current task is not cut short. Journaled; idempotent by `requestID`.
    func followUp(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult
    func status(of run: HarnessRunID) async -> RunStatus?
    /// Unfinished runs, oldest first.
    func activeStatuses() async -> [RunStatus]
    /// The current status first (when the run exists), then a new element on every change. `nil` = every run. Buffers only the newest elements.
    func statusUpdates(for run: HarnessRunID?) -> AsyncStream<RunStatus>
}

/// The network came back (doc 17 s5, doc 18 s3.1 E). A run parked on the provider-retry sleep (offline backoff) is made due now instead of waiting
/// out its delay; the caller then wakes the engine. Returns how many runs were brought forward.
public protocol HarnessConnectivity: Sendable {
    func connectivityRestored() async -> Int
}
