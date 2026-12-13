import Foundation
@testable import ANetNode
@testable import ANetWire

/// Phases `standby-setup`, `standby-failover` and `standby-recover` (connectivity v2 phase K1, standby round) against two hubs built
/// from ANetHub main with the test-only tag `k1rig` (scripts/k1rig): a test federation key, a roster of `https://h1.k1.test` and
/// `https://h2.k1.test` (both role mailbox, regions r1 and r2), records with a token key. The phones reach the hubs' https names on
/// local ports (`ANET_RIG_HOSTS`), as the hubs reach each other. Phone A is homed at h1, phone B at h2.
///
/// - setup: both join; each chooses the other hub as its standby from the verified roster and records and registers there with a
///   witness notice; push URLs come from the records; A's push client reaches `sub_ok` at its home and at its standby; a key event
///   (emulated: the standby row forgets the tip it confirmed) sends the KEL to the standby, `unknown_aid` counts as done, and the
///   registration that follows is accepted. B holds A's contact grant with key 8 naming h2 (the phone writes no grants itself), and
///   a first message from B reaches A through its home (h2 forwards it to h1), so B holds A's key set.
/// - failover (the driver has stopped h1): B's send fails with `home_unreachable`, the next version names A's standby h2 in
///   `X-ANet-Home` on a kind-0 send, h2 queues it in A's standby mailbox, A receives it by push at h2 and by a drain, acked there.
/// - recover (h1 is back): A's home drain works again and nothing is left at h2.
func need<T>(_ v: T?, _ what: String) throws -> T {
    guard let v else { throw PhaseFailure("missing: \(what)") }
    return v
}

enum StandbyInterop {
    /// Requests for the rig's https names go to the local hubs over plain HTTP; push and watch URLs likewise (`wss` to `ws`). The
    /// authority a push `sub` is signed for stays the https name, which is what the hubs serve.
    final class RigRoutes: HubTransport, WebSocketDialer, @unchecked Sendable {
        let map: [String: (host: String, port: Int)]
        let http = URLSessionHubTransport(allowedHosts: ["127.0.0.1"])
        let ws = URLSessionWebSocketDialer(allowedHosts: ["127.0.0.1"])
        init(_ spec: String) {
            var m: [String: (String, Int)] = [:]
            for kv in spec.split(separator: ",") {
                let p = kv.split(separator: "=", maxSplits: 1).map(String.init)
                guard p.count == 2, let i = p[1].lastIndex(of: ":"), let port = Int(p[1][p[1].index(after: i)...]) else { continue }
                m[p[0].lowercased()] = (String(p[1][..<i]), port)
            }
            map = m
        }
        func route(_ u: URL, scheme: String) throws -> URL {
            guard let h = u.host?.lowercased(), let to = map[h], var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else {
                throw HubTransportError.hostNotAllowed(u.host ?? "")
            }
            c.scheme = scheme; c.host = to.host; c.port = to.port
            guard let out = c.url else { throw HubTransportError.network("bad url") }
            return out
        }
        func send(_ request: HubRequest, base: URL) async throws -> HubResponse { try await http.send(request, base: try route(base, scheme: "http")) }
        func connect(url: URL, subprotocol: String, headers: [String: String], maxMessageBytes: Int, timeout: TimeInterval) async throws -> any WebSocketConnection {
            try await ws.connect(url: try route(url, scheme: "ws"), subprotocol: subprotocol, headers: headers, maxMessageBytes: maxMessageBytes, timeout: timeout)
        }
    }

    static let h1 = URL(string: "https://h1.k1.test")!, h2 = URL(string: "https://h2.k1.test")!

    static func routes() throws -> RigRoutes {
        guard let spec = Env.get("ANET_RIG_HOSTS") else { throw PhaseFailure("ANET_RIG_HOSTS is not set") }
        return RigRoutes(spec)
    }

    static func phone(_ name: String, routes: RigRoutes) async throws -> InteropPhone {
        guard let fk = Env.get("ANET_RIG_FEDKEY").flatMap({ B64URL.decodeStrict($0, count: 32) }) else { throw PhaseFailure("ANET_RIG_FEDKEY is not set") }
        let dir = Env.stateRoot.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ks = try FileKeystore(directory: dir.appendingPathComponent("keys"))
        let t = RecordingTransport(routes)
        let clock = OffsetClock(offsetMS: 0)
        let node = try await ANetNode(config: NodeConfig(directory: dir.appendingPathComponent("node"), keystore: ks, transport: t, clock: clock, deviceName: name,
                                                         federationKeys: [fk]))
        let sink = FileSink(dir: dir)
        await node.setSink(sink)
        return InteropPhone(node: node, sink: sink, events: Events(node.events), dir: dir, transport: t, clock: clock)
    }

    static var timing: PushTiming { var t = PushTiming(); t.backoff = [0.2, 0.5, 1]; t.longPollWaitMS = 5_000; t.ladderRetry = 120; return t }

    static func run(_ phase: String) async throws {
        let r = try routes()
        let run = Env.get("ANET_RUN") ?? "k1sb"
        let a = try await phone("\(run)-a", routes: r), b = try await phone("\(run)-b", routes: r)
        switch phase {
        case "standby-setup": try await setup(a, b, r)
        case "standby-failover": try await failover(a, b, r)
        case "standby-recover": try await recover(a, b)
        default: throw PhaseFailure("unknown phase \(phase)")
        }
    }

    static func setup(_ a: InteropPhone, _ b: InteropPhone, _ r: RigRoutes) async throws {
        try await a.node.configureHub(h1, expectedHubAID: nil)
        try await b.node.configureHub(h2, expectedHubAID: nil)
        for p in [a, b] {
            _ = try await p.node.ownCard()
            let ok = await p.pump(60) { let st = await p.node.status().state; let sb = await p.node.standbyHubs(); return st == .ready && !sb.isEmpty }
            let rows = await p.node.standbyRows(), st = await p.node.status().state
            try check(ok, "join and standby: \(st) \(rows)")
        }
        let aCard = try await a.node.ownCard(), bCard = try await b.node.ownCard()
        out("a_aid", aCard.aid); out("b_aid", bCard.aid); out("h1_aid", aCard.hubAID); out("h2_aid", bCard.hubAID)
        // each chose the other hub (another region, the only candidate) and registered with a notice
        let sa = try need(await a.node.standbyRows().first, "A's standby row"), sb = try need(await b.node.standbyRows().first, "B's standby row")
        try check(sa.hubAID == bCard.hubAID && sa.registered && sa.exp > 0, "A's standby: \(sa)")
        try check(sb.hubAID == aCard.hubAID && sb.registered, "B's standby: \(sb)")
        say("A standby at h2 exp=\(sa.exp) next_repost=\(sa.nextRepost); B standby at h1")
        // push URLs from the verified records, not derived from the hub URL
        let ua = await a.node.pushURLs().map(\.absoluteString), us = await a.node.pushURLs(sa.hubAID).map(\.absoluteString)
        try check(ua == ["wss://h1.k1.test/v4/push"] && us == ["wss://h2.k1.test/v4/push"], "push URLs \(ua) \(us)")
        // push at the home hub and at the standby hub
        let home = PushClient(node: a.node, dialer: r, timing: timing), standby = PushClient(node: a.node, dialer: r, timing: timing, standby: sa.hubAID)
        await home.start(); await standby.start()
        let live = await PushInterop.until(15) { let x = await home.state, y = await standby.state; return x == .live && y == .live }
        let hs = await home.state, ss = await standby.state, hr = await home.lastRefusal ?? "-", sr = await standby.lastRefusal ?? "-"
        let states = "\(hs) \(ss) \(hr) \(sr)"
        await home.stop(); await standby.stop()
        try check(live, "push at home and standby: \(states)")
        say("push live at h1 and at h2")
        // a key event: the KEL goes to the standby first (unknown_aid is done), then a registration with a notice about the tip
        var row = sa; row.kelSeq = 0; row.kelPushed = 0
        try a.store.saveStandby(row)
        _ = await a.drain()
        let after = try need(a.store.standby(sa.hubAID), "A's standby row")
        let tip = try need(a.store.ownKEL().last, "A's KEL").event.seq
        let pushes = a.transport.paths.filter { $0 == "POST /agents/kel:push" }.count
        try check(after.kelPushed == tip && after.kelSeq == tip && after.lastError == nil && pushes == 1, "kel:push and re-post: \(after) pushes=\(pushes)")
        say("kel:push at h2 answered unknown_aid (done); the registration that followed was accepted")
        // pairing, and A's contact grant with key 8 at B (the phone writes no grants itself)
        _ = try? await a.node.addPeer(aid: bCard.aid, name: "B", role: .owner, hello: false)
        _ = try? await b.node.addPeer(aid: aCard.aid, name: "A", role: .owner, hello: false)
        let body = CapBody(t: CapBody.type, owner: aCard.aid, epoch: 1, capID: [UInt8](repeating: 1, count: 16), cls: CapBody.classContact,
                           capExp: 4_000_000_000_000, holder: [UInt8](repeating: 2, count: 32))
        var g = Grant(cap: Cap(body: [], sig: []), holderSeed: [UInt8](repeating: 3, count: 32), home: aCard.hubAID)
        g.mbox = [sa.hubAID]
        try b.store.applyGrant(from: aCard.aid, grant: g, body: body, ts: 1, now: 1)
        try check(b.store.failoverHomes(aCard.aid) == [sa.hubAID], "B's failover targets for A")
        // a first message through A's home (h2 forwards it to h1): B now holds A's key set, as any peer that has written before
        _ = try await b.node.submit(taskID: "sb-home", to: aCard.aid, text: "through the home")
        let first = await b.pump(90) { _ = await a.drain(); return a.sink.accepted.count == 1 }
        try check(first, "B's first send through A's home: \(outboxDiag(b))")
        // h2 forwarded it: the answer named h1 in via_hub, and B's status check at h2 is asked of h1
        let via = try b.store.db.query("SELECT via_hub FROM outbox_ver WHERE rid IS NOT NULL").map { $0.optText(0) ?? "-" }
        try check(via == [aCard.hubAID], "via_hub of the first version: \(via)")
        let settled = await b.pump(60) { unsettled(b) == 0 }
        try check(settled, "B did not learn the first delivery: \(outboxDiag(b))")
        say("B's first message reached A through its home and was confirmed through h1: \(outboxDiag(b))")
    }

    static func unsettled(_ p: InteropPhone) -> Int64 {
        (try? p.store.db.scalar("SELECT COUNT(*) FROM outbox WHERE state IN ('pending','sealed','retry','sent')")) ?? -1
    }

    static func outboxDiag(_ p: InteropPhone) -> String {
        let rows = (try? p.store.db.query("SELECT o.id, o.state, o.attempts, o.last_error, (SELECT COUNT(*) FROM outbox_ver v WHERE v.outbox_id=o.id) FROM outbox o ORDER BY o.id")) ?? []
        return rows.map { "\($0.int(0)):\($0.text(1)):\($0.int(2)):\($0.optText(3) ?? "-"):v\($0.int(4))" }.joined(separator: " ")
    }

    static func failover(_ a: InteropPhone, _ b: InteropPhone, _ r: RigRoutes) async throws {
        guard let aAID = Env.get("ANET_A_AID"), let h2AID = Env.get("ANET_H2_AID") else { throw PhaseFailure("ANET_A_AID and ANET_H2_AID are required") }
        // A in the foreground: its push channel at the standby carries the standby mailbox (its home is down)
        let standby = PushClient(node: a.node, dialer: r, timing: timing, standby: h2AID)
        await standby.start()
        let live = await PushInterop.until(15) { await standby.state == .live }
        let ps = await standby.state
        try check(live, "A's push at h2: \(ps)")
        // B sends; h2 cannot reach h1 (home_unreachable); the next version (at least 30 s later) names h2
        _ = try await b.node.submit(taskID: "sb-failover", to: aAID, text: "through the standby")
        let delivered = await b.pump(150) { a.sink.accepted.count == 2 }
        let vers = (try? b.store.db.query("SELECT via_hub, rid IS NOT NULL FROM outbox_ver")) ?? []
        let homes = b.transport.homes.map { $0.isEmpty ? "-" : String($0.prefix(12)) }
        say("B versions (via_hub:queued): \(vers.map { "\($0.optText(0).map { String($0.prefix(12)) } ?? "-"):\($0.int(1))" }); X-ANet-Home per send: \(homes)")
        try check(delivered, "A did not receive the failover send: \(outboxDiag(b))")
        try check(b.transport.homes.contains(h2AID), "no send named h2 in X-ANet-Home")
        // h2 queued it itself (A's standby mailbox): the answer named no via_hub
        try check(vers.last?.optText(0) == nil && vers.last?.int(1) == 1, "the failover version: \(vers.map { $0.optText(0) ?? "-" })")
        // acked on the push channel at h2; a drain finds nothing left there
        let acked = await PushInterop.until(10) {
            ((try? await a.node.pollPage(after: 0, limit: 10, deadline: Date().addingTimeInterval(15), from: h2AID))?.msgs.isEmpty) ?? false
        }
        await standby.stop()
        try check(acked, "rows left at h2")
        let rep = await a.drain(.refresh)
        try check(rep.errors.contains { $0.hasPrefix("transport:") }, "A's home should be down: \(rep.errors)")
        say("A received by push at its standby while its home was down: \(a.sink.texts.values.sorted())")
    }

    static func recover(_ a: InteropPhone, _ b: InteropPhone) async throws {
        let rep = await a.drain()
        try check(rep.errors.isEmpty, "A's drain after h1 came back: \(rep.errors)")
        let rb = await b.drain()
        try check(rb.errors.isEmpty, "B's drain: \(rb.errors)")
        // the failover version was queued by h2 itself (no via_hub): its dack comes from h2, where A acked it
        let settled = await b.pump(60) { unsettled(b) == 0 }
        try check(settled, "B's outbox not settled: \(outboxDiag(b))")
        say("B's outbox settled: \(outboxDiag(b))")
    }
}
