import Foundation
import Testing
import HiCore
@testable import ANetNode
@testable import ANetHiBridge

final class CountingSink: InboundTaskSink, @unchecked Sendable {
    private let lock = NSLock()
    private var _tasks: [InboundTask] = []
    var tasks: [InboundTask] { lock.withLock { _tasks } }
    func accept(_ task: InboundTask) async throws { lock.withLock { if !_tasks.contains(where: { $0.id == task.id }) { _tasks.append(task) } } }
}

func tmp() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
}

@Suite(.serialized) struct BridgeTests {
    let url = URL(string: "http://127.0.0.1:18088")!

    func phone(_ hub: FakeHub) async throws -> (client: NodeANetClient, control: NodeController) {
        let (c, n) = try await ANetHiBridge.makeNode(nodeDirectory: tmp(), keystore: MemoryKeystore(), transport: hub)
        try await n.configureHub(url, expectedHubAID: nil)
        _ = try await n.ownCard()
        let r = await n.drain(reason: .foreground, deadline: .after(60))
        #expect(r.errors.isEmpty, "\(r.errors)")
        return (c, n)
    }

    @Test func hubUrlPolicyIsEnforced() async throws {
        let hub = try FakeHub()
        let (_, n) = try await ANetHiBridge.makeNode(nodeDirectory: tmp(), keystore: MemoryKeystore(), transport: hub)
        await #expect(throws: NodeContractError.invalidHubURL) { try await n.configureHub(URL(string: "http://example.com")!, expectedHubAID: nil) }
        await #expect(throws: NodeContractError.invalidHubURL) { try await n.configureHub(URL(string: "ftp://127.0.0.1")!, expectedHubAID: nil) }
    }

    @Test func statusReachesReady() async throws {
        let hub = try FakeHub()
        let (_, n) = try await phone(hub)
        let s = await n.status()
        #expect(s.state == .ready && s.aid != nil && s.hubURL == url && s.policy == .closed)
    }

    @Test func notPairedUntilAPeerExists() async throws {
        let hub = try FakeHub()
        let (c, _) = try await phone(hub)
        #expect(c.isPaired == false)
        await #expect(throws: ANetError.notPaired) { try await c.submit(TaskSubmission(taskID: "x", text: "hi")) }
    }

    @Test func pairSubmitAndFinishThroughTheBridge() async throws {
        let hub = try FakeHub()
        let vault = try Vault(directory: tmp())
        let (ac, an) = try await ANetHiBridge.makeNode(nodeDirectory: tmp(), keystore: MemoryKeystore(), vault: vault, transport: hub)
        try await an.configureHub(url, expectedHubAID: nil)
        let (bc, bn) = try await phone(hub)
        _ = bc
        let aCard = try await an.ownCard(), bCard = try await bn.ownCard()
        _ = await an.drain(reason: .foreground, deadline: .after(60))
        let peer = try await an.pair(PairInvite(peerAID: bCard.aid, hubURL: url, name: "Bee"))
        #expect(peer.role == .owner && ac.isPaired)
        #expect(try await ac.agents().map(\.id) == [bCard.aid])
        try await bn.setPolicy(.closed)
        _ = try await bn.pair(PairInvite(peerAID: aCard.aid, hubURL: url, name: "Ay"))     // B trusts A (its first peer is an owner)
        let sink = CountingSink(); await bn.setSink(sink)
        let id = try await ac.submit(TaskSubmission(taskID: "bt1", text: "do it", agent: "Bee"))
        #expect(id == "bt1")
        _ = await bn.drain(reason: .foreground, deadline: .after(60))
        let t = try #require(sink.tasks.first(where: { $0.text == "do it" }))
        #expect(t.fromAID == aCard.aid)
        #expect(await bn.unrespondedInbound().contains(t.id))
        try await bn.respond(to: t.id, .done(text: "done!"))
        var it = ac.events.makeAsyncIterator()
        _ = await an.drain(reason: .foreground, deadline: .after(60))
        var finished: String??
        for _ in 0..<10 { if case .finished(let tid, let mem)? = await it.next(), tid == "bt1" { finished = .some(mem); break } }
        let mem = try #require(finished ?? nil)
        #expect(try vault.get(id: mem)?.contentText == "done!")
    }

    @Test func helloIsNotShownAsInbound() {
        let m = EventMapper(source: AsyncStream { $0.finish() }, vault: nil)
        let item = InboundItem(ix: "i", fromAID: "a", fromName: "n", role: .owner, text: EventMapper.helloText, receivedAt: Date())
        #expect(m.map(.inbound(item)).isEmpty)
        let real = InboundItem(ix: "i", fromAID: "a", fromName: "n", role: .owner, text: "work", receivedAt: Date())
        #expect(m.map(.inbound(real)).count == 1)
    }

    @Test func unverifiedResultIsMarked() {
        let m = EventMapper(source: AsyncStream { $0.finish() }, vault: nil)
        let ev = m.map(.taskFinished(taskID: "t", text: "x", verified: false, detail: "no receipt"))
        #expect(ev.count == 2)
        if case .step(_, let title, .done) = ev[0] { #expect(title == "unverified") } else { Issue.record("no unverified step") }
    }

    @Test func eventsMapToTheContractTypes() {
        let m = EventMapper(source: AsyncStream { $0.finish() }, vault: nil)
        if case .failed("t", "boom")? = m.map(.taskFailed(taskID: "t", reason: "boom")).first {} else { Issue.record("failed") }
        if case .delivery("t", .refused(reason: "denied"))? = m.map(.delivery(taskID: "t", .refused(reason: "denied"))).first {} else { Issue.record("delivery") }
        if case .step("t", "working", .running)? = m.map(.taskStep(taskID: "t", title: "x", waiting: false)).first {} else { Issue.record("step") }
    }

    /// Produced by scripts/anet-invite.sh; the checksum must satisfy the HiCore parser.
    @Test func inviteFromTheScriptParses() throws {
        let uri = "anethi://pair?v=1&aid=bafyreibk4ijajn2djgep243es3kmzkuvadaaimgxi2fwq7snbwoorojc7a&hub=http%3A%2F%2F127.0.0.1%3A18088&n=nodeA&chk=c4uu57l2"
        let inv = try PairInvite.parse(uri)
        #expect(inv.name == "nodeA" && inv.hubURL.port == 18088 && inv.peerAID.hasPrefix("bafyrei"))
    }
}
