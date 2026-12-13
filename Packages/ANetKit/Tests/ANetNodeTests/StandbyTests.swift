import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire

/// Connectivity v2 phase K1, standby round: the hub directory (roster and records under a test federation key), the standby choice
/// and registration with a witness notice, the daily re-post, draining and push at the standby hub, push URLs from hub records,
/// `kel:push` at a standby, key sets at every mailbox hub, leaving; and the push-client residuals of the K1 review.
@Suite(.serialized) struct StandbyTests {
    static let fedSeed = sha256(Array("k1 test federation key".utf8))
    static var fedPub: [UInt8] { try! Ed25519.publicKey(seed: fedSeed) }
    static let h1URL = URL(string: "https://h1.test")!, h2URL = URL(string: "https://h2.test")!

    struct Net { let h1: FakeHub; let h2: FakeHub; let p1: FakePushHub; let p2: FakePushHub; let net: FakeNet; let a: Phone; let b: Phone; let aAID: String; let bAID: String }

    static func phone(_ net: FakeNet, _ name: String, home: URL, keys: [[UInt8]] = [fedPub]) async throws -> Phone {
        let d = tempDir(name), ks = MemoryKeystore()
        let node = try await ANetNode(config: NodeConfig(directory: d, keystore: ks, transport: net, deviceName: name, federationKeys: keys))
        try await node.configureHub(home, expectedHubAID: nil)
        let p = Phone(node: node, log: EventLog(node.events), keystore: ks, dir: d)
        await node.setSink(p.sink)
        _ = try await node.ownCard()
        let rep = await node.drain(reason: .foreground, deadline: Date().addingTimeInterval(60))
        #expect(rep.errors.isEmpty, "join errors: \(rep.errors)")
        return p
    }

    static func net(keys: [[UInt8]] = [fedPub], record: ((FakeHub, String) throws -> (record: [UInt8], sig: [UInt8], kel: [UInt8]))? = nil) async throws -> Net {
        let h1 = try FakeHub(name: "h1"), h2 = try FakeHub(name: "h2")
        let p1 = await FakePushHub(hub: h1, authority: "h1.test"), p2 = await FakePushHub(hub: h2, authority: "h2.test")
        let net = FakeNet(hubs: ["h1.test": h1, "h2.test": h2], push: ["h1.test": p1, "h2.test": p2])
        try await FakeHub.federate([(h1, "https://h1.test", "r1"), (h2, "https://h2.test", "r2")], fedSeed: fedSeed, now: SystemNodeClock().nowMS(), record: record)
        // A is homed at h1 (its standby is h2), B at h2 (its standby is h1)
        let a = try await phone(net, "A", home: h1URL, keys: keys), b = try await phone(net, "B", home: h2URL, keys: keys)
        let aAID = try await a.node.ownCard().aid, bAID = try await b.node.ownCard().aid
        try await a.node.addPeer(aid: bAID, name: "B", role: .owner, hello: false)
        try await b.node.addPeer(aid: aAID, name: "A", role: .owner, hello: false)
        return Net(h1: h1, h2: h2, p1: p1, p2: p2, net: net, a: a, b: b, aAID: aAID, bAID: bAID)
    }

    /// B (homed at h2) sends to A while A's home h1 is unreachable from h2 (`home_unreachable` once); the second version names A's
    /// standby h2 (B holds A's grant with key 8), where the hub queues it in A's standby mailbox.
    static func sendViaStandby(_ n: Net, text: String) async throws {
        let (g, body) = PushTests.grant(owner: n.aAID, home: n.h1.hubAID, mbox: [n.h2.hubAID], peer: nil)
        try n.b.node.store.applyGrant(from: n.aAID, grant: g, body: body, ts: 1, now: 1)
        await n.h2.script(path: "/relay/send", status: 502, reason: "home_unreachable", count: 1)
        _ = try await n.b.node.submit(taskID: "sb-\(text)", to: n.aAID, text: text)
        _ = await drain(n.b.node)
        _ = try n.b.node.store.db.exec("UPDATE outbox SET next_at=0")
        _ = await drain(n.b.node)
    }

    // MARK: directory, choice, registration

    @Test func aStandbyIsChosenFromTheRosterAndRegisteredWithANotice() async throws {
        let n = try await Self.net()
        let rows = await n.a.node.standbyRows()
        #expect(rows.count == 1 && rows.first?.hubAID == n.h2.hubAID && rows.first?.registered == true, "\(rows)")
        let isStandby = await n.h2.isStandby(n.aAID), regs = await n.h2.standbyRegistrations, bAtH1 = await n.h1.isStandby(n.bAID)
        #expect(isStandby && regs == 1 && bAtH1)
        #expect(await n.h2.storedKeysSeq(n.aAID) == n.a.node.store.kvInt("own_keyset_seq"))
        // the re-post is due at a random time of the next UTC day
        let row = try #require(rows.first), day = Limits.dayMS, next = (row.registeredAt / day + 1) * day
        #expect(row.nextRepost >= next && row.nextRepost < next + day)
        // push URLs come from the verified records
        #expect(await n.a.node.pushURLs().map(\.absoluteString) == ["wss://h1.test/v4/push"])
        #expect(await n.a.node.pushURLs(n.h2.hubAID).map(\.absoluteString) == ["wss://h2.test/v4/push"])
        // a second drain registers nothing; a due re-post registers again, with a fresh notice about the tip
        _ = await drain(n.a.node)
        #expect(await n.h2.standbyRegistrations == 1)
        var r = row; r.nextRepost = 0; try n.a.node.store.saveStandby(r)
        _ = await drain(n.a.node, .refresh)
        #expect(await n.h2.standbyRegistrations == 2)
        #expect(try #require(n.a.node.store.standby(n.h2.hubAID)).nextRepost > (SystemNodeClock().nowMS() / day + 1) * day - 1)
        // a standby's poll answers carry no notice and nothing from it replaces the witness notice
        let noticeAt = n.a.node.store.kvInt("notice_at")
        _ = try await n.a.node.pollPage(after: 0, limit: 1, deadline: Date().addingTimeInterval(20), from: n.h2.hubAID)
        #expect(n.a.node.store.kvInt("notice_at") == noticeAt)
    }

    @Test func noStandbyWithoutAFederationKey() async throws {
        let n = try await Self.net(keys: [])
        #expect(await n.a.node.standbyRows().isEmpty)
        #expect(await n.h1.log.contains { $0.contains("/v4/hubs") } == false)
        #expect(await n.a.node.pushURLs(nil).map(\.absoluteString) == ["wss://h1.test:8443/v4/push", "wss://h1.test/v4/push"])
    }

    @Test func recordsThatBreakTheRulesAreRefused() async throws {
        let now = SystemNodeClock().nowMS()
        // h1's record lists a push URL outside the hosts the roster gives it (SR-1): refused, and the URLs come from the hub URL
        let n = try await Self.net(record: { hub, api in try hub.record(api: api, push: api == "https://h1.test" ? ["wss://evil.test/v4/push"] : nil, now: now) })
        #expect(n.a.node.store.counter("record-refused") >= 1)
        #expect(await n.a.node.pushURLs().map(\.absoluteString) == ["wss://h1.test:8443/v4/push", "wss://h1.test/v4/push"])
        // a newer record of h2 that changes the token key of a week already held is an equivocation: refused, the old record stays
        try await FakeHub.federate([(n.h1, "https://h1.test", "r1"), (n.h2, "https://h2.test", "r2")], fedSeed: Self.fedSeed, seq: 2, now: now,
                                   record: { hub, api in try hub.record(api: api, seq: 2, now: now, tokenLabel: hub === n.h2 ? "changed" : "token") })
        try n.a.node.store.kvSet("roster_due", 1)
        _ = await drain(n.a.node)
        #expect(n.a.node.store.counter("record-equivocation") >= 1)
        #expect(await n.a.node.storedRecord(n.h2.hubAID)?.seq == 1)
        #expect(await n.a.node.heldRosterSeq() == 2)
    }

    // MARK: draining and push at the standby

    @Test func mailQueuedAtTheStandbyIsDrainedAndAckedThere() async throws {
        let n = try await Self.net()
        try await Self.sendViaStandby(n, text: "via standby")
        let homes = await n.h2.homeHeaders
        #expect(homes.count == 2 && homes[0] == nil && homes[1] == n.h2.hubAID, "\(homes)")
        #expect(await n.h2.mailboxCount(n.aAID) == 1)
        let rep = await drain(n.a.node, .refresh)
        let inbox = ((try? n.a.node.store.db.query("SELECT state, outcome, src, src_id, hub_id FROM inbox")) ?? []).map { "\($0.text(0)) \($0.text(1)) \($0.text(2)) \($0.int(3)) \($0.int(4))" }
        #expect(n.a.sink.items.map(\.text) == ["via standby"], "\(rep.errors) \(inbox)")
        #expect(await n.h2.mailboxCount(n.aAID) == 0)                                        // acked at the standby, by its own id
        #expect(try n.a.node.store.db.scalar("SELECT COUNT(*) FROM inbox") == 0)
        #expect(await n.h2.log.contains { $0.contains("/relay/ack") })
        // the sender learns the delivery from the hub that queued it (its own home here: the version names no via_hub)
        _ = await drain(n.b.node)
        let ix = try #require(n.b.node.store.interaction(taskID: "sb-via standby")?.ix)
        #expect(try n.b.node.store.db.query("SELECT state FROM outbox WHERE ix=?", [.text(ix)]).first?.text(0) == "delivered")
    }

    @Test func theStatusOfAForwardedVersionIsAskedOfTheHubThatQueuedIt() async throws {
        let n = try await Self.net()
        // B (homed at h2) names h1 in X-ANet-Home after home_unreachable: h2 forwards to h1, and its answer names h1 in via_hub
        let (g, body) = PushTests.grant(owner: n.aAID, home: n.h1.hubAID, mbox: [n.h1.hubAID], peer: nil)
        try n.b.node.store.applyGrant(from: n.aAID, grant: g, body: body, ts: 1, now: 1)
        await n.h2.script(path: "/relay/send", status: 502, reason: "home_unreachable", count: 1)
        _ = try await n.b.node.submit(taskID: "sb-fwd", to: n.aAID, text: "forwarded")
        _ = await drain(n.b.node)
        _ = try n.b.node.store.db.exec("UPDATE outbox SET next_at=0")
        _ = await drain(n.b.node)
        let st = n.b.node.store
        #expect(try st.db.scalar("SELECT COUNT(*) FROM outbox_ver WHERE via_hub=? AND rid IS NOT NULL", [.text(n.h1.hubAID)]) == 1)
        _ = await drain(n.a.node)
        #expect(n.a.sink.items.map(\.text) == ["forwarded"])
        let start = await n.h1.log.count
        _ = await drain(n.b.node)
        #expect(await n.h1.log.dropFirst(start).contains { $0.hasSuffix("/relay/status") })    // h2 asked h1
        let ix = try #require(st.interaction(taskID: "sb-fwd")?.ix)
        #expect(try st.db.query("SELECT state FROM outbox WHERE ix=?", [.text(ix)]).first?.text(0) == "delivered")
    }

    @Test func theStandbyIsDrainedWhileTheHomeHubIsDown() async throws {
        let n = try await Self.net()
        try await Self.sendViaStandby(n, text: "home is down")
        n.net.setDown("h1.test", true)
        let rep = await drain(n.a.node, .refresh)
        #expect(rep.errors.contains { $0.hasPrefix("transport:") }, "\(rep.errors)")      // the home poll failed
        #expect(n.a.sink.items.map(\.text) == ["home is down"])                             // the standby was drained all the same
        #expect(await n.h2.mailboxCount(n.aAID) == 0)
        n.net.setDown("h1.test", false)
    }

    // MARK: key epoch, roster changes, token keys (K1 delta review D1-D4)

    @Test func aHigherKeyEpochDiscardsTheDirectoryAtStart() async throws {
        let n = try await Self.net()
        let st = n.a.node.store, h2 = n.h2.hubAID
        #expect(st.kvGet("roster") != nil && st.kvGet("hubrec." + h2) != nil && st.kvGet("hubrec_sig." + h2) != nil)
        let e = try #require(st.kvInt("fed_epoch"))                                       // the epoch the phone started with
        ANetNode.startKeyState(st, keys: [Self.fedPub], epoch: e)                         // the same epoch: kept
        #expect(st.kvGet("roster") != nil && st.counter("roster-epoch-reset") == 0)
        ANetNode.startKeyState(st, keys: [Self.fedPub], epoch: e + 1)                     // a build of a higher epoch
        #expect(st.kvGet("fed_key") == nil && st.kvGet("roster") == nil && st.kvGet("roster_sig") == nil)
        #expect(st.kvGet("hubrec." + h2) == nil && st.kvGet("hubrec_sig." + h2) == nil && st.kvGet("hubrec." + n.h1.hubAID) == nil)
        #expect(st.kvInt("fed_epoch") == e + 1 && st.counter("roster-epoch-reset") == 1)
        #expect(try !st.db.query("SELECT k FROM kv WHERE k LIKE 'hubtok.%'").isEmpty)       // token-key pins stay
        #expect(await n.a.node.pushURLs(h2).map(\.absoluteString) == ["wss://h2.test:8443/v4/push", "wss://h2.test/v4/push"])
        ANetNode.startKeyState(st, keys: [Self.fedPub], epoch: e)                         // a lower epoch later changes nothing
        #expect(st.kvInt("fed_epoch") == e + 1)
        // the next drain fetches the directory again under the compiled key, at the new epoch; the standby stays
        _ = await drain(n.a.node)
        #expect(st.kvGet("roster") != nil && st.kvGet("hubrec." + h2) != nil)
        #expect(await n.a.node.rosterState().epoch == e + 1 && st.kvInt("fed_epoch") == e + 1)
        #expect(await n.a.node.standbyHubs() == [h2])
    }

    @Test func aBuildWithoutAFederationKeyHoldsNoDirectoryAndLeavesItsStandby() async throws {
        let n = try await Self.net()
        // the same state opened by a build that compiles no federation key (the release build today)
        let node = try await ANetNode(config: NodeConfig(directory: n.a.dir, keystore: n.a.keystore, transport: n.net, deviceName: "A", federationKeys: []))
        #expect(node.store.kvGet("fed_key") == nil && node.store.kvGet("roster") == nil && node.store.kvGet("hubrec." + n.h2.hubAID) == nil)
        #expect(node.store.counter("roster-dropped-no-key") == 1)
        let start = await n.h1.log.count
        _ = await node.drain(reason: .foreground, deadline: Date().addingTimeInterval(60))
        #expect(await node.standbyRows().isEmpty)
        #expect(await n.h2.standbyLeaves == 1)
        #expect(await !n.h1.log.dropFirst(start).contains { $0.contains("/v4/hubs") })
        #expect(await node.pushURLs().map(\.absoluteString) == ["wss://h1.test:8443/v4/push", "wss://h1.test/v4/push"])
    }

    @Test func aStandbyTheRosterNoLongerListsIsLeftAtOnce() async throws {
        let n = try await Self.net()
        try await FakeHub.federate([(n.h1, "https://h1.test", "r1")], fedSeed: Self.fedSeed, seq: 2, now: SystemNodeClock().nowMS())
        try n.a.node.store.kvSet("roster_due", 1)
        _ = await drain(n.a.node)
        #expect(await n.a.node.heldRosterSeq() == 2)
        #expect(await n.a.node.standbyRows().isEmpty)                                    // no other candidate: none
        #expect(await n.h2.standbyLeaves == 1)
    }

    @Test func noRegistrationWithoutAUsableRoster() async throws {
        let n = try await Self.net()
        let before = await n.h2.standbyRegistrations
        try n.a.node.store.kvDelete("roster")
        var r = try #require(n.a.node.store.standby(n.h2.hubAID)); r.nextRepost = 0
        try n.a.node.store.saveStandby(r)
        _ = await drain(n.a.node)
        #expect(await n.h2.standbyRegistrations == before)                               // the due re-post is skipped
        #expect(n.a.node.store.standby(n.h2.hubAID) != nil)                               // kept until a usable roster decides
    }

    @Test func aStandbysClockDoesNotSetTheClockSkewState() async throws {
        let n = try await Self.net()
        let skewed = SystemNodeClock().nowMS() + 10 * 60_000
        #expect(await n.a.node.pushClockSkew(helloTS: skewed, standby: n.h2.hubAID))
        #expect(n.a.node.store.counter("push-clock-skew") == 1)
        if case .clockSkew = await n.a.node.status().state { Issue.record("a standby hub's clock set the clock-skew state") }
        #expect(await n.a.node.pushClockSkew(helloTS: skewed))
        if case .clockSkew = await n.a.node.status().state {} else { Issue.record("the home hub's clock must set it") }
    }

    @Test func recordPushURLsAreCheckedAgainstTheHeldRosterAtUse() async throws {
        let n = try await Self.net()
        let st = n.a.node.store
        let raw = try #require(st.kvGet("roster"))
        // a newer roster moved h2's api; the record verified earlier still lists wss://h2.test/v4/push
        try st.kvSet("roster", Array(String(decoding: raw, as: UTF8.self).replacingOccurrences(of: "https://h2.test", with: "https://h2b.test").utf8))
        #expect(await n.a.node.pushURLs(n.h2.hubAID).map(\.absoluteString) == ["wss://h2b.test:8443/v4/push", "wss://h2b.test/v4/push"])
        #expect(await n.a.node.pushURLs().map(\.absoluteString) == ["wss://h1.test/v4/push"])
    }

    @Test func tokenKeysOfPastWeeksArePruned() async throws {
        let n = try await Self.net()
        let st = n.a.node.store, week = SystemNodeClock().nowMS() / HubRecord.tokenWeekMS
        let held = try st.db.scalar("SELECT COUNT(*) FROM kv WHERE k LIKE 'hubtok.%'")
        #expect(held == 2 && st.kvGet("hubtok.\(n.h2.hubAID).\(week)") != nil)
        try st.kvSet("hubtok.\(n.h2.hubAID).\(week - 2)", [UInt8](repeating: 9, count: 32))
        try st.kvSet("roster_due", 1)
        _ = await drain(n.a.node)
        #expect(st.kvGet("hubtok.\(n.h2.hubAID).\(week - 2)") == nil)
        #expect(try st.db.scalar("SELECT COUNT(*) FROM kv WHERE k LIKE 'hubtok.%'") == held)
    }

    @Test func pushAtTheStandbyHubCarriesItsMailbox() async throws {
        let n = try await Self.net()
        let pc = PushClient(node: n.a.node, dialer: n.net, timing: PushTests.fast, standby: n.h2.hubAID)
        await pc.start()
        #expect(await PushTests.until { await pc.state == .live })
        let subs2 = await n.p2.acceptedSubs, subs1 = await n.p1.acceptedSubs
        #expect(subs2 == 1 && subs1 == 0)                                                        // signed for h2's AID and authority
        #expect(n.a.node.pushGate.live(n.h2.hubAID) && !n.a.node.pushGate.live)
        try await Self.sendViaStandby(n, text: "pushed at standby")
        #expect(await PushTests.until { n.a.sink.items.count == 1 })
        #expect(await PushTests.until { await n.h2.mailboxCount(n.aAID) == 0 })
        #expect(await n.p2.nodeFrames.contains("ack"))
        // a foreground drain while the standby channel is live polls nothing there (B, homed at h2, polls there in its own drains)
        let logStart = await n.h2.log.count
        _ = await drain(n.a.node)
        #expect(await n.h2.log.dropFirst(logStart).filter { $0.contains("/relay/poll") }.isEmpty)
        await pc.stop()
        #expect(!n.a.node.pushGate.live(n.h2.hubAID))
    }

    // MARK: publications

    @Test func kelPushUnknownAidIsDoneAndARegistrationFollowsAKeyEvent() async throws {
        let n = try await Self.net()
        let before = await n.h2.standbyRegistrations
        // the standby last confirmed an older tip (as after a key event): the KEL goes first, `unknown_aid` counts as done, then the
        // registration with a notice about the new tip confirms it
        var r = try #require(n.a.node.store.standby(n.h2.hubAID)); r.kelSeq = 0; r.kelPushed = 0
        try n.a.node.store.saveStandby(r)
        _ = await drain(n.a.node)
        let tip = try #require(n.a.node.store.ownKEL().last).event.seq
        let after = try #require(n.a.node.store.standby(n.h2.hubAID))
        var pushes = await n.h2.kelPushes, regs = await n.h2.standbyRegistrations
        #expect(pushes == 1 && regs == before + 1)
        #expect(after.kelPushed == tip && after.kelSeq == tip && after.lastError == nil)
        _ = await drain(n.a.node)
        pushes = await n.h2.kelPushes; regs = await n.h2.standbyRegistrations
        #expect(pushes == 1 && regs == before + 1)
    }

    @Test func keySetsReachEveryMailboxHub() async throws {
        let n = try await Self.net()
        let old = try #require(n.a.node.store.kvInt("own_keyset_seq"))
        try n.a.node.store.kvSet("keys_published_at", 1)            // the set is due for its republication (older than 6 days)
        _ = await drain(n.a.node)
        let seq = try #require(n.a.node.store.kvInt("own_keyset_seq"))
        let s1 = await n.h1.storedKeysSeq(n.aAID), s2 = await n.h2.storedKeysSeq(n.aAID)
        #expect(seq > old && s1 == seq && s2 == seq)
        #expect(n.a.node.store.standby(n.h2.hubAID)?.keysSeq == seq)
    }

    @Test func noStandbyModeLeavesTheStandbyHub() async throws {
        let n = try await Self.net()
        try await n.a.node.setStandbyMode(.none)
        _ = await drain(n.a.node)
        let leaves = await n.h2.standbyLeaves, still = await n.h2.isStandby(n.aAID)
        #expect(leaves == 1 && !still)
        #expect(await n.a.node.standbyHubs().isEmpty)
    }

    @Test func aLostStandbyRowIsRegisteredAgain() async throws {
        let n = try await Self.net()
        await n.h2.dropStandby(n.aAID)                     // the row ended there (expired, or the hub's data was lost)
        _ = await drain(n.a.node, .refresh)              // the poll there is refused: unauthorized
        #expect(n.a.node.store.standby(n.h2.hubAID)?.registered == false)
        _ = await drain(n.a.node, .refresh)
        #expect(await n.h2.isStandby(n.aAID))
    }

    @Test func dailyRepostIsInTheNextUTCDay() async throws {
        let n = try await Self.net()
        let t: UInt64 = 1_800_000_000_000, day = Limits.dayMS
        for _ in 0..<20 {
            let r = await n.a.node.nextDailyRepost(after: t)
            #expect(r >= (t / day + 1) * day && r < (t / day + 2) * day)
        }
    }

    // MARK: push-client residuals of the K1 review

    @Test func aHelloMismatchReachesTheLongPoll() async throws {
        let r = try await PushTests.rig()
        await r.push.set(helloAID: r.aAID)                  // a hub that names another AID on every connection
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: PushTests.fast)
        await pc.start()
        #expect(await PushTests.until { await pc.state == .longPoll })
        #expect(await r.hub.longPolls >= 1)
        #expect(r.b.node.store.counter("push-hello-mismatch") >= 2)
        await pc.stop()
    }

    @Test func anUpgradeRefusedWith400IsReportedAndNotRetriedAtOnce() async throws {
        let r = try await PushTests.rig()
        await r.push.set(upgradeFailures: 1, status: 400)
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: PushTests.fast)
        await pc.start()
        #expect(await PushTests.until { await pc.state == .longPoll })
        #expect(await pc.lastRefusal == "upgrade_400")
        #expect(r.b.node.store.counter("push-upgrade-400") == 1)
        #expect(await r.push.connects == 1)
        await pc.stop()
    }

    @Test func tsStaleOnSubLearnsTheFloorWithOneSignedRequest() async throws {
        let r = try await PushTests.rig()
        let floor = SystemNodeClock().nowMS() + 20_000
        await r.hub.setFloor(r.bAID, floor)
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: PushTests.fast)
        await pc.start()
        #expect(await PushTests.until { await pc.state == .live })
        let subs = await r.push.subTimes
        #expect(subs.count == 2 && subs[0] <= floor && subs[1] > floor, "\(subs)")
        #expect(await r.hub.log.contains { $0.contains("/relay/poll") })
        await pc.stop()
    }

    @Test func aDeferredRowStaysAheadOfTheCursorAcrossADisconnect() async throws {
        let r = try await PushTests.rig()
        await r.push.set(inlineMax: 16)                     // every row is announced without env and fetched by poll
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: PushTests.fast)
        await pc.start()
        #expect(await PushTests.until { await pc.state == .live })
        await r.hub.script(path: "/relay/poll", status: 503, reason: "hub_error", count: 1)
        _ = try await r.a.node.submit(taskID: "d1", to: r.bAID, text: "deferred")
        _ = await drain(r.a.node)
        #expect(await PushTests.until { await r.push.nodeFrames.contains("defer") })
        #expect((r.b.node.store.kvInt("push_after." + r.hub.hubAID) ?? 0) == 0)          // the cursor did not pass the deferred row
        await r.push.closeAll(code: 4503)                   // a disconnect before the next redo
        #expect(await PushTests.until(10) { r.b.sink.items.count == 1 })
        await pc.stop()
    }

    @Test func theCursorStartsOverAfterAHubRestore() async throws {
        let r = try await PushTests.rig()
        _ = try await r.a.node.submit(taskID: "c1", to: r.bAID, text: "after restore")
        _ = await drain(r.a.node)
        try r.b.node.store.kvSet("push_after." + r.hub.hubAID, 1_000)                  // a cursor from before the hub went back
        let pc = PushClient(node: r.b.node, dialer: r.push, timing: PushTests.fast)
        await pc.start()
        #expect(await PushTests.until { r.b.sink.items.count == 1 })
        #expect(r.b.node.store.counter("push-cursor-reset") == 1)
        #expect(await r.push.nodeFrames.contains("redo"))
        await pc.stop()
    }
}
