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

    /// The peers of the node, without those that are only called (ANet Inboxes: the app lists them on their own).
    public func peers() async -> [PeerInfo] { await node.peers().filter { !node.isCallPeer($0.aid) }.map(Self.peer) }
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
        out.inboxWakes = rep.inboxWakes
        return out
    }

    public func takeInboxWakes() async -> [String: UInt64] { await node.takeInboxWakes() }

    public func forgetHub() async throws { try await node.forgetHub() }

    /// The four headers of one request to the push relay (design 18 section 6.2), signed with the current key state.
    public func signPush(action: String, service: String, method: String, target: String, body: [UInt8]) async throws -> PushRequestSignature {
        let h = try await node.signPush(action: action, service: service, method: method, target: target, body: body)
        return PushRequestSignature(aid: h.aid, ts: h.ts, seq: h.seq, sig: h.sig)
    }

    public func identityTip() async -> (aid: String, keyStateSeq: UInt64)? { await node.identityTip() }

    /// After a relay refusal `ts_stale` / `replayed`: sign the next request above `floor`.
    public func pushClockRaise(service: String, floor: UInt64) async { await node.pushClockRaise(service: service, floor: floor) }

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

/// Plain copy of the four relay headers, so the app does not need ANetWire's types.
public struct PushRequestSignature: Sendable, Equatable {
    public let aid: String, ts: UInt64, seq: UInt64, sig: String
    public init(aid: String, ts: UInt64, seq: UInt64, sig: String) { self.aid = aid; self.ts = ts; self.seq = seq; self.sig = sig }
}

struct SinkAdapter: InboundSink {
    let inner: any InboundTaskSink
    func accept(_ item: InboundItem) async throws {
        try await inner.accept(InboundTask(id: item.ix, fromAID: item.fromAID, fromName: item.fromName, role: EventMapper.role(item.role), text: item.text, receivedAt: item.receivedAt))
    }
}
