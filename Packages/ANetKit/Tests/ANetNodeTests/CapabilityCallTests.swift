import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire

/// Capability calls as a requester (the client part of the native node that an ANet Inbox pull device needs), through the in-process hub.
/// B stands in for the computer's node and answers the way the Go daemon does (`testRespondCapability`).
@Suite(.serialized) struct CapabilityCallTests {
    static func pair() async throws -> NodeExchangeTests.Pair {
        let hub = try FakeHub()
        let a = try await makePhone(hub, name: "A"), b = try await makePhone(hub, name: "B")
        let aAID = try await a.node.ownCard().aid, bAID = try await b.node.ownCard().aid
        try await a.node.ensureCallPeer(aid: bAID, name: "ink-mac")
        try await b.node.addPeer(aid: aAID, name: "A", role: .allow, hello: false)
        return NodeExchangeTests.Pair(hub: hub, a: a, b: b, aAID: aAID, bAID: bAID)
    }

    @Test func aCallCarriesTheCapabilityAndArgumentsTheWayGoReadsThem() async throws {
        let p = try await Self.pair()
        try await p.a.node.call(callID: "c1", to: p.bAID, capability: "inbox.query/1", args: Array(#"{"op":"sync","since":7}"#.utf8))
        #expect(await p.a.node.callOutcome("c1") == .pending)
        _ = await drain(p.b.node)
        let item = try #require(p.b.sink.items.first)
        #expect(item.text == "invoke capability inbox.query/1")
        let call = try #require(await p.b.node.testCapabilityCall(ix: item.ix))
        #expect(call.capability == "inbox.query/1")
        #expect(call.args == #"{"op":"sync","since":7}"#)
        // The TaskDoc: requires[0] = {id, type capability, necessity must}; contexts[0] = args (json), then the private binding.
        let i = try #require(p.b.node.store.interaction(item.ix))
        let doc = try TaskDoc.decode(i.taskDoc)
        let t = try #require(doc.tasks.first)
        #expect(t.requires == [TaskRequire(id: "inbox.query/1", type: "capability", necessity: "must")])
        #expect(t.contexts.first == TaskContext(key: "args", value: #"{"op":"sync","since":7}"#, format: "json"))
        #expect((try? TaskBinding.read(doc)) != nil)
        // No task event on the requester side: a call is not a task of the app.
        #expect(!p.a.log.events.contains { if case .delivery = $0 { true } else { false } })
    }

    @Test func theAnswerComesBackVerifiedAndIsForgottenOnRequest() async throws {
        let p = try await Self.pair()
        try await p.a.node.call(callID: "c2", to: p.bAID, capability: "inbox.query/1", args: Array(#"{"op":"hello","contract":"1.1"}"#.utf8))
        _ = await drain(p.b.node)
        let item = try #require(p.b.sink.items.first)
        let answer = #"{"inbox":{"aid":"x","contract":"1.1"},"time":1796800000}"#
        try await p.b.node.testRespondCapability(ix: item.ix, observed: answer)
        await p.b.node.testFlush()
        _ = await drain(p.a.node)
        #expect(await p.a.node.callOutcome("c2") == .done(observed: Array(answer.utf8), verified: true))
        #expect(!p.a.log.events.contains { if case .taskFinished = $0 { true } else if case .taskStep = $0 { true } else { false } })
        await p.a.node.forgetCall("c2")
        #expect(await p.a.node.callOutcome("c2") == .unknown)
        #expect(try p.a.node.store.db.scalar("SELECT COUNT(*) FROM interaction") == 0)
        #expect(try p.a.node.store.db.scalar("SELECT COUNT(*) FROM outbox") == 0)
    }

    @Test func aRefusalByTheServiceCarriesItsReason() async throws {
        let p = try await Self.pair()
        try await p.a.node.call(callID: "c3", to: p.bAID, capability: "inbox.query/1", args: Array(#"{"op":"sync"}"#.utf8))
        _ = await drain(p.b.node)
        let item = try #require(p.b.sink.items.first)
        try await p.b.node.testRespondCapability(ix: item.ix, observed: "", failReason: "not_owner")
        await p.b.node.testFlush()
        _ = await drain(p.a.node)
        #expect(await p.a.node.callOutcome("c3") == .failed(reason: "not_owner"))
    }

    @Test func aNodeThatDoesNotAdmitTheCallEndsItWithTheDeliveryReason() async throws {
        let hub = try FakeHub()
        let a = try await makePhone(hub, name: "A"), b = try await makePhone(hub, name: "B")
        let bAID = try await b.node.ownCard().aid
        try await a.node.ensureCallPeer(aid: bAID, name: "B")          // B does not know A: closed policy refuses
        try await a.node.call(callID: "c4", to: bAID, capability: "inbox.query/1", args: Array("{}".utf8))
        _ = await drain(b.node)
        _ = await drain(a.node)
        #expect(await a.node.callOutcome("c4") == .failed(reason: "not_accepting"))
    }

    @Test func argumentsMustBeAnObjectWithoutReservedKeys() async throws {
        let p = try await Self.pair()
        await #expect(throws: NodeError.self) { try await p.a.node.call(callID: "c5", to: p.bAID, capability: "inbox.query/1", args: Array("[1]".utf8)) }
        await #expect(throws: NodeError.self) { try await p.a.node.call(callID: "c6", to: p.bAID, capability: "inbox.query/1", args: Array(#"{"$files":[]}"#.utf8)) }
        #expect(await p.a.node.callOutcome("c5") == .unknown)
    }

    @Test func aCallPeerKeepsAnExistingRole() async throws {
        let p = try await NodeExchangeTests.pair()                         // A has B as its owner
        let peer = try await p.a.node.ensureCallPeer(aid: p.bAID, name: "other name")
        #expect(peer.role == .owner && peer.name == "B")
        #expect(!p.a.node.isCallPeer(p.bAID))
    }

    @Test func aCallOnlyPeerIsNoAgentUntilItIsPairedForTasks() async throws {
        let hub = try FakeHub()
        let a = try await makePhone(hub, name: "A"), b = try await makePhone(hub, name: "B")
        let bAID = try await b.node.ownCard().aid
        #expect(!a.node.hasUsablePeer)
        let peer = try await a.node.ensureCallPeer(aid: bAID, name: "ink-mac")
        #expect(peer.role == .allow && a.node.isCallPeer(bAID) && !a.node.hasUsablePeer)
        // Paired for tasks later (an invite of the same computer): the mark goes and the role is the one pairing gives.
        let paired = try await a.node.addPeer(aid: bAID, name: "ink-mac")
        #expect(paired.role == .owner && !a.node.isCallPeer(bAID) && a.node.hasUsablePeer)
        try await a.node.removePeer(aid: bAID)
        try await a.node.ensureCallPeer(aid: bAID, name: "ink-mac")
        try await a.node.removePeer(aid: bAID)
        #expect(!a.node.isCallPeer(bAID))
    }
}
