import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire

/// Connectivity v2 phase K1 on the node: the push and watch channels against `FakePushHub` (real `sub` verification over the push
/// preimage with the pinned hub AID and the dialled authority), grant handling, key 8 failover and `anet.peercred/1`.
@Suite(.serialized) struct PushTests {
    static var fast: PushTiming {
        var t = PushTiming()
        t.hello = 2; t.pingAfter = 5; t.pingTimeout = 2; t.tick = 0.02; t.ackDelay = 0.05; t.backoff = [0.05, 0.1, 0.2]; t.jitter = 0
        t.ladderRetry = 30; t.longPollWaitMS = 100; t.notJoinedRecheck = 0.1
        return t
    }

    struct Rig { let hub: FakeHub; let push: FakePushHub; let a: Phone; let b: Phone; let aAID: String; let bAID: String }

    static func rig() async throws -> Rig {
        let hub = try FakeHub()
        let push = await FakePushHub(hub: hub)
        let a = try await makePhone(hub, name: "A"), b = try await makePhone(hub, name: "B")
        let aAID = try await a.node.ownCard().aid, bAID = try await b.node.ownCard().aid
        try await a.node.addPeer(aid: bAID, name: "B", role: .owner, hello: false)
        try await b.node.addPeer(aid: aAID, name: "A", role: .owner, hello: false)
        return Rig(hub: hub, push: push, a: a, b: b, aAID: aAID, bAID: bAID)
    }

    static func until(_ timeout: TimeInterval = 5, _ cond: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if await cond() { return true }; try? await Task.sleep(nanoseconds: 20_000_000) }
        return await cond()
    }

    @Test func defaultPushURLs() {
        #expect(ANetNode.defaultPushURLs(hubURL: URL(string: "https://hub.agentnetwork.org.cn")!).map(\.absoluteString)
                == ["wss://hub.agentnetwork.org.cn:8443/v4/push", "wss://hub.agentnetwork.org.cn/v4/push"])
        #expect(ANetNode.defaultPushURLs(hubURL: URL(string: "https://hub.example:8443/x?y")!).map(\.absoluteString) == ["wss://hub.example:8443/v4/push"])
        #expect(ANetNode.defaultPushURLs(hubURL: URL(string: "http://127.0.0.1:18088")!).map(\.absoluteString) == ["ws://127.0.0.1:18088/v4/push"])
    }

    @Test func mailArrivesByPushAndIsAckedOnTheChannel() async throws {
        let r = try await Self.rig()
        let floorBefore = r.b.node.store.kvInt("ts_floor." + testHubURL.absoluteString) ?? 0
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: Self.fast)
        await pc.start()
        #expect(await Self.until { await pc.state == .live })
        // the sub was signed above every time used at this hub (RC1) and verified with the pinned hub AID and authority
        #expect(await r.push.subTimes.first.map { $0 > floorBefore } == true)
        let logStart = await r.hub.log.count
        _ = try await r.a.node.submit(taskID: "p1", to: r.bAID, text: "by push")
        #expect(await Self.until { r.b.sink.items.count == 1 })
        #expect(await Self.until { await r.hub.mailboxCount(r.bAID) == 0 })                  // acked by an ack frame
        #expect(await r.push.nodeFrames.contains("ack"))
        // a foreground drain while subscribed polls nothing
        _ = await drain(r.b.node)
        let polls = await r.hub.log.dropFirst(logStart).filter { $0.contains("/relay/poll") }
        #expect(polls.isEmpty, "\(polls)")
        #expect(r.b.node.store.kvInt("push_after." + r.hub.hubAID).map { $0 >= 1 } == true)
        await pc.stop()
        #expect(await r.b.node.pushLive == false)
    }

    @Test func aHelloNamingAnotherHubIsClosedAndNothingIsSigned() async throws {
        let r = try await Self.rig()
        await r.push.set(helloAID: r.aAID)                                   // any valid AID other than the pinned hub's
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: Self.fast)
        await pc.start()
        #expect(await Self.until { await r.push.connects >= 2 })
        await pc.stop()
        #expect(await r.push.nodeFrames.isEmpty)
        #expect(await r.push.subTimes.isEmpty)
        #expect(await r.b.node.counters()["push-hello-mismatch"].map { $0 >= 1 } == true)
        #expect(await r.push.nodeCloses.contains(4400))
    }

    @Test func oneImmediateResubOnlyAfterASubscriptionEndsThenBackoff() async throws {
        let r = try await Self.rig()
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: Self.fast)
        await pc.start()
        #expect(await Self.until { await pc.state == .live })
        // a key event ends the subscription: one new sub at once, on the same connection, at a later time
        await r.push.revoke(r.bAID)
        #expect(await Self.until { await r.push.acceptedSubs == 2 })
        #expect(await r.push.connects == 1)
        let ts = await r.push.subTimes
        #expect(ts.count == 2 && ts[1] > ts[0])
        // the allowance is once per connection: a second end backs off and reconnects
        await r.push.revoke(r.bAID)
        #expect(await Self.until { await r.push.acceptedSubs == 3 })
        #expect(await r.push.connects == 2)
        await pc.stop()
        // a refusal of a sub that never succeeded is not answered with an immediate re-sub
        await r.push.refuseNextSubs(["unauthorized"])
        let pc2 = PushClient(node: r.b.node, dialer: r.push, timing: Self.fast)
        await pc2.start()
        #expect(await Self.until { await pc2.state == .live })
        #expect(await r.push.connects == 4)
        await pc2.stop()
    }

    @Test func onlyForegroundDrainsTrustThePushChannel() async throws {
        let r = try await Self.rig()
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: Self.fast)
        await pc.start()
        #expect(await Self.until { await pc.state == .live })
        var start = await r.hub.log.count
        _ = await drain(r.b.node, .refresh)                                 // a background drain polls although push is live
        #expect(await r.hub.log.dropFirst(start).contains { $0.hasSuffix("/relay/poll") })
        start = await r.hub.log.count
        _ = await drain(r.b.node, .foreground)
        #expect(await r.hub.log.dropFirst(start).contains { $0.hasSuffix("/relay/poll") } == false)
        pc.markClosing()                                                     // leaving the foreground: cleared at once
        #expect(await r.b.node.pushLive == false)
        start = await r.hub.log.count
        _ = await drain(r.b.node, .foreground)
        #expect(await r.hub.log.dropFirst(start).contains { $0.hasSuffix("/relay/poll") })
        await pc.stop()
    }

    @Test func largeEnvelopesAreFetchedByPollWithTheAnnouncedID() async throws {
        let r = try await Self.rig()
        await r.push.set(inlineMax: 16)
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: Self.fast)
        await pc.start()
        #expect(await Self.until { await pc.state == .live })
        let logStart = await r.hub.log.count
        _ = try await r.a.node.submit(taskID: "big", to: r.bAID, text: "large")
        #expect(await Self.until { r.b.sink.items.count == 1 })
        #expect(await r.hub.log.dropFirst(logStart).contains { $0 == "POST /relay/poll" })
        #expect(await Self.until { await r.hub.mailboxCount(r.bAID) == 0 })
        await pc.stop()
    }

    @Test func byeAnd4503BackOffAndReconnect() async throws {
        let r = try await Self.rig()
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: Self.fast)
        await pc.start()
        #expect(await Self.until { await pc.state == .live })
        await r.push.closeAll(code: 4503, bye: 0)
        #expect(await Self.until { await r.push.acceptedSubs == 2 })
        await r.push.closeAll(code: 4503)                                    // without bye: treated as bye
        #expect(await Self.until { await r.push.acceptedSubs == 3 })
        await pc.stop()
    }

    @Test func failedUpgradesOnEveryURLFallBackToLongPoll() async throws {
        let r = try await Self.rig()
        await r.push.set(upgradeFailures: 100, status: 503)                  // a refused upgrade counts as a failed URL (rev 5)
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: Self.fast)
        await pc.start()
        #expect(await Self.until { await pc.state == .longPoll })
        #expect(await r.push.connects == 2)                                  // one URL, two failed upgrades
        _ = try await r.a.node.submit(taskID: "lp", to: r.bAID, text: "long poll")
        #expect(await Self.until(8) { r.b.sink.items.count == 1 })
        #expect(await r.hub.longPolls >= 1)
        await pc.stop()
    }

    @Test func theWatchConfirmsDeliveryWithoutStatusPolling() async throws {
        let r = try await Self.rig()
        let w = WatchClient(node: r.a.node, dialer: r.push)
        await w.start()
        _ = try await r.a.node.submit(taskID: "w1", to: r.bAID, text: "watched")
        await w.refresh()
        #expect(await w.active == 1)
        // B no longer lists A: it refuses the task with a dack and sends nothing of its own (so any status query would be A's)
        try await r.b.node.removePeer(aid: r.aAID)
        _ = await drain(r.b.node)
        #expect(await r.a.log.wait { if case .delivery("w1", .refused) = $0 { true } else { false } })
        #expect(await r.hub.log.contains { $0.contains("/relay/status") } == false)
        #expect(await r.push.nodeFrames.contains("got"))
        #expect(await Self.until { await w.settledByWatch == 1 })
        await w.stop()
    }

    @Test func aWatchClosedWith4503FallsBackToStatus() async throws {
        let r = try await Self.rig()
        await r.push.set(closeWatchWith: 4503)
        _ = try await r.a.node.submit(taskID: "w2", to: r.bAID, text: "watched")
        try await r.b.node.removePeer(aid: r.aAID)
        _ = await drain(r.b.node)
        #expect(await r.hub.log.contains { $0.contains("/relay/status") } == false)
        let w = WatchClient(node: r.a.node, dialer: r.push)
        await w.start()
        await w.refresh()
        #expect(await Self.until { await w.fallbacks == 1 })
        #expect(await r.hub.log.contains { $0.contains("/relay/status") })
        #expect(await r.a.log.wait { if case .delivery("w2", .refused) = $0 { true } else { false } })
        await w.stop()
    }

    // MARK: grants

    static func grant(owner: String, home: String, mbox: [String]?, peer: PeerCred?, cls: UInt64 = CapBody.classContact) -> (Grant, CapBody) {
        let body = CapBody(t: CapBody.type, owner: owner, epoch: 1, capID: [UInt8](repeating: 1, count: 16), cls: cls, capExp: 2_000_000_000_000, holder: [UInt8](repeating: 2, count: 32))
        var g = Grant(cap: Cap(body: [], sig: []), holderSeed: [UInt8](repeating: 3, count: 32), home: home)
        g.mbox = mbox; g.peer = peer
        return (g, body)
    }

    @Test func gateNewestPeerCredAndFailoverTargets() async throws {
        let r = try await Self.rig()
        let st = r.b.node.store, x = r.aAID, h1 = r.hub.hubAID, h2 = r.bAID
        func pc(_ exp: UInt64) -> PeerCred { PeerCred(id: [UInt8](repeating: 9, count: 32), relay: "https://relay.example/", direct: [], exp: exp) }
        // a 0.3.x grant (no key 7 or 8) keeps the gate unknown
        var (g, body) = Self.grant(owner: x, home: h1, mbox: nil, peer: nil)
        try st.applyGrant(from: x, grant: g, body: body, ts: 1_000, now: 1_000)
        #expect(st.peerGrant(x)?.gate.state == .unknown && st.failoverHomes(x).isEmpty)
        // key 8 (one standby) and key 7: yes, failover target kept, PeerCred held
        (g, body) = Self.grant(owner: x, home: h1, mbox: [h2], peer: pc(5_000))
        try st.applyGrant(from: x, grant: g, body: body, ts: 2_000, now: 2_000)
        #expect(st.peerGrant(x)?.gate.state == .yes && st.failoverHomes(x) == [h2] && st.peerGrant(x)?.peerCredExp == 5_000)
        // an older message's PeerCred (sealed before a rotation, delivered late) does not replace it; neither does its key 8
        (g, body) = Self.grant(owner: x, home: h1, mbox: [], peer: pc(9_000))
        try st.applyGrant(from: x, grant: g, body: body, ts: 1_500, now: 3_000)
        #expect(st.peerGrant(x)?.peerCredExp == 5_000 && st.failoverHomes(x) == [h2])
        // same time, later exp: replaces
        (g, body) = Self.grant(owner: x, home: h1, mbox: [h2], peer: pc(6_000))
        try st.applyGrant(from: x, grant: g, body: body, ts: 2_000, now: 3_000)
        #expect(st.peerGrant(x)?.peerCredExp == 6_000)
        // yes never reverts
        (g, body) = Self.grant(owner: x, home: h1, mbox: nil, peer: nil)
        try st.applyGrant(from: x, grant: g, body: body, ts: 9_000_000, now: 9_000_000)
        #expect(st.peerGrant(x)?.gate.state == .yes && st.failoverHomes(x).isEmpty)
        try await r.b.node.removePeer(aid: x)
        #expect(st.peerGrant(x) == nil)
    }

    @Test func homeUnreachableRotatesTheStandbyHubs() async throws {
        let r = try await Self.rig()
        let st = r.a.node.store, standby = r.aAID           // any valid AID other than the recipient's home
        let (g, body) = Self.grant(owner: r.bAID, home: r.hub.hubAID, mbox: [standby], peer: nil)
        try st.applyGrant(from: r.bAID, grant: g, body: body, ts: 1, now: 1)
        await r.hub.script(path: "/relay/send", status: 502, reason: "home_unreachable", count: 2)
        _ = try await r.a.node.submit(taskID: "f1", to: r.bAID, text: "failover")
        for _ in 0..<3 {
            _ = try st.db.exec("UPDATE outbox SET next_at=0")
            _ = await drain(r.a.node)
        }
        let homes = await r.hub.homeHeaders
        #expect(homes.count >= 3 && homes[0] == nil && homes[1] == standby && homes[2] == nil, "\(homes)")
        #expect(try st.db.scalar("SELECT COUNT(*) FROM outbox_ver") == 3)                    // one version per attempt
        #expect(try st.db.scalar("SELECT COUNT(*) FROM outbox_ver WHERE via_hub IS NOT NULL") == 0) // the hub asked queued it itself
    }

    @Test func peercredFromAnUnlistedSenderIsRefusedAsAStrangersMessage() async throws {
        let r = try await Self.rig()
        try await r.b.node.removePeer(aid: r.aAID)                          // B does not list A
        let now = SystemNodeClock().nowMS()
        try r.a.node.store.enqueue(ix: "pc-x", to: r.bAID, mid: [UInt8](repeating: 8, count: 16), type: MessageType.peerCred, body: [], now: now)
        _ = await drain(r.a.node)
        let rb = await drain(r.b.node)
        #expect(rb.acked == 1, "\(rb)")
        #expect(try r.b.node.store.db.scalar("SELECT COUNT(*) FROM replay") == 0)          // no replay row, no effect
        #expect(r.b.node.store.peerGrant(r.aAID) == nil)
        _ = await drain(r.a.node)
        let row = try r.a.node.store.db.query("SELECT state, last_error FROM outbox WHERE ix='pc-x'").first
        #expect(row?.text(0) == "refused" && row?.optText(1) == NoteReason.notAccepting, "\(String(describing: row?.text(0))) \(String(describing: row?.optText(1)))")
    }

    @Test func statusQueriesAreGroupedByTheHubThatQueuedTheVersion() async throws {
        let r = try await Self.rig()
        _ = try await r.a.node.submit(taskID: "v1", to: r.bAID, text: "versions")
        let st = r.a.node.store
        let id = try #require(try st.db.query("SELECT id, ack_key FROM outbox WHERE state='sent'").first)
        try st.db.exec("INSERT INTO outbox_ver(outbox_id, ack_key, rid, via_hub) VALUES(?,?,?,?)", [.int(id.int(0)), .blob(id.blob(1)), .blob([UInt8](repeating: 4, count: 16)), .text(r.aAID)])
        let start = await r.hub.log.count
        var rep = DrainSummary()
        await r.a.node.checkDeliveries(deadline: Date().addingTimeInterval(30), report: &rep)
        #expect(await r.hub.log.dropFirst(start).filter { $0.hasSuffix("/relay/status") }.count == 2)
    }

    @Test func peercredMessagesAreAcknowledgedAndIgnored() async throws {
        let r = try await Self.rig()
        let now = SystemNodeClock().nowMS()
        try r.a.node.store.enqueue(ix: "pc-ix", to: r.bAID, mid: [UInt8](repeating: 7, count: 16), type: MessageType.peerCred, body: [], now: now)
        _ = await drain(r.a.node)
        #expect(await r.hub.mailboxCount(r.bAID) == 1)
        let rb = await drain(r.b.node)
        #expect(rb.acked == 1 && rb.tasksReceived == 0 && rb.refused == 0, "\(rb)")
        #expect(r.b.sink.items.isEmpty)
        #expect(try r.b.node.store.db.scalar("SELECT COUNT(*) FROM interaction WHERE ix='pc-ix'") == 0)
        _ = await drain(r.a.node)
        #expect(try r.a.node.store.db.query("SELECT state FROM outbox WHERE ix='pc-ix'").first?.text(0) == "delivered")
    }

    @Test func schemaOneMigratesToThree() async throws {
        let dir = tempDir("schema")
        let url = dir.appendingPathComponent("node.sqlite")
        do {
            let db = try SQLiteDB(path: url.path)
            for ddl in NodeStore.ddl { try db.exec(ddl) }
            try db.exec("PRAGMA user_version=1")
            try db.exec("INSERT INTO outbox(ix,to_aid,mid,kind,envelope,ack_key,state,created_at,sealed_at) VALUES('i','t',X'01','k',X'',X'','pending',1,0)")
        }
        let st = try NodeStore(url: url)
        #expect(try st.db.scalar("PRAGMA user_version") == 3)
        #expect(try st.db.scalar("SELECT COUNT(*) FROM standby") == 0)
        #expect(try st.db.query("SELECT src, src_id FROM inbox").isEmpty)
        #expect(try st.db.scalar("SELECT home_rr FROM outbox WHERE ix='i'") == 0)
        #expect(try st.db.scalar("SELECT COUNT(*) FROM peer_grant") == 0)
    }
}
