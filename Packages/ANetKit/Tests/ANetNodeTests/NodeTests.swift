import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire

@Suite(.serialized) struct NodeJoinTests {
    @Test func joinsAnOpenHub() async throws {
        let hub = try FakeHub()
        let p = try await makePhone(hub)
        let s = await p.node.status()
        #expect(s.state == .ready)
        #expect(s.hubAID == hub.hubAID)
        let aid = try #require(s.aid)
        #expect(await hub.registered(aid))
        #expect(s.keysValidThrough != nil)
        #expect(s.lastNoticeAt != nil)
        // identity is witnessed by the hub after the join, and the keys moved on from k0
        #expect(try p.keystore.get(.k0) == nil)
    }

    @Test func joinIfNeededRegistersANodeThatNeverJoined() async throws {
        let hub = try FakeHub()
        let p = try await makePhone(hub, join: false)                    // hub pinned at configure, no identity, never drained
        #expect(await p.node.joinIfNeeded(deadline: Date().addingTimeInterval(60)))
        let s = await p.node.status()
        #expect(s.state == .ready)
        #expect(await hub.registered(try #require(s.aid)))
        #expect(await p.node.joinIfNeeded(deadline: Date().addingTimeInterval(60)))   // registered: no second join
    }

    @Test func closedHubWaitsForAdmissionThenJoins() async throws {
        let hub = try FakeHub(closed: true)
        let p = try await makePhone(hub, join: false)
        let aid = try await p.node.ownCard().aid
        var rep = await drain(p.node)
        #expect(rep.finishedCleanly == false)
        #expect(await p.node.status().state == .awaitingAdmission)
        #expect(await hub.registered(aid) == false)
        await hub.admit(aid)
        rep = await drain(p.node)
        #expect(rep.errors.isEmpty)
        #expect(await p.node.status().state == .ready)
        #expect(await hub.registered(aid))
    }

    @Test func powIsSolvedInTheForegroundOnly() async throws {
        let hub = try FakeHub()
        await hub.requirePoW(Array(repeating: 7, count: 32))
        let p = try await makePhone(hub, join: false)
        let rep = await p.node.drain(reason: .refresh, deadline: Date().addingTimeInterval(60))
        #expect(rep.errors.contains("join_deferred"))          // spec 4.1a item 2
        // the fake asks 8 bits; the node solves what the hub asks for up to 22
        _ = try await p.node.ownCard()
        let rep2 = await drain(p.node)
        #expect(rep2.errors.isEmpty, "\(rep2.errors)")
        #expect(await p.node.status().state == .ready)
    }

    @Test func clockSkewIsReportedAndRecovers() async throws {
        let hub = try FakeHub()
        let clock = OffsetClock(offsetMS: 10 * 60_000)
        let p = try await makePhone(hub, clock: clock, join: false)
        _ = try await p.node.ownCard()
        _ = await drain(p.node)
        var st = await p.node.status().state
        if case .clockSkew(let s) = st { #expect(abs(s) >= 500) } else { Issue.record("state \(st)") }
        clock.setOffset(ms: 0)
        let rep2 = await drain(p.node)
        st = await p.node.status().state
        let tail = await hub.log.suffix(8)
        #expect(st == .ready, "state after recovery: \(st) \(rep2) \(tail)")
    }

    @Test func restartKeepsTheIdentityAndDoesNotRegisterAgain() async throws {
        let hub = try FakeHub()
        let ks = MemoryKeystore(); let dir = tempDir("restart")
        let a = try await makePhone(hub, keystore: ks, dir: dir)
        let aid = try await a.node.ownCard().aid
        let before = await hub.log.filter { $0.contains("/register") }.count
        let b = try await makePhone(hub, keystore: ks, dir: dir, join: false)
        #expect(await b.node.status().aid == aid)
        #expect(await b.node.status().state == .ready)
        _ = await drain(b.node)
        #expect(await hub.log.filter { $0.contains("/register") }.count == before)
    }

    @Test func keysRollbackIsRecovered() async throws {                    // I8 shape
        let hub = try FakeHub()
        let p = try await makePhone(hub)
        try p.node.store.kvSet("enc_seq", UInt64(0))
        try await p.node.republishForTest()
        let aid = try await p.node.ownCard().aid
        #expect(await hub.storedKeysSeq(aid) > 0)
    }
}

extension ANetNode {
    func republishForTest() async throws { try await publishKeys(signer: ident.currentSigner()) }
}
