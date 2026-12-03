import Foundation
import HiCore
import Observation

/// Where this process runs the agent right now (doc 17 s2). The facts come from the places that already know them: the scene phase
/// (`HarnessLifecycle`), `ContinuedRunController`, `LocalAgent`'s background time, the node's wake windows (`HarnessRuntime`) and the
/// delegation hand-off. The table itself is `PlaceMachine` in HiCore; this class only feeds it and tells listeners what changed.
///
/// One place for the process, not one per run: a run's own end is its presence (`RunStatus`), so `runFinished` is never raised here.
@MainActor @Observable
final class PlaceTracker {
    static let shared = PlaceTracker()

    private(set) var place: ExecutionPlace
    /// Everything seen, oldest first (tests and the debug status line).
    private(set) var log: [(event: PlaceEvent, from: ExecutionPlace, to: ExecutionPlace)] = []
    /// Called after each change of place, on the main actor.
    @ObservationIgnored var onChange: ((_ from: ExecutionPlace, _ to: ExecutionPlace, _ event: PlaceEvent) -> Void)?

    init(place: ExecutionPlace = .localForeground) { self.place = place }

    func raise(_ e: PlaceEvent) {
        let from = place
        let to = PlaceMachine.next(from, e)
        log.append((e, from, to))
        if log.count > 64 { log.removeFirst(log.count - 64) }
        guard to != from else { return }
        place = to
        onChange?(from, to, e)
    }

    /// For callers that are not on the main actor (`HarnessRuntime`, `BackgroundTaskCoordinator`, expiration handlers). Events from one
    /// caller arrive in order; between callers the order is whatever the main actor sees.
    nonisolated static func post(_ e: PlaceEvent) {
        Task { @MainActor in PlaceTracker.shared.raise(e) }
    }

    // MARK: what the card says

    /// `AgentPresenceAttributes.ContentState.place` for a place. `computer` is the paired computer's name when a run is delegated.
    nonisolated static func presencePlace(_ p: ExecutionPlace, computer: String? = nil) -> PresencePlace {
        switch p {
        case .localForeground, .completed, .failed: .phone
        case .localBackgroundContinued, .localWakeWindow: .background
        case .delegatedRemote: computer.map(PresencePlace.remote) ?? PresencePlace(kind: .remote, name: nil)
        case .suspendedCheckpointed: .suspended
        }
    }
}
