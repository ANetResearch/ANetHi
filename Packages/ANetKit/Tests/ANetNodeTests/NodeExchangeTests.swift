import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire

/// Two phones through the in-process hub: the whole task path of spec 2.3 and 2.4 and the mailbox rules of 2.6.
@Suite(.serialized) struct NodeExchangeTests {
    struct Pair { let hub: FakeHub; let a: Phone; let b: Phone; let aAID: String; let bAID: String }

    static func pair(policyB: NodePolicy = .closed, aIsOwnerOfB: Bool = true) async throws -> Pair {
        let hub = try FakeHub()
        let a = try await makePhone(hub, name: "A"), b = try await makePhone(hub, name: "B")
        let aAID = try await a.node.ownCard().aid, bAID = try await b.node.ownCard().aid
        try await a.node.addPeer(aid: bAID, name: "B", role: .owner, hello: false)
        if aIsOwnerOfB { try await b.node.addPeer(aid: aAID, name: "A", role: .owner, hello: false) }
        try await b.node.setPolicy(policyB)
        return Pair(hub: hub, a: a, b: b, aAID: aAID, bAID: bAID)
    }

    @Test func taskGoesThereAndBackWithAVerifiedReceipt() async throws {
        let p = try await Self.pair()
        let id = try await p.a.node.submit(taskID: "t1", to: p.bAID, text: "Summarise 你好 <b>")
        #expect(id == "t1")
        #expect(await p.a.log.wait { if case .delivery("t1", .handedToHub) = $0 { true } else { false } })
        let rb = await drain(p.b.node)
        #expect(rb.tasksReceived == 1 && rb.acked == 1, "\(rb)")
        let item = try #require(p.b.sink.items.first)
        #expect(item.text == "Summarise 你好 <b>" && item.fromAID == p.aAID && item.role == .owner)
        #expect(await p.hub.mailboxCount(p.bAID) == 0)                      // acked after the handoff
        #expect(await p.b.node.unrespondedInbound() == [item.ix])
        try await p.b.node.respond(to: item.ix, .done(text: "the answer"))
        try await p.b.node.respond(to: item.ix, .failed(reason: "late"))     // idempotent: ignored
        #expect(await p.b.node.unrespondedInbound() == [])
        _ = await drain(p.a.node)
        #expect(await p.a.log.wait { if case .taskFinished("t1", "the answer", true, _) = $0 { true } else { false } })
        #expect(await p.a.log.wait { if case .delivery("t1", .delivered) = $0 { true } else { false } })
        #expect(await p.b.log.wait { if case .inbound = $0 { true } else { false } })
    }

    @Test func submittingTheSameTaskTwiceSendsOneEnvelope() async throws {         // I6 shape
        let p = try await Self.pair()
        _ = try await p.a.node.submit(taskID: "dup", to: p.bAID, text: "once")
        _ = try await p.a.node.submit(taskID: "dup", to: p.bAID, text: "once")
        #expect(try p.a.node.store.db.scalar("SELECT COUNT(*) FROM outbox") == 1)
        #expect(await p.hub.mailboxCount(p.bAID) == 1)
        _ = await drain(p.b.node)
        #expect(p.b.sink.items.count == 1)
    }

    @Test func aRejectedHandoffIsNotAckedAndComesBack() async throws {                // spec 2.6 item 1, ack-after-persist
        let p = try await Self.pair()
        _ = try await p.a.node.submit(taskID: "t2", to: p.bAID, text: "keep me")
        p.b.sink.failNext(2)                                                        // the drain retries the handoff once more
        let r1 = await drain(p.b.node)
        #expect(r1.tasksReceived == 0 && r1.acked == 0)
        #expect(await p.hub.mailboxCount(p.bAID) == 1)                              // still on the hub
        let r2 = await drain(p.b.node)
        #expect(r2.tasksReceived == 1 && r2.acked == 1)
        #expect(await p.hub.mailboxCount(p.bAID) == 0)
        #expect(p.b.sink.items.count == 1)
    }

    @Test func aSkippedAckRedeliversWithoutADuplicateTask() async throws {            // I4/I6 shape
        let p = try await Self.pair()
        _ = try await p.a.node.submit(taskID: "t3", to: p.bAID, text: "once only")
        setenv("ANET_FAULTS", "skipAck", 1)
        let r1 = await drain(p.b.node)
        unsetenv("ANET_FAULTS")
        #expect(r1.tasksReceived == 1 && r1.acked == 0)
        #expect(await p.hub.mailboxCount(p.bAID) == 1)
        let r2 = await drain(p.b.node)
        #expect(r2.acked == 1 && r2.tasksReceived == 0)
        #expect(await p.hub.mailboxCount(p.bAID) == 0)
        #expect(p.b.sink.items.count == 1)
        #expect(try p.b.node.store.db.scalar("SELECT COUNT(*) FROM interaction WHERE role='provider'") == 1)
    }

    @Test func aStrangerIsRefusedAndToldWhy() async throws {                          // I5 shape, closed policy
        let p = try await Self.pair(aIsOwnerOfB: false)
        _ = try await p.a.node.submit(taskID: "t4", to: p.bAID, text: "let me in")
        let rb = await drain(p.b.node)
        #expect(rb.tasksReceived == 0 && rb.acked == 1 && rb.refused == 0)
        #expect(p.b.sink.items.isEmpty)
        _ = await drain(p.a.node)
        #expect(await p.a.log.wait { if case .delivery("t4", .refused("not_accepting")) = $0 { true } else { false } })
    }

    @Test func approvePolicyHoldsThenAllowProcessesAndDenyLeavesNothing() async throws {   // I5 and I12 shape
        let p = try await Self.pair(policyB: .approve, aIsOwnerOfB: false)
        _ = try await p.a.node.submit(taskID: "t5", to: p.bAID, text: "hold me")
        let rb = await drain(p.b.node)
        #expect(rb.held == 1 && rb.acked == 1 && p.b.sink.items.isEmpty)
        let held = await p.b.node.heldItems()
        #expect(held.count == 1 && held[0].text == "hold me")
        #expect(await p.b.node.status().inboundHeld == 1)
        _ = await drain(p.a.node)
        #expect(await p.a.log.wait { if case .delivery("t5", .delivered) = $0 { true } else { false } })     // tok(1) once held
        try await p.b.node.decideHeld(ix: held[0].ix, allow: true)
        #expect(p.b.sink.items.count == 1)
        #expect(await p.b.node.peers().first?.role == .allow)
        #expect(await p.b.node.heldItems().isEmpty)
        // a second sender is denied: nothing stays behind
        _ = try await p.a.node.submit(taskID: "t6", to: p.bAID, text: "second")
        _ = await drain(p.b.node)
        #expect(p.b.sink.items.count == 2)                                        // A is now `allow`
        try await p.b.node.removePeer(aid: p.aAID)
        _ = try await p.a.node.submit(taskID: "t7", to: p.bAID, text: "third")
        _ = await drain(p.b.node)
        let h2 = await p.b.node.heldItems()
        #expect(h2.count == 1)
        try await p.b.node.decideHeld(ix: h2[0].ix, allow: false)
        #expect(await p.b.node.heldItems().isEmpty && p.b.sink.items.count == 2)
        _ = await drain(p.a.node)
        #expect(await p.a.log.wait { if case .taskFailed("t7", "denied") = $0 { true } else { false } })
    }

    @Test func aHeldItemExpiresAfter72Hours() async throws {                         // I12 shape
        let p = try await Self.pair(policyB: .approve, aIsOwnerOfB: false)
        _ = try await p.a.node.submit(taskID: "t8", to: p.bAID, text: "expire me")
        _ = await drain(p.b.node)
        #expect(await p.b.node.heldItems().count == 1)
        try p.b.node.store.db.exec("UPDATE held SET created_at = created_at - ?", [.u(73 * Limits.hourMS)])
        _ = await drain(p.b.node)
        #expect(await p.b.node.heldItems().isEmpty)
        _ = await drain(p.a.node)
        #expect(await p.a.log.wait { if case .taskFailed("t8", "pending_expired") = $0 { true } else { false } })
    }

    @Test func aCancelledInteractionIsNotAnswered() async throws {
        let p = try await Self.pair()
        _ = try await p.a.node.submit(taskID: "t9", to: p.bAID, text: "cancel me")
        _ = await drain(p.b.node)
        let ix = try #require(p.b.sink.items.first?.ix)
        try await p.a.node.cancel(taskID: "t9")
        _ = await drain(p.b.node)
        #expect(await p.b.log.wait { if case .inboundCanceled(ix) = $0 { true } else { false } })
        try await p.b.node.respond(to: ix, .done(text: "too late"))
        #expect(try p.b.node.store.db.scalar("SELECT COUNT(*) FROM outbox WHERE kind='anet.result/1'") == 0)
    }

    @Test func aFailedAndARejectedResponseReachTheRequester() async throws {
        let p = try await Self.pair()
        _ = try await p.a.node.submit(taskID: "f1", to: p.bAID, text: "will fail")
        _ = try await p.a.node.submit(taskID: "f2", to: p.bAID, text: "will be rejected")
        _ = await drain(p.b.node)
        let items = p.b.sink.items
        #expect(items.count == 2)
        try await p.b.node.respond(to: items[0].ix, .failed(reason: "boom"))
        try await p.b.node.respond(to: items[1].ix, .rejected(reason: "denied"))
        _ = await drain(p.a.node)
        #expect(await p.a.log.wait { if case .taskFailed("f1", "boom") = $0 { true } else { false } })
        #expect(await p.a.log.wait { if case .taskFailed("f2", "denied") = $0 { true } else { false } })
    }

    @Test func pairingHelloMakesThePeerActive() async throws {
        let hub = try FakeHub()
        let a = try await makePhone(hub, name: "A"), b = try await makePhone(hub, name: "B")
        let aAID = try await a.node.ownCard().aid, bAID = try await b.node.ownCard().aid
        try await a.node.addPeer(aid: bAID, name: "B")                       // first peer: owner, hello queued
        #expect(await a.node.peers().first?.role == .owner)
        _ = await drain(a.node)                                              // sends the hello probe
        // B has not paired A: closed policy refuses it, and A learns it from the token
        _ = await drain(b.node)
        _ = await drain(a.node)
        #expect(await a.log.wait { if case .pairing(bAID, .awaitingTrust) = $0 { true } else { false } })
        // B trusts A, A checks again
        try await b.node.addPeer(aid: aAID, name: "A", role: .trust, hello: false)
        try await a.node.recheck(aid: bAID)
        _ = await drain(a.node); _ = await drain(b.node); _ = await drain(a.node)
        #expect(await a.log.wait { if case .pairing(bAID, .active) = $0 { true } else { false } })
        #expect(await a.node.peers().first?.pairing == .active)
    }

    /// I10 shape: the sender cancels while the phone is away; the delegate row must still drain, and the kernel never sees the task.
    @Test func aDelegateCancelledBeforeHandoffStillDrains() async throws {
        let p = try await Self.pair()
        _ = try await p.a.node.submit(taskID: "c1", to: p.bAID, text: "gone before you woke")
        try await p.a.node.cancel(taskID: "c1")
        let rb = await drain(p.b.node)
        #expect(p.b.sink.items.isEmpty, "\(rb)")
        #expect(await p.hub.mailboxCount(p.bAID) == 0)
    }
}
