import Foundation
import HiCore
import ANetNode

/// `ANetClient` over the node: tasks go to a paired peer, results come back as events (spec 1.5).
public final class NodeANetClient: ANetClient, @unchecked Sendable {
    let node: ANetNode
    let mapper: EventMapper
    public var events: AsyncStream<ANetEvent> { mapper.events }

    init(node: ANetNode, mapper: EventMapper) { self.node = node; self.mapper = mapper }

    public var isPaired: Bool { node.hasUsablePeer }

    public func agents() async throws -> [AgentInfo] {
        await node.peers().filter { $0.role != .deny }.map { AgentInfo(id: $0.aid, name: $0.name.isEmpty ? String($0.aid.prefix(10)) : $0.name) }
    }

    /// The target is resolved by AID, then by name, then the owner peer (the user's own agent).
    func resolve(_ agent: String?, in peers: [NodePeer]) -> NodePeer? {
        let usable = peers.filter { $0.role != .deny }
        if let agent, !agent.isEmpty {
            if let p = usable.first(where: { $0.aid == agent }) { return p }
            if let p = usable.first(where: { $0.name == agent }) { return p }
        }
        return usable.first { $0.role == .owner } ?? usable.first
    }

    public func submit(_ task: TaskSubmission) async throws -> RemoteTaskID {
        guard let peer = resolve(task.agent, in: await node.peers()) else { throw ANetError.notPaired }
        do { return try await node.submit(taskID: task.taskID, to: peer.aid, text: task.text) }
        catch { throw ANetError.rejected(String(describing: error)) }
    }

    public func cancel(_ id: RemoteTaskID) async throws { try await node.cancel(taskID: id) }

    /// Approvals happen on the executing side; a remote task has none to decide here.
    public func decide(_ approval: ApprovalID, _ decision: ApprovalDecision) async throws {}
}
