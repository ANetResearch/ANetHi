import Foundation

// The four states of a task (ia-spec 4.2). One pure function decides the state of every task the phone shows: an Inbox session, an
// Inbox task, a vault task and a run of Hi. ANet One has the same function (`ui:task-list/taskStates.ts`); both are tested against the
// same fixture, `Tests/HiCoreTests/Fixtures/task-states.json` (ia-spec 4.4). A change to the rules changes both in the same release.

/// The only states shown anywhere (rule C7). The raw values are the fixture's names. Named for what is shown: `TaskState` is already
/// the vault's `TaskRecord.State`.
public enum TaskDisplayState: String, Codable, Sendable, Hashable, CaseIterable {
    case needsYou = "needs-you"
    case working
    case failed
    case done

    /// Key in the `Tasks` catalog of the app (ia-spec 6.1).
    public var labelKey: String {
        switch self {
        case .needsYou: "state.needsYou"
        case .working: "state.working"
        case .failed: "state.failed"
        case .done: "state.done"
        }
    }

    /// Key of the *Can continue* detail of a Failed task (ia-spec 6.1).
    public static let canContinueKey = "state.canContinue"
}

/// How the last turn of a task ended. `nil` in `TaskStateInput.outcome`: no turn has ended yet.
public enum TurnOutcome: String, Codable, Sendable, Hashable, CaseIterable {
    /// The turn ended normally.
    case ok
    /// The turn ended with an error.
    case error
    /// The owner stopped the turn.
    case stopped
    /// A restart or a lost connection interrupted the turn.
    case interrupted
}

/// What the rules of 4.2 read. Each source fills it from its own record (see the `vaultTask` and `inboxSession` builders).
public struct TaskStateInput: Codable, Sendable, Hashable {
    /// Open requests of the task and of its subtasks.
    public var openRequests: Int
    /// A turn runs, input is queued to run, or a subtask works.
    public var running: Bool
    /// How the last turn ended; `nil` while no turn has ended.
    public var outcome: TurnOutcome?
    /// A new message resumes the work. Read only for a Failed task.
    public var canContinue: Bool

    public init(openRequests: Int = 0, running: Bool = false, outcome: TurnOutcome? = nil, canContinue: Bool = false) {
        self.openRequests = openRequests; self.running = running; self.outcome = outcome; self.canContinue = canContinue
    }
}

/// The result of `deriveTaskState`: the state and whether *Can continue* is shown with it.
public struct DerivedTaskState: Codable, Sendable, Hashable {
    public var state: TaskDisplayState
    /// True only when `state` is `.failed`.
    public var canContinue: Bool

    public init(state: TaskDisplayState, canContinue: Bool = false) {
        self.state = state; self.canContinue = state == .failed && canContinue
    }
}

/// The rules of ia-spec 4.2, first match wins: an open request, then work in progress, then a last turn that did not end normally;
/// otherwise Done (also when no turn has ended yet). *Can continue* is kept only for a Failed task.
public func deriveTaskState(_ input: TaskStateInput) -> DerivedTaskState {
    if input.openRequests > 0 { return DerivedTaskState(state: .needsYou) }
    if input.running { return DerivedTaskState(state: .working) }
    switch input.outcome {
    case .some(.error), .some(.stopped), .some(.interrupted): return DerivedTaskState(state: .failed, canContinue: input.canContinue)
    case .some(.ok), .none: return DerivedTaskState(state: .done)
    }
}

// MARK: - Sources of the phone (ia-spec 4.2, derivation per source)

public extension TaskStateInput {
    /// A task of the vault: a task of Hi sent to a computer, or an agent task of an Inbox (`inbt_`). `openRequests`: the approvals and
    /// questions that wait for it. A draft or a task queued on the phone is Working (the row adds "Not sent: {reason}"); a cancelled
    /// task was stopped.
    static func vaultTask(_ state: TaskRecord.State, openRequests: Int = 0) -> TaskStateInput {
        switch state {
        case .draft, .queued, .sent, .running: TaskStateInput(openRequests: openRequests, running: true)
        case .done: TaskStateInput(openRequests: openRequests, outcome: .ok)
        case .failed: TaskStateInput(openRequests: openRequests, outcome: .error)
        case .cancelled: TaskStateInput(openRequests: openRequests, outcome: .stopped)
        }
    }

    /// A session of an Inbox (contract 1.2). `waiting` counts as one open request when the session lists none of its own. `idle` and
    /// `ended` are Done unless the last turn did not end normally: the session itself does not report an error, so `lastTurn` carries
    /// the state of its latest turn (the vault row of `InboxSession.latestTaskRef`, as `InboxMapping.taskState(turn:ended:)` maps
    /// `InboxTurnInfo.state`). A failed turn is Failed (error), a cancelled turn is Failed (stopped); any other state, or none, ends
    /// normally, because the session state says no turn runs. `resumable` is carried as *Can continue*, which the rules show only for a
    /// Failed task.
    static func inboxSession(_ info: InboxSessionInfo, lastTurn: TaskRecord.State? = nil, openRequests: Int = 0) -> TaskStateInput {
        let listed = max(openRequests, info.waiting?.count ?? 0)
        let resumable = info.resumable ?? false
        switch InboxSession.State(rawValue: info.state) ?? .idle {
        case .waiting: return TaskStateInput(openRequests: max(listed, 1), canContinue: resumable)
        case .working: return TaskStateInput(openRequests: listed, running: true, canContinue: resumable)
        case .idle, .ended: return TaskStateInput(openRequests: listed, outcome: Self.endedOutcome(lastTurn), canContinue: resumable)
        }
    }

    /// How the last turn of an idle or ended session ended, read from its vault state.
    static func endedOutcome(_ lastTurn: TaskRecord.State?) -> TurnOutcome {
        switch lastTurn {
        case .some(.failed): return .error
        case .some(.cancelled): return .stopped
        case .some(.draft), .some(.queued), .some(.sent), .some(.running), .some(.done), .none: return .ok
        }
    }
}
