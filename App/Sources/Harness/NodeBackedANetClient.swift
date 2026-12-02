import Foundation
import HiCore

/// The `ANetClient` `CommandBootstrap` uses when the harness is on (spec 8.4 C1). It carries what already works against the
/// fakes: inbound tasks and their end states arrive as `ANetEvent`s from `NodeEventBridge`; approvals are decided through
/// `ApprovalDecisionObserver` (the kernel hears about the decision there), so `decide` just acknowledges.
///
/// Sending a task to a peer (`send_task`) is C3 and is `.never` until interop I6 (spec 2.4, 4.2 item 2): `submit` answers
/// `.notPaired` while unpaired (the row stays QUEUED, copy unchanged) and `.unavailable` once paired. Not paired means
/// exactly what `UnpairedANetClient` does.
nonisolated final class NodeBackedANetClient: ANetClient, @unchecked Sendable {
    private let node: any ANetNodeControl
    private let stream: AsyncStream<ANetEvent>
    private let settings: HarnessSettings
    private let outbound: (any ANetClient)?

    /// `outbound` is the real node's client (`NodeANetClient`): it sends tasks and reports their delivery and results. The two
    /// event streams are merged; `.inbound` comes from `events` only (the runtime routes it), so the outbound copy is dropped.
    init(node: any ANetNodeControl, events: AsyncStream<ANetEvent>, outbound: (any ANetClient)? = nil, settings: HarnessSettings = .shared) {
        self.node = node; self.outbound = outbound; self.settings = settings
        guard let outbound else { stream = events; return }
        let (merged, cont) = AsyncStream<ANetEvent>.makeStream(bufferingPolicy: .unbounded)
        stream = merged
        Task { for await e in events { cont.yield(e) } }
        Task { for await e in outbound.events { if case .inbound = e { continue }; cont.yield(e) } }
    }

    var isPaired: Bool { settings.activeCache }

    func agents() async throws -> [AgentInfo] {
        await node.peers().filter { $0.pairing != .refused && ($0.role == .owner || $0.role == .trust) }
            .map { AgentInfo(id: $0.aid, name: $0.name) }
    }

    func submit(_ task: TaskSubmission) async throws -> RemoteTaskID {
        guard isPaired else { throw ANetError.notPaired }
        guard let outbound else { throw ANetError.unavailable }
        return try await outbound.submit(task)
    }

    func cancel(_ id: RemoteTaskID) async throws {
        guard isPaired else { throw ANetError.notPaired }
        guard let outbound else { throw ANetError.unavailable }
        try await outbound.cancel(id)
    }
    func decide(_ approval: ApprovalID, _ decision: ApprovalDecision) async throws {}
    var events: AsyncStream<ANetEvent> { stream }
}
