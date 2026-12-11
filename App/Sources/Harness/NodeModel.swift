import Foundation
import HiCore
import Observation
import UIKit

/// What the node UI reads (spec 5.1 to 5.3): status, peers and residency of the one node in the process.
/// The app attaches it when the harness runtime exists (`HarnessHost`), DEBUG scenes attach fakes. While nothing is attached
/// (`harness.enabled == false`, the Release default) every page behaves as it did before the harness.
@MainActor @Observable
final class NodeModel {
    static let shared = NodeModel()

    private(set) var node: (any ANetNodeControl)?
    private(set) var status = NodeStatus()
    private(set) var peers: [PeerInfo] = []
    private(set) var residency = ResidencyStatus()
    private(set) var checking = false
    /// The owner's switch (`harness.enabled`). Mirrors `HarnessSettings`; written only through `HarnessHost.enable`.
    var enabled: Bool
    @ObservationIgnored private var checkAction: (@Sendable () async -> Void)?
    @ObservationIgnored private var pumps: [Task<Void, Never>] = []
    /// 每次主动刷新状态 +1。接入时的初始快照若在这之后才回来，就是旧的，丢掉（否则会把刚设置的策略等改回去）。
    @ObservationIgnored private var statusGen = 0

    init(enabled: Bool = HarnessSettings.shared.enabled) { self.enabled = enabled }

    var isAvailable: Bool { node != nil }

    /// Starts following a node. Replaces whatever was attached before.
    func attach(node: any ANetNodeControl, residency: AsyncStream<ResidencyStatus>? = nil, check: (@Sendable () async -> Void)? = nil) {
        detach()
        self.node = node
        enabled = true
        checkAction = check
        let gen = statusGen
        pumps.append(Task { [weak self] in
            let s = await node.status()
            if let self, self.statusGen == gen { self.apply(status: s) }
            await self?.refreshPeers()
            for await s in node.statusUpdates {
                guard !Task.isCancelled else { return }
                await self?.apply(status: s)
                await self?.refreshPeers()
            }
        })
        if let residency {
            pumps.append(Task { [weak self] in
                for await r in residency { guard !Task.isCancelled else { return }; await self?.apply(residency: r) }
            })
        }
    }

    func detach() {
        pumps.forEach { $0.cancel() }; pumps = []
        node = nil; status = NodeStatus(); peers = []; checkAction = nil
    }

    private func apply(status s: NodeStatus) {
        if s != status { status = s }
        if case .ready = s.state { PushCenter.shared.nodeStatusChanged(ready: true) } else { PushCenter.shared.nodeStatusChanged(ready: false) }
    }
    private func apply(residency r: ResidencyStatus) { if r != residency { residency = r } }

    func refresh() async {
        guard let node else { return }
        statusGen += 1
        apply(status: await node.status())
        await refreshPeers()
    }

    func refreshPeers() async {
        guard let node else { return }
        let p = await node.peers()
        if p != peers { peers = p }
        // The cached answer the runtime reads while protected data is still locked (spec 4.1a item 6).
        let paired = p.contains { $0.pairing != .refused && ($0.role == .owner || $0.role == .trust) } || HarnessHost.shared.inboxPaired
        if HarnessSettings.shared.pairedCache != paired { HarnessSettings.shared.pairedCache = paired }
        let active = p.contains { $0.pairing == .active && ($0.role == .owner || $0.role == .trust) }
        if HarnessSettings.shared.activeCache != active { HarnessSettings.shared.activeCache = active }
    }

    /// "Check now": one drain through the runtime (so inbound tasks are routed), or the node alone when there is no runtime.
    func checkNow() async {
        guard let node, !checking else { return }
        checking = true
        defer { checking = false }
        if let checkAction { await checkAction() } else { _ = await node.drain(reason: .manual, deadline: .after(20)) }
        await refresh()
    }

    // MARK: Derived

    var owner: PeerInfo? { peers.first { $0.role == .owner } }
    var computers: [PeerInfo] { peers.filter { $0.role == .owner || $0.role == .trust } }
    var asksAboutNewSenders: Bool { status.policy == .approve }
    var lastChecked: Date? { [status.lastPollAt, residency.lastDrainAt].compactMap { $0 }.max() }
    var hubHost: String? { status.hubURL?.host() }

    /// `ShDot` colour rule (spec 5.1): `brand` only for `ready`; everything else is neutral.
    var isReady: Bool { if case .ready = status.state { true } else { false } }

    var stateSentence: String { Self.sentence(for: status.state) }

    static func sentence(for s: NodeState) -> String {
        switch s {
        case .notSetUp: V4.node("node.state.none")
        case .joining: V4.node("node.state.joining")
        case .awaitingAdmission: V4.node("node.state.admit")
        case .ready: V4.node("node.state.ready")
        case .offline: V4.node("node.state.offline")
        case .clockSkew(let sec): V4.node("node.state.clock", Int64(abs(sec) / 60))
        case .failed(let c): V4.node("node.state.failed", c)
        }
    }

    /// `bg.checked` / `bg.checking` / `bg.never` / `bg.locked` / `bg.off`: the one status line of the Background drawer and the node row.
    func backgroundLine(now: Date = Date()) -> String {
        if !residency.protectedDataAvailable { return V4.node("bg.locked") }
        if !residency.backgroundRefreshAvailable { return V4.node("bg.off") }
        if checking { return V4.node("bg.checking") }
        guard let t = lastChecked else { return V4.node("bg.never") }
        return V4.node("bg.checked", PageFormat.relative(t, now: now))
    }

    // MARK: Actions (pairing flow, spec 3.3)

    /// Pair, then follow the hello probe until the computer answers or `timeout` passes. Returns the peer as it stands.
    func pair(_ invite: PairInvite) async throws -> PeerInfo {
        guard let node else { throw NodeUIError.unavailable }
        let p = try await node.pair(invite)
        await refresh()
        return peers.first { $0.aid == p.aid } ?? p
    }

    /// "Check again": a NEW probe (the first was refused and is final, spec 3.3 step 4). The contract has no recheck call, so the peer is
    /// removed and added again, which sends a fresh hello. Role order is unchanged because the peer is re-added alone.
    func recheck(_ invite: PairInvite) async throws -> PeerInfo {
        guard let node else { throw NodeUIError.unavailable }
        try await node.removePeer(aid: invite.peerAID)
        return try await pair(invite)
    }

    func peer(aid: String) -> PeerInfo? { peers.first { $0.aid == aid } }

    func setAsksAboutNewSenders(_ on: Bool) async {
        try? await node?.setPolicy(on ? .approve : .closed)
        await refresh()
    }

    func configureHub(_ url: URL) async throws {
        guard let node else { throw NodeUIError.unavailable }
        try await node.configureHub(url, expectedHubAID: nil)
        await refresh()
    }

    func forgetHub() async {
        await PushCenter.shared.withdrawNow()          // while the key and the hub still exist: the relay must not keep pinging a forgotten hub's AID
        try? await node?.forgetHub()
        await refresh()
    }

    func unpair(aid: String) async {
        try? await node?.removePeer(aid: aid)
        await refresh()
    }

    func ownCard() async -> OwnCard? { try? await node?.ownCard() }
}

enum NodeUIError: Error { case unavailable }

/// iOS state that the Background drawer shows.
@MainActor enum BackgroundEnvironment {
    static var refreshStatusOff: Bool { UIApplication.shared.backgroundRefreshStatus != .available }
    static var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}
