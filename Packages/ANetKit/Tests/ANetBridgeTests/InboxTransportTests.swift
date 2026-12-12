import Foundation
import Testing
import HiCore
@testable import ANetNode
@testable import ANetHiBridge

/// The ANet Inbox client over two nodes and the in-process hub: the phone calls, B stands in for the computer's node and serves the
/// Inbox's capabilities from a `FakeInbox`, answering the way the Go daemon does (`testRespondCapability`).
@Suite(.serialized) struct InboxTransportTests {
    let url = URL(string: "http://127.0.0.1:18088")!

    func node(_ hub: FakeHub) async throws -> NodeController {
        let (_, n) = try await ANetHiBridge.makeNode(nodeDirectory: tmp(), keystore: MemoryKeystore(), transport: hub)
        try await n.configureHub(url, expectedHubAID: nil)
        _ = try await n.ownCard()
        _ = await n.drain(reason: .foreground, deadline: .after(60))
        return n
    }

    /// Serves every capability call B receives from `inbox`, until cancelled.
    func serve(_ b: NodeController, _ inbox: FakeInbox) async -> Task<Void, Never> {
        let sink = CountingSink()
        await b.setSink(sink)
        let aid = inbox.aid
        return Task {
            var served = Set<String>()
            while !Task.isCancelled {
                _ = await b.drain(reason: .foreground, deadline: .after(10))
                for t in sink.tasks where !served.contains(t.id) {
                    served.insert(t.id)
                    guard let call = await b.node.testCapabilityCall(ix: t.id) else { continue }
                    do {
                        let out = try await inbox.call(aid, capability: call.capability, args: Data(call.args.utf8), deadline: .distantFuture, background: false)
                        try? await b.node.testRespondCapability(ix: t.id, observed: String(decoding: out, as: UTF8.self))
                    } catch let InboxCallError.refused(r) {
                        try? await b.node.testRespondCapability(ix: t.id, observed: "", failReason: r)
                    } catch {}
                    await b.node.testFlush()
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    @Test func pairSyncAndAnswerThroughTheNodes() async throws {
        let hub = try FakeHub()
        let a = try await node(hub), b = try await node(hub)
        let aAID = try await a.ownCard().aid, bAID = try await b.ownCard().aid
        // The Inbox's node admits the phone's calls (in production its pairing capability is open to any caller during the window).
        try await b.node.addPeer(aid: aAID, name: "iPhone", role: .allow, hello: false)
        let inbox = FakeInbox(aid: bAID, name: "ink-mac", phoneAID: aAID)
        let server = await serve(b, inbox)
        defer { server.cancel() }

        let client = InboxANetClient(store: try InboxVault(vault: try Vault(directory: tmp())), transport: NodeInboxTransport(node: a.node, pause: .milliseconds(30)))
        let peer = try await client.pair(await inbox.pairText)
        #expect(peer.aid == bAID && peer.info?.contract == "1.2")
        #expect(await inbox.phonePaired)
        // The Inbox is in the phone's book only to be called: not an agent, not in the app's peer list.
        let listed = await a.peers()
        #expect(a.node.isCallPeer(bAID) && !a.node.hasUsablePeer && listed.isEmpty)

        let t = await inbox.startTask(title: "Release")
        let ask = await inbox.ask(t, text: "Run npm test", ask: InboxAsk(type: "approval", risk: 1, expires: Int64(Date().timeIntervalSince1970) + 600,
                                                                          options: ["Allow once", "Deny"], deny: 1))
        let rep = await client.sync(deadline: Date().addingTimeInterval(60), background: false)
        #expect(rep.errors.isEmpty && rep.applied == 3, "\(rep)")
        let ref = InboxRefs.request(InboxIDs.key(bAID), ask, approval: true)
        #expect(await client.answer(ref, .allow(scope: "once", until: nil), surface: .app) == .accepted)
        #expect(await inbox.answers.last == InboxAnswer(choice: 0, scope: "once", via: "app"))
        // Every call was forgotten once read: the node keeps no Inbox content.
        let left = try a.node.store.db.query("SELECT COUNT(*) FROM interaction WHERE kind=?", [.text(CapabilityCall.kind)]).first?.int(0)
        #expect(left == 0)
    }

    @Test func aRefusalOfTheInboxReachesTheClient() async throws {
        let hub = try FakeHub()
        let a = try await node(hub), b = try await node(hub)
        let aAID = try await a.ownCard().aid, bAID = try await b.ownCard().aid
        try await b.node.addPeer(aid: aAID, name: "iPhone", role: .allow, hello: false)
        let inbox = FakeInbox(aid: bAID, name: "ink-mac", phoneAID: aAID)
        let server = await serve(b, inbox)
        defer { server.cancel() }
        let client = InboxANetClient(store: try InboxVault(vault: try Vault(directory: tmp())), transport: NodeInboxTransport(node: a.node, pause: .milliseconds(30)))
        var text = await inbox.pairText
        text.code = "ZZZZZZZZZZ"
        await #expect(throws: InboxANetClient.PairError.refused("bad_proof")) { try await client.pair(text) }
        #expect(!client.isPaired)
    }
}
