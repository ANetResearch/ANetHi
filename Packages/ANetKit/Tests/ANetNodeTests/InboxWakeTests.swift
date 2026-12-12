import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire

/// Phase 4 item 4.4, the phone side of an ANet Inbox's wake (contract 1.1, "Waking a phone that fetches"): a `message.send/1` call whose
/// arguments are `{"kind":"wake","n":<n>}`. B stands in for the Inbox's node and calls the phone A as the Inbox does (`WakeBody`).
@Suite(.serialized) struct InboxWakeTests {
    /// A has B in its book only to be called (an Inbox it adopted); B, the Inbox's node, allows A (a device of its group).
    static func pair() async throws -> NodeExchangeTests.Pair {
        let hub = try FakeHub()
        let a = try await makePhone(hub, name: "A"), b = try await makePhone(hub, name: "B")
        let aAID = try await a.node.ownCard().aid, bAID = try await b.node.ownCard().aid
        try await a.node.ensureCallPeer(aid: bAID, name: "ink-mac")
        try await b.node.addPeer(aid: aAID, name: "A", role: .allow, hello: false)
        return NodeExchangeTests.Pair(hub: hub, a: a, b: b, aAID: aAID, bAID: bAID)
    }

    static func wake(_ p: NodeExchangeTests.Pair, _ id: String, args: String = #"{"kind":"wake","n":3}"#) async throws {
        try await p.b.node.call(callID: id, to: p.aAID, capability: "message.send/1", args: Array(args.utf8))
    }

    static func rows(_ n: ANetNode, _ table: String) throws -> Int64 { try n.store.db.scalar("SELECT COUNT(*) FROM \(table)") }

    @Test func theWakeIsReadFromTheCapabilityAndKindAlone() {
        #expect(InboxWake.read(capability: "message.send/1", args: #"{"kind":"wake","n":1}"#) == .init(n: 1))
        #expect(InboxWake.read(capability: "message.send/1", args: #"{"n":42,"kind":"wake"}"#) == .init(n: 42))
        // Any other member is ignored, never read as content; a counter that is not a positive integer is no counter.
        #expect(InboxWake.read(capability: "message.send/1", args: #"{"kind":"wake","n":2,"text":"hello"}"#) == .init(n: 2))
        #expect(InboxWake.read(capability: "message.send/1", args: #"{"kind":"wake"}"#) == .init(n: nil))
        #expect(InboxWake.read(capability: "message.send/1", args: #"{"kind":"wake","n":0}"#) == .init(n: nil))
        #expect(InboxWake.read(capability: "message.send/1", args: #"{"kind":"wake","n":true}"#) == .init(n: nil))
        #expect(InboxWake.read(capability: "message.send/1", args: #"{"kind":"wake","n":"3"}"#) == .init(n: nil))
        #expect(InboxWake.read(capability: "message.send/1", args: #"{"kind":"wake","n":1.5}"#) == .init(n: nil))
        // Not a wake: another kind, another capability, not an object.
        #expect(InboxWake.read(capability: "message.send/1", args: #"{"kind":"text","text":"wake"}"#) == nil)
        #expect(InboxWake.read(capability: "inbox.query/1", args: #"{"kind":"wake","n":1}"#) == nil)
        #expect(InboxWake.read(capability: "message.send/1", args: "[1]") == nil)
        #expect(InboxWake.read(capability: "message.send/1", args: "") == nil)
    }

    @Test func aWakeIsAnsweredAndLeavesOnlyTheInboxAndItsCounter() async throws {
        let p = try await Self.pair()
        try await Self.wake(p, "w1")
        _ = await drain(p.b.node)                                        // B's outbox reaches the hub
        let rep = await drain(p.a.node)
        #expect(rep.inboxWakes == 1 && rep.tasksReceived == 0 && rep.held == 0)
        // No task, no event, no stored message: only the AID and the counter, for the app to take once.
        #expect(p.a.sink.items.isEmpty)
        #expect(!p.a.log.events.contains { if case .inbound = $0 { true } else if case .held = $0 { true } else { false } })
        #expect(try Self.rows(p.a.node, "message WHERE dir='in'") == 0)
        #expect(await p.a.node.takeInboxWakes() == [p.bAID: 3])
        #expect(await p.a.node.takeInboxWakes().isEmpty)
        // The Inbox's node gets a completed call (the Inbox does not read the answer).
        _ = await drain(p.b.node)
        #expect(await p.b.node.callOutcome("w1") == .done(observed: Array("{}".utf8), verified: true))
        // Once the answer has left, the phone keeps nothing of the wake.
        for _ in 0..<3 { _ = await drain(p.a.node) }
        #expect(try Self.rows(p.a.node, "interaction") == 0)
        #expect(try Self.rows(p.a.node, "message") == 0)
        #expect(try Self.rows(p.a.node, "outbox") == 0)
    }

    @Test func otherMembersAreNeverKept() async throws {
        let p = try await Self.pair()
        try await Self.wake(p, "w2", args: #"{"kind":"wake","n":9,"text":"secret words","thread":"t-1"}"#)
        _ = await drain(p.b.node)
        #expect(await drain(p.a.node).inboxWakes == 1)
        #expect(await p.a.node.takeInboxWakes() == [p.bAID: 9])
        #expect(p.a.sink.items.isEmpty)
        let secret = Array("secret words".utf8)
        for (table, column) in [("message", "body"), ("interaction", "task_doc"), ("interaction", "text")] {
            let blobs = try p.a.node.store.db.query("SELECT CAST(\(column) AS BLOB) FROM \(table)").map { $0.blob(0) }
            #expect(!blobs.contains { b in b.count >= secret.count && (0...(b.count - secret.count)).contains { Array(b[$0..<($0 + secret.count)]) == secret } })
        }
    }

    @Test func anInboxHandsThePhoneNoOtherCall() async throws {
        let p = try await Self.pair()
        try await p.b.node.call(callID: "x1", to: p.aAID, capability: "message.send/1", args: Array(#"{"kind":"text","id":"n-1","text":"hello"}"#.utf8))
        try await p.b.node.call(callID: "x2", to: p.aAID, capability: "inbox.query/1", args: Array(#"{"op":"sync"}"#.utf8))
        _ = await drain(p.b.node)
        let rep = await drain(p.a.node)
        #expect(rep.inboxWakes == 0 && rep.tasksReceived == 0)
        #expect(p.a.sink.items.isEmpty)
        #expect(await p.a.node.takeInboxWakes().isEmpty)
        _ = await drain(p.b.node)
        #expect(await p.b.node.callOutcome("x1") == .failed(reason: "capability_not_public"))
        #expect(await p.b.node.callOutcome("x2") == .failed(reason: "capability_not_public"))
    }

    @Test func aStrangersWakeIsRefusedAndNeverHeld() async throws {
        let hub = try FakeHub()
        let a = try await makePhone(hub, name: "A"), c = try await makePhone(hub, name: "C")
        let aAID = try await a.node.ownCard().aid
        try await a.node.setPolicy(.approve)                             // even a phone that holds strangers' tasks
        try await c.node.addPeer(aid: aAID, name: "A", role: .allow, hello: false)
        try await c.node.call(callID: "s1", to: aAID, capability: "message.send/1", args: Array(#"{"kind":"wake","n":1}"#.utf8))
        _ = await drain(c.node)
        let rep = await drain(a.node)
        #expect(rep.inboxWakes == 0 && rep.held == 0)
        #expect(await a.node.takeInboxWakes().isEmpty)
        _ = await drain(c.node)
        #expect(await c.node.callOutcome("s1") == .failed(reason: "not_accepting"))
    }
}
