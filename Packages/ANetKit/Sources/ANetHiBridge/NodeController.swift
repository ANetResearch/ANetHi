import Foundation
import HiCore
import ANetNode

/// `ANetNodeControl` over the node actor: type mapping plus the pairing flow (spec 3.4).
public final class NodeController: ANetNodeControl, @unchecked Sendable {
    let node: ANetNode
    public let statusUpdates: AsyncStream<NodeStatus>
    private var forward: Task<Void, Never>?

    init(node: ANetNode) {
        self.node = node
        let (s, c) = AsyncStream<NodeStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        statusUpdates = s
        let src = node.statusUpdates
        forward = Task { for await snap in src { c.yield(Self.status(snap)) }; c.finish() }
    }
    deinit { forward?.cancel() }

    public func status() async -> NodeStatus { Self.status(await node.status()) }

    public func configureHub(_ url: URL, expectedHubAID: String?) async throws {
        let v = try HiCore.HubURLPolicy.validate(url)
        try await node.configureHub(v, expectedHubAID: expectedHubAID)
    }

    public func ownCard() async throws -> OwnCard {
        let c = try await node.ownCard()
        return OwnCard(aid: c.aid, hubURL: c.hubURL, hubAID: c.hubAID, name: c.name)
    }

    public func pair(_ invite: PairInvite) async throws -> PeerInfo {
        let st = await node.status()
        if st.hubURL == nil || st.hubURL != invite.hubURL { try await configureHub(invite.hubURL, expectedHubAID: invite.hubAID) }
        let peer = try await node.addPeer(aid: invite.peerAID, name: invite.name ?? "", role: nil, hello: true)
        _ = await node.drain(reason: .manual, deadline: Date().addingTimeInterval(20))
        let now = (await node.peers().first { $0.aid == peer.aid }) ?? peer
        return Self.peer(now)
    }

    public func peers() async -> [PeerInfo] { await node.peers().map(Self.peer) }
    public func removePeer(aid: String) async throws { try await node.removePeer(aid: aid) }
    public func setPolicy(_ p: InboundPolicyMode) async throws { try await node.setPolicy(NodePolicy(rawValue: p.rawValue) ?? .closed) }

    public func setSink(_ sink: (any InboundTaskSink)?) async {
        await node.setSink(sink.map { SinkAdapter(inner: $0) })
    }

    public func respond(to inboundID: String, _ r: InboundResult) async throws {
        let o: InboundOutcome
        switch r {
        case .done(let t): o = .done(text: t)
        case .failed(let t): o = .failed(reason: t)
        case .needsInput(let q): o = .needsInput(question: q)
        case .rejected(let t): o = .rejected(reason: t)
        }
        try await node.respond(to: inboundID, o)
    }

    public func unrespondedInbound() async -> [String] { await node.unrespondedInbound() }

    public func drain(reason: DrainReason, deadline: Deadline) async -> DrainReport {
        let rep = await node.drain(reason: NodeDrainReason(rawValue: reason.rawValue) ?? .manual, deadline: deadline.at)
        var out = DrainReport()
        out.fetched = rep.fetched; out.opened = rep.opened; out.acked = rep.acked; out.refused = rep.refused
        out.held = rep.held; out.tasksReceived = rep.tasksReceived; out.errors = rep.errors; out.finishedCleanly = rep.finishedCleanly
        return out
    }

    public func forgetHub() async throws { try await node.forgetHub() }

    // MARK: mapping

    static func status(_ s: NodeSnapshot) -> NodeStatus {
        NodeStatus(aid: s.aid, hubURL: s.hubURL, hubAID: s.hubAID, state: state(s.state), lastPollAt: s.lastPollAt, lastNoticeAt: s.lastNoticeAt,
                   keysValidThrough: s.keysValidThrough, outboxPending: s.outboxPending, inboundHeld: s.inboundHeld,
                   policy: InboundPolicyMode(rawValue: s.policy.rawValue) ?? .closed, clockOffsetMs: s.clockOffsetMs)
    }
    static func state(_ s: NodeCoreState) -> HiCore.NodeState {
        switch s {
        case .notSetUp: .notSetUp
        case .joining(let j): .joining(JoinStep(rawValue: j.rawValue) ?? .pinHub)
        case .awaitingAdmission: .awaitingAdmission
        case .ready: .ready
        case .offline(let d): .offline(since: d)
        case .clockSkew(let n): .clockSkew(seconds: n)
        case .failed(let c): .failed(code: c)
        }
    }
    static func peer(_ p: NodePeer) -> PeerInfo {
        PeerInfo(aid: p.aid, name: p.name, role: PeerRole(rawValue: p.role.rawValue) ?? .allow, pairing: PairingState(rawValue: p.pairing.rawValue) ?? .invited,
                 addedAt: p.addedAt, lastSeenAt: p.lastSeenAt)
    }
}

struct SinkAdapter: InboundSink {
    let inner: any InboundTaskSink
    func accept(_ item: InboundItem) async throws {
        try await inner.accept(InboundTask(id: item.ix, fromAID: item.fromAID, fromName: item.fromName, role: EventMapper.role(item.role), text: item.text, receivedAt: item.receivedAt))
    }
}
