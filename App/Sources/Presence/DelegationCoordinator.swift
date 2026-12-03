import Foundation
import HiCore
import Observation

/// What happens to a run when this phone is about to lose its place (doc 17 s6; owner decision D4: the default is `never`).
///
/// The decision is `DelegationPolicy.decide` (pure, HiCore); this class only builds its input from what the app knows and acts on the answer:
/// - `suspend`: nothing to do, the journal keeps the run (the Live Activity already says "Continues when iOS allows").
/// - `delegate(askFirst: true)` (Settings: "Ask"): an `offer` that Home shows as a question when the app is on screen, ONLY when a hand-off
///   exists (`handoffAvailable`). **It does not exist yet**, so today no question is ever asked: asking "Continue on your computer?" and then
///   answering "not available" would pretend. The decision is still made and recorded (`decisions`), so the day the hand-off exists the
///   question appears without other changes. Settings says plainly that it is not available yet. Nothing is sent to a computer, nothing is claimed.
///
/// What is left for the real hand-off (doc 17 s6 "Mechanics", gaps G3, G5): a handoff API on the node (task with the goal and a privacy-checked
/// checkpoint summary), a park on `task:<ix>` plus a tool or wake that waits for it, and phone-only metadata on `HiTool` instead of the name list below.
@MainActor @Observable
final class DelegationCoordinator {
    static let shared = DelegationCoordinator()

    struct Offer: Equatable, Identifiable {
        var id: String { runID }
        var runID: String
        var computer: String?
    }

    enum HandoffResult: Equatable { case unavailable, accepted }

    struct Environment {
        var settings: PresenceSettings = .shared
        /// A paired computer agent the owner authorized for tasks from this phone, seen recently.
        var computerReachable: () -> Bool = { false }
        var computerName: () -> String? = { nil }
        /// Names of the tools this run has called so far.
        var toolsUsed: (String) -> [String] = { _ in [] }
        var handoff: (_ runID: String) async -> HandoffResult = { _ in .unavailable }
        /// A hand-off to a computer exists. Until it does, no offer is made (see the type's comment).
        var handoffAvailable: () -> Bool = { false }
        /// Says something short to the owner (a toast).
        var say: (String) -> Void = { _ in }
    }

    private(set) var offer: Offer?
    /// The last decision per run (tests, debug status).
    private(set) var decisions: [String: DelegationDecision] = [:]
    @ObservationIgnored var env: Environment
    @ObservationIgnored private var declined: Set<String> = []
    @ObservationIgnored private var retryAtBoundary: Set<String> = []

    init(env: Environment = Environment()) { self.env = env }

    /// Every tool the kernel ships runs on this phone (memory, approvals, this phone's wakes, the hub's task drafts): none can move. Until `HiTool` carries
    /// the metadata, the names are the metadata.
    static let phoneOnlyTools: Set<String> = Set(RunStepNames.keys.keys)

    // MARK: place exits

    /// `from` -> `to` happened (`PlaceTracker.onChange`). Evaluate when the local place is about to end: the app left the screen, or the
    /// system took the continued task / the wake window away.
    func placeChanged(from: ExecutionPlace, to: ExecutionPlace, statuses: [RunStatus]) {
        let leaving = (from == .localForeground && to != .localForeground && to != .delegatedRemote)
            || (to == .suspendedCheckpointed && from != .suspendedCheckpointed)
        guard leaving else { return }
        evaluate(statuses)
    }

    /// A run reached the boundary the last decision was waiting for (no call in flight any more).
    func statusChanged(_ s: RunStatus) {
        if s.isFinished { clearOffer(for: s.run.raw); retryAtBoundary.remove(s.run.raw); return }
        guard retryAtBoundary.contains(s.run.raw), ![.thinking, .working, .delegating].contains(s.presence) else { return }
        retryAtBoundary.remove(s.run.raw)
        evaluate([s])
    }

    func input(for s: RunStatus) -> DelegationInput {
        var tools = env.toolsUsed(s.run.raw)
        if case .tool(let n) = s.step { tools.append(n) }
        return DelegationInput(
            policy: env.settings.delegation,
            authorizedAgentReachable: env.computerReachable(),
            callInFlight: [.thinking, .working, .delegating].contains(s.presence),
            needsOwner: s.presence == .needsAttention,
            remainingNeedsPhoneOnlyTools: tools.contains { Self.phoneOnlyTools.contains($0) },
            // The summary that would travel does not exist yet; the guard runs when it is built, in the hand-off.
            checkpointPassesPrivacy: true,
            paused: s.presence == .paused)
    }

    func evaluate(_ statuses: [RunStatus]) {
        for s in statuses where !s.isFinished {
            let d = DelegationPolicy.decide(input(for: s))
            decisions[s.run.raw] = d
            switch d {
            case .suspend(_, let retry):
                if retry { retryAtBoundary.insert(s.run.raw) }
            case .delegate(let askFirst):
                guard askFirst, env.handoffAvailable(), offer == nil, !declined.contains(s.run.raw) else { continue }
                offer = Offer(runID: s.run.raw, computer: env.computerName())
            }
        }
    }

    // MARK: the owner's answer

    func accept() async {
        guard let o = offer else { return }
        offer = nil
        switch await env.handoff(o.runID) {
        case .unavailable: env.say(V4.pages("delegate.unavailable"))
        case .accepted: break
        }
    }

    func decline() {
        if let o = offer { declined.insert(o.runID) }
        offer = nil
    }

    private func clearOffer(for run: String) { if offer?.runID == run { offer = nil } }
}
