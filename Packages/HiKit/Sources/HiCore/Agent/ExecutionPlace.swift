import Foundation

// Where a run's code executes right now, and when work may leave the phone (docs/design/harness/17-agent-presence.md s2 and s3).
// Pure and synchronous: the app feeds it the facts it already observes (scene phase, BGTask callbacks, ANet results) and
// mirrors the answer into the Live Activity. Nothing here starts, stops or schedules anything.

/// Honest about iOS: only `localForeground` is unbounded. Every other place is granted by the system, for a time it chooses, or is not local at all.
public enum ExecutionPlace: String, Sendable, Codable, CaseIterable {
    /// The app is on screen. Full speed, until the owner leaves.
    case localForeground
    /// A user-started `BGContinuedProcessingTask` is running and the app is not on screen. Minutes, system decides, owner can cancel from the system UI.
    case localBackgroundContinued
    /// A bounded window: the grace period after backgrounding, a refresh or processing task, an intent, a push wake. Seconds to tens of seconds.
    case localWakeWindow
    /// The remaining work runs on an authorized ANet agent (a computer). The phone only waits for the result.
    case delegatedRemote
    /// Nothing runs. Everything is in the journal and the next wake continues from it.
    case suspendedCheckpointed
    case completed
    case failed

    public var isTerminal: Bool { self == .completed || self == .failed }
    /// True when this process may start a model request or a tool call right now.
    public var canRunLocally: Bool { self == .localForeground || self == .localBackgroundContinued || self == .localWakeWindow }
}

/// Who raises each event is in the doc table; the kernel raises only `runFinished`.
public enum PlaceEvent: Sendable, Equatable {
    case sceneActive
    /// `continuedTaskActive`: a BGContinuedProcessingTask owns the run, so the system keeps it going off screen.
    case sceneBackground(continuedTaskActive: Bool)
    case continuedTaskStarted
    /// Expiry by the system, or the owner's Cancel in the system UI (the two cannot be told apart).
    case continuedTaskExpired
    case wakeGranted
    case wakeEnded
    case delegated
    /// The remote agent answered (result or failure). `sceneActive`: the app is on screen when it arrives.
    case delegateReturned(sceneActive: Bool)
    case runFinished(success: Bool)
}

public enum PlaceMachine {
    /// The next place, or the same one when the event does not apply. Terminal places never change.
    public static func next(_ place: ExecutionPlace, _ event: PlaceEvent) -> ExecutionPlace {
        if place.isTerminal { return place }
        switch event {
        case .runFinished(let ok): return ok ? .completed : .failed
        case .sceneActive:
            return place == .delegatedRemote ? place : .localForeground
        case .sceneBackground(let continued):
            guard place == .localForeground else { return place }
            return continued ? .localBackgroundContinued : .localWakeWindow
        case .continuedTaskStarted:
            // Only the owner's tap starts it, on screen: the task is registered and takes over when the app leaves.
            return place == .suspendedCheckpointed || place == .localWakeWindow ? .localBackgroundContinued : place
        case .continuedTaskExpired:
            return place == .localBackgroundContinued ? .suspendedCheckpointed : place
        case .wakeGranted:
            return place == .suspendedCheckpointed ? .localWakeWindow : place
        case .wakeEnded:
            return place == .localWakeWindow ? .suspendedCheckpointed : place
        case .delegated:
            return place.canRunLocally ? .delegatedRemote : place          // a handoff needs the network, so it can only start while we run
        case .delegateReturned(let active):
            return place == .delegatedRemote ? (active ? .localForeground : .localWakeWindow) : place
        }
    }
}

/// Whether the rest of a run may leave the phone, or must wait on the journal (doc 17 s3). Pure: the app computes the inputs.
public struct DelegationInput: Sendable, Equatable {
    public enum OwnerPolicy: String, Sendable, Codable { case never, ask, always }
    public var policy: OwnerPolicy
    /// A paired computer agent the owner authorized for tasks from this phone, seen recently enough to expect an answer.
    public var authorizedAgentReachable: Bool
    /// A model request or a tool call is in flight right now (the handoff waits for the next boundary).
    public var callInFlight: Bool
    /// The run waits for the owner (approval or question): they are on the phone, so nothing moves.
    public var needsOwner: Bool
    /// Any step still to run needs a phone-only tool (memory, approvals, this phone's wakes).
    public var remainingNeedsPhoneOnlyTools: Bool
    /// The checkpoint summary that would travel passed the privacy guard.
    public var checkpointPassesPrivacy: Bool
    /// The owner paused the run.
    public var paused: Bool
    public init(policy: OwnerPolicy, authorizedAgentReachable: Bool, callInFlight: Bool, needsOwner: Bool, remainingNeedsPhoneOnlyTools: Bool,
                checkpointPassesPrivacy: Bool, paused: Bool = false) {
        self.policy = policy; self.authorizedAgentReachable = authorizedAgentReachable; self.callInFlight = callInFlight; self.needsOwner = needsOwner
        self.remainingNeedsPhoneOnlyTools = remainingNeedsPhoneOnlyTools; self.checkpointPassesPrivacy = checkpointPassesPrivacy; self.paused = paused
    }
}

public enum DelegationDecision: Sendable, Equatable {
    /// Hand the rest over, and tell the owner (a notice, never silent). `askFirst` when the owner chose "ask each time".
    case delegate(askFirst: Bool)
    /// Wait on the journal. `retryAtBoundary`: the only blocker is a call in flight, so ask again after it settles.
    case suspend(reason: SuspendReason, retryAtBoundary: Bool)
    public enum SuspendReason: String, Sendable, Codable {
        case ownerPolicy, noAuthorizedAgent, needsOwner, needsPhoneOnlyTools, privacy, paused, callInFlight
    }
}

public enum DelegationPolicy {
    /// Evaluated when the local place is about to end (the app leaves the screen, a continued task expires, a wake window closes).
    /// The order is the order of the reasons shown to the owner.
    public static func decide(_ i: DelegationInput) -> DelegationDecision {
        if i.paused { return .suspend(reason: .paused, retryAtBoundary: false) }
        if i.needsOwner { return .suspend(reason: .needsOwner, retryAtBoundary: false) }
        if i.policy == .never { return .suspend(reason: .ownerPolicy, retryAtBoundary: false) }
        if !i.authorizedAgentReachable { return .suspend(reason: .noAuthorizedAgent, retryAtBoundary: false) }
        if i.remainingNeedsPhoneOnlyTools { return .suspend(reason: .needsPhoneOnlyTools, retryAtBoundary: false) }
        if !i.checkpointPassesPrivacy { return .suspend(reason: .privacy, retryAtBoundary: false) }
        if i.callInFlight { return .suspend(reason: .callInFlight, retryAtBoundary: true) }       // never mid-tool-call
        return .delegate(askFirst: i.policy == .ask)
    }
}
