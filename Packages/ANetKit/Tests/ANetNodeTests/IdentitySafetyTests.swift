import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire

@Suite(.serialized) struct IdentitySafetyTests {
    private func fresh() throws -> (NodeIdentity, MemoryKeystore, NodeStore) {
        let ks = MemoryKeystore()
        let store = try NodeStore(url: tempDir("idsafe").appendingPathComponent("node.sqlite"))
        let ident = NodeIdentity(keystore: ks, store: store, random: SystemRandom())
        return (ident, ks, store)
    }

    @Test func aKelReadErrorNeverReadsAsEmpty() throws {
        let (ident, ks, store) = try fresh()
        _ = try ident.create(now: 1_000_000, name: "t")
        #expect(NodeIdentity.check(keystore: ks, store: store) == .ok)
        let signBefore = try ks.get(.signCurrent)
        try store.db.exec("ALTER TABLE kel RENAME TO kel_gone")           // every later SELECT fails
        #expect(NodeIdentity.check(keystore: ks, store: store) == .unavailable)
        #expect(try ks.get(.signCurrent) == signBefore)
    }

    @Test func anUndecodableKelRowIsAMismatchNotEmpty() throws {
        let (ident, ks, store) = try fresh()
        _ = try ident.create(now: 1_000_000, name: "t")
        try store.db.exec("UPDATE kel SET event=x'00'")
        #expect(NodeIdentity.check(keystore: ks, store: store) == .mismatch)
    }

    @Test func aKilledAdoptRotIsFinishedNotBricked() throws {
        let (ident, ks, store) = try fresh()
        let icp = try ident.create(now: 1_000_000, name: "t").kel[0]
        let rot = try ident.prepareWitnessRot(hubAID: try FakeHub().hubAID, now: 2_000_000)
        // killed after the KEL append, before sign.current moved: tip is the rot, sign.current still k0
        try store.db.transaction { try store.appendKEL(rot) }
        #expect(NodeIdentity.check(keystore: ks, store: store) == .mismatch)
        NodeIdentity.repair(keystore: ks, store: store)
        #expect(NodeIdentity.check(keystore: ks, store: store) == .ok)
        #expect(try ks.get(.k0) == nil)
        #expect(try ks.get(.signCurrent) == ks.get(.k1))
        // a second adoption of the same rot is harmless
        try ident.adoptRot(rot)
        #expect(NodeIdentity.check(keystore: ks, store: store) == .ok)
        _ = icp
    }
}

@Suite(.serialized) struct JoinResumeTests {
    @Test func aJoinWhoseResponseWasLostResumesWithThePendingRot() async throws {
        let hub = try FakeHub()
        await hub.loseRegisterResponse()
        let p = try await makePhone(hub, join: false)
        _ = try await p.node.ownCard()
        let r1 = await drain(p.node)
        let aid = try await p.node.ownCard().aid
        #expect(await hub.registered(aid), "the hub took the registration: \(r1)")
        #expect(p.node.store.kvGet("pending_rot") != nil)
        let r2 = await drain(p.node)
        #expect(r2.errors.isEmpty, "second drain: \(r2)")
        #expect(await p.node.status().state == .ready)
        #expect(p.node.store.kvGet("pending_rot") == nil)
    }
}

@Suite(.serialized) struct ReplayPruneTests {
    @Test func expiredReplayRowsAreDeletedAtTheMailboxPass() async throws {
        let hub = try FakeHub()
        let p = try await makePhone(hub)
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        try p.node.store.db.exec("INSERT INTO replay(from_aid,mid,exp) VALUES('old',x'01',?)", [.u(now - 3 * Limits.dayMS)])
        try p.node.store.db.exec("INSERT INTO replay(from_aid,mid,exp) VALUES('live',x'02',?)", [.u(now + Limits.dayMS)])
        _ = await drain(p.node)
        #expect(try p.node.store.db.scalar("SELECT COUNT(*) FROM replay WHERE from_aid='old'") == 0)
        #expect(try p.node.store.db.scalar("SELECT COUNT(*) FROM replay WHERE from_aid='live'") == 1)
    }
}
