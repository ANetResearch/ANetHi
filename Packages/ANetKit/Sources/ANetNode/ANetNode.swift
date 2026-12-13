import Foundation
import ANetWire

public struct NodeConfig: Sendable {
    /// Directory that holds `node.sqlite` (HiPaths.nodeDirectory()).
    public var directory: URL
    public var keystore: Keystore
    public var transport: HubTransport
    public var clock: NodeClock
    public var random: RandomSource
    public var deviceName: String
    /// The federation public keys a first roster may be signed by (connectivity v2 3.4.2; at most two). Empty until the owner hands
    /// the federation key over, as in the hub (`internal/fedkeys`): without one the node holds no roster and registers no standby.
    public var federationKeys: [[UInt8]]
    /// The key epoch of `federationKeys` (3.4.2 rule 7): raised by one with every federation key transition; a higher epoch than the
    /// persisted state's discards the key state, the held roster and the hub records at start.
    public var federationEpoch: UInt64
    /// Roster hubs asked for `/v4/hubs` besides the mailbox hubs (3.4.5).
    public var rosterSeeds: [URL]
    public init(directory: URL, keystore: Keystore, transport: HubTransport = URLSessionHubTransport(), clock: NodeClock = SystemNodeClock(),
                random: RandomSource = SystemRandom(), deviceName: String = "ANet Hi", federationKeys: [[UInt8]] = ANetNode.compiledFederationKeys,
                federationEpoch: UInt64 = ANetNode.compiledFederationEpoch, rosterSeeds: [URL] = []) {
        self.directory = directory; self.keystore = keystore; self.transport = transport; self.clock = clock; self.random = random; self.deviceName = deviceName
        self.federationKeys = Array(federationKeys.filter { $0.count == 32 }.prefix(2)); self.federationEpoch = federationEpoch; self.rosterSeeds = rosterSeeds
    }
}

/// The native ANet node (spec 1.3, 3.2). One actor; it does work only when called (`drain`, `submit`, `respond`): no timers, no threads.
/// Synchronous SQLite writes are short and never held across an `await`, so actor re-entrancy cannot interleave a half-written state.
public actor ANetNode {
    nonisolated let store: NodeStore
    let keystore: Keystore
    let ident: NodeIdentity
    let ring: KeyRing
    let clock: NodeClock
    let random: RandomSource
    let transport: HubTransport
    let deviceName: String
    let federationKeys: [[UInt8]]
    let federationEpoch: UInt64
    let rosterSeeds: [URL]
    /// The federation keys compiled into this build (3.4.2): the production federation key of the ANet roster,
    /// `chiKW_AgFJeL3FJeaChmuP2CBCqLQis__9_PGrOAEqU` (base64url; SHA-256 of the 32 bytes
    /// 17785c3decb8734ac0f5faf5732c4d4882ebeb5f4effbef9a9857926c7e0f354), the key anet 0.4.0 and ANetHub 0.4.0 compile.
    public static let compiledFederationKeys: [[UInt8]] = [[
        0x72, 0x18, 0x8a, 0x5b, 0xf0, 0x20, 0x14, 0x97, 0x8b, 0xdc, 0x52, 0x5e, 0x68, 0x28, 0x66, 0xb8,
        0xfd, 0x82, 0x04, 0x2a, 0x8b, 0x42, 0x2b, 0x3f, 0xff, 0xdf, 0xcf, 0x1a, 0xb3, 0x80, 0x12, 0xa5,
    ]]
    /// The key epoch of the compiled keys (3.4.2 rule 7), as anet 0.4.0 compiles it: 1, so that state a build of an earlier epoch
    /// left (test builds, none released) is discarded at the first start. Every build released after a federation key transition
    /// compiles only the new key and raises this by one.
    public static let compiledFederationEpoch: UInt64 = 1
    /// Clients of the standby hubs, pinned to their roster AIDs.
    var standbyClients: [String: HubClient] = [:]
    var standbyTiming = StandbyTiming()

    var hub: HubClient?
    var hubURL: URL?
    var hubAID: String?
    var hubKEL: [SignedEvent] = []
    var dirMaxBits = 0
    var expectedHubAID: String?
    var state: NodeState = .notSetUp
    var lastPollAt: Date?
    var offlineSince: Date?
    var sink: (any InboundSink)?
    var drainTask: Task<DrainSummary, Never>?
    var ringCache: [[UInt8]: EncKeyPair] = [:]
    var ringDay: UInt64 = 0
    var flushing = false
    /// ANet Inboxes that woke this phone and that the app has not taken yet (`takeInboxWakes`): AID -> last counter. Memory only.
    var inboxWakes: [String: UInt64] = [:]
    /// Strictly increasing request times towards the push relay (a signed time is accepted once there).
    nonisolated let pushClock = MonoClock()
    /// The hub's push channel carries this identity (`PushClient` sets it after `sub_ok`): foreground drains skip the HTTP poll.
    /// Lock-protected so that leaving the foreground clears it synchronously (`PushClient.markClosing`).
    nonisolated let pushGate = PushLiveGate()
    var pushLive: Bool { pushGate.live }

    public nonisolated let events: AsyncStream<NodeEvent>
    let eventCont: AsyncStream<NodeEvent>.Continuation
    public nonisolated let statusUpdates: AsyncStream<NodeSnapshot>
    let statusCont: AsyncStream<NodeSnapshot>.Continuation

    public init(config: NodeConfig) async throws {
        store = try NodeStore(url: config.directory.appendingPathComponent("node.sqlite"))
        keystore = config.keystore
        ident = NodeIdentity(keystore: config.keystore, store: store, random: config.random)
        ring = KeyRing(keystore: config.keystore, random: config.random)
        clock = config.clock; random = config.random; transport = config.transport; deviceName = config.deviceName
        federationKeys = config.federationKeys; federationEpoch = config.federationEpoch; rosterSeeds = config.rosterSeeds
        (events, eventCont) = AsyncStream<NodeEvent>.makeStream(bufferingPolicy: .unbounded)
        (statusUpdates, statusCont) = AsyncStream<NodeSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // restore the persisted hub configuration
        if let u = store.kvText("hub_url"), let url = URL(string: u) {
            hubURL = url
            let pinned = store.kvText("hub_aid")
            hubAID = pinned
            if let k = store.kvGet("hub_kel"), let ev = try? KELCodec.unmarshal(k) { hubKEL = ev }
            dirMaxBits = Int(store.kvInt("dir_max_bits") ?? 0)
            hub = Self.makeHub(url: url, transport: config.transport, clock: config.clock, random: config.random, store: store, hubAID: pinned)
            state = (pinned != nil && store.kvText("registered_hub") == pinned) ? .ready : .joining(.pinHub)
        }
        Self.startKeyState(store, keys: config.federationKeys, epoch: config.federationEpoch)
    }

    static func makeHub(url: URL, transport: HubTransport, clock: NodeClock, random: RandomSource, store: NodeStore, hubAID: String?) -> HubClient {
        let key = url.absoluteString
        var floors: [String: Int64] = [:]
        if let f = store.kvInt("ts_floor." + key) { floors[key] = Int64(clamping: f) }
        let h = HubClient(base: url, transport: transport, clock: clock, random: random, hubAID: hubAID, floors: floors, persistFloor: { [store] t, ts in
            try? store.kvSet("ts_floor." + t, UInt64(max(0, ts)))
        })
        return h
    }

    // MARK: helpers

    var now: UInt64 { clock.nowMS() }
    func emit(_ e: NodeEvent) { eventCont.yield(e) }
    func setState(_ s: NodeState) { if state != s { state = s; publish() } }
    func publish() { statusCont.yield(snapshot()) }

    func snapshot() -> NodeSnapshot {
        var s = NodeSnapshot()
        s.aid = ident.aid; s.hubURL = hubURL; s.hubAID = hubAID; s.state = state; s.lastPollAt = lastPollAt
        s.lastNoticeAt = store.kvInt("notice_at").map { Date(timeIntervalSince1970: Double($0) / 1000) }
        s.keysValidThrough = store.kvInt("keys_valid_through").map { Date(timeIntervalSince1970: Double($0) / 1000) }
        s.outboxPending = Int((try? store.db.scalar("SELECT COUNT(*) FROM outbox WHERE state IN ('pending','sealed','retry')")) ?? 0)
        s.inboundHeld = Int((try? store.db.scalar("SELECT COUNT(*) FROM held")) ?? 0)
        s.policy = policy
        return s
    }

    public func status() -> NodeSnapshot { snapshot() }
    /// Synchronous read for `ANetClient.isPaired`: any peer that is not denied.
    public nonisolated var hasUsablePeer: Bool { store.allPeers().contains { $0.role != .deny && !isCallPeer($0.aid) } }

    var policy: NodePolicy { NodePolicy(rawValue: store.kvText("policy") ?? "") ?? .closed }

    // MARK: configuration

    public func configureHub(_ url: URL, expectedHubAID: String?) throws {
        let u = try HubURLPolicy.validate(url)
        if let e = expectedHubAID, !e.isEmpty, !AID.isValid(e) { throw NodeError.invalid("expected hub AID") }
        if hubURL != nil && hubURL != u { throw NodeError.invalid("a hub is configured; forget it first") }
        self.expectedHubAID = expectedHubAID?.isEmpty == false ? expectedHubAID : nil
        if hubURL == nil {
            try store.kvSet("hub_url", u.absoluteString)
            hubURL = u
            hub = Self.makeHub(url: u, transport: transport, clock: clock, random: random, store: store, hubAID: nil)
            setState(.joining(.pinHub))
        }
    }

    public func setPolicy(_ p: NodePolicy) throws { try store.kvSet("policy", p.rawValue); publish() }
    public func setSink(_ s: (any InboundSink)?) { sink = s }

    /// Keeps identity and keys; clears hub pin, notice, cursor (spec 1.4).
    public func forgetHub() throws {
        for k in ["hub_url", "hub_aid", "hub_kel", "notice", "notice_at", "registered_hub", "dir_max_bits", "keys_published_at", "keys_valid_through", "own_keyset",
                  "own_keyset_prev", "own_keyset_seq", "pending_rot"] { try store.kvDelete(k) }
        try store.kvDelete(prefix: "ts_floor.")
        try store.kvDelete(prefix: "push_after.")
        // the standby rows were vouched for by the old home's notices; the hubs drop them when they go stale
        try store.db.exec("DELETE FROM standby")
        hubURL = nil; hubAID = nil; hubKEL = []; hub = nil; dirMaxBits = 0; standbyClients = [:]
        setState(.notSetUp)
    }

    /// The explicit "Reset identity" (spec 1.5a rows 3 and 4): wipes node.sqlite and every node key, then a new address is created lazily.
    public func resetIdentity() throws {
        try ident.wipeKeys()
        try store.wipeAll()
        hubURL = nil; hubAID = nil; hubKEL = []; hub = nil; ringCache = [:]; standbyClients = [:]
        setState(.notSetUp)
    }

    // MARK: identity

    /// Creates the identity when (and only when) the table of spec 1.5a says so. Never regenerates in response to an error.
    @discardableResult
    func ensureIdentity() throws -> String {
        NodeIdentity.repair(keystore: keystore, store: store)
        switch NodeIdentity.check(keystore: keystore, store: store) {
        case .ok: return ident.aid ?? ""
        case .unavailable: throw NodeError.protectedDataUnavailable
        case .keysMissing: setState(.failed(code: "identity_keys_missing")); throw NodeError.identityKeysMissing
        case .mismatch: setState(.failed(code: "identity_keys_mismatch")); throw NodeError.identityKeysMismatch
        case .reinstall:
            try ident.wipeKeys()
            let r = try ident.create(now: now, name: deviceName)
            emit(.identityRenewed)
            return r.aid
        case .fresh:
            return try ident.create(now: now, name: deviceName).aid
        }
    }

    /// Whether this node is registered with the hub it has pinned.
    var isRegistered: Bool { hubAID != nil && store.kvText("registered_hub") == hubAID }

    /// Joins the hub now when this node has not joined yet (identity, registration, key set): for an action that needs the node on the
    /// hub before anything is paired that would wake it, such as pairing with an ANet Inbox. One drain at most; true once registered.
    public func joinIfNeeded(deadline: Date) async -> Bool {
        if isRegistered { return true }
        guard hubURL != nil else { return false }
        // A node that never created its identity has no signing key, which the drain reads as a locked phone: create it first.
        do { _ = try ensureIdentity() } catch { return false }
        _ = await drain(reason: .manual, deadline: deadline)
        return isRegistered
    }

    public func ownCard() async throws -> NodeCard {
        guard let url = hubURL else { throw NodeError.notConfigured }
        let aid = try ensureIdentity()
        if hubAID == nil { try await pinHub() }
        guard let hubAID else { throw NodeError.notReady("hub not pinned") }
        return NodeCard(aid: aid, hubURL: url, hubAID: hubAID, name: store.kvText("node_name") ?? deviceName)
    }

    // MARK: drain

    public func drain(reason: NodeDrainReason, deadline: Date) async -> DrainSummary {
        if let t = drainTask { return await t.value }
        let t = Task { await self.runDrain(reason: reason, deadline: deadline) }
        drainTask = t
        let r = await t.value
        drainTask = nil
        return r
    }

    func runDrain(reason: NodeDrainReason, deadline: Date) async -> DrainSummary {
        var rep = DrainSummary()
        guard hubURL != nil, hub != nil else { setState(.notSetUp); return rep }
        do { _ = try keystore.get(.signCurrent) } catch { rep.errors.append("protectedDataUnavailable"); rep.finishedCleanly = false; return rep }
        if store.kvText("registered_hub") != hubAID || hubAID == nil {
            guard reason.mayJoin else { rep.errors.append("join_deferred"); rep.finishedCleanly = false; return rep }
            guard await runJoin(deadline: deadline) else { rep.finishedCleanly = false; return rep }
        }
        guard (try? ensureIdentity()) != nil else { rep.finishedCleanly = false; rep.errors.append("identity"); return rep }
        await mailboxPass(reason: reason, deadline: deadline, report: &rep)
        return rep
    }

    // MARK: push relay signing (design 18 section 6.2)

    /// Signs one request to the push relay with the identity's CURRENT key state. Never creates the identity (a phone that has not
    /// joined a hub has nothing to register) and never persists the result. `service` is the relay's audience, `target` the origin-form
    /// request target as it will be sent.
    public func signPush(action: String, service: String, method: String, target: String, body: [UInt8]) throws -> RelayAuth.Headers {
        guard ident.aid != nil else { throw NodeError.notReady("no identity") }
        let ts = UInt64(max(0, pushClock.next(target: service, now: Int64(clamping: now))))
        return try PushAuth.sign(action: action, service: service, ts: ts, method: method, target: target, body: body, signer: ident.currentSigner())
    }

    /// The own AID and its current key state, nil before the identity exists (what the Notification Service Extension needs to sign a poll).
    public func identityTip() -> (aid: String, keyStateSeq: UInt64)? {
        guard let aid = ident.aid, let tip = ident.kel.last else { return nil }
        return (aid, tip.event.seq)
    }

    /// The signing time floor of a relay refusal (`ts_stale`/`replayed`): the next request is signed above it.
    public func pushClockRaise(service: String, floor: UInt64) { _ = pushClock.raise(target: service, floor: Int64(clamping: floor), now: Int64(clamping: now)) }

    // MARK: clock

    func checkClock() async {
        guard let hub, let off = await hub.dateOffsetMS else { return }
        if abs(off) > 120_000 { setState(.clockSkew(seconds: Int(off / 1000))) }
        else if case .clockSkew = state { setState(.ready) }
    }
}
