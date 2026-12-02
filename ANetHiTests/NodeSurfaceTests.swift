import Foundation
import Testing
import HiCore
@testable import ANetHi

// WP-C C2/C3: the node surfaces' logic (no SwiftUI): AID grouping, state sentences, paired meaning, trust of inbound peers,
// the pairing flow through NodeModel against FakeNodeControl.

private let ownerAID = DebugHarnessParts.ownerAID

@Suite struct NodeSurfaceTests {
    @Test func aidIsGroupedByFive() {
        let g = NodeFormat.grouped(ownerAID)
        #expect(g.count == 12)
        #expect(g.dropLast().allSatisfy { $0.count == 5 })
        #expect(g.last?.count == 4)
        #expect(g.joined() == ownerAID)
    }

    @MainActor @Test func stateSentencesCoverEveryState() {
        let states: [NodeState] = [.notSetUp, .joining(.register), .awaitingAdmission, .ready, .offline(since: Date()), .clockSkew(seconds: 600), .failed(code: "x")]
        for s in states { #expect(!NodeModel.sentence(for: s).isEmpty) }
        #expect(NodeModel.sentence(for: .clockSkew(seconds: 600)).contains("10"))
    }

    @Test func inboundTrustFollowsTheRole() {
        let owner = InboundTask(id: "a", fromAID: ownerAID, fromName: "Mac", role: .owner, text: "x")
        let trusted = InboundTask(id: "b", fromAID: ownerAID, fromName: "Other", role: .trust, text: "x")
        let o = InboundTaskRouter.input(for: owner, ownerTrustCap: 1), t = InboundTaskRouter.input(for: trusted, ownerTrustCap: 1)
        #expect(o.trustCap == 1 && !o.tainted)
        #expect(t.trustCap == 0 && t.tainted)
    }

    @MainActor @Test func pairedMeansAcceptedNotMerelyAdded() async {
        let settings = HarnessSettings(defaults: UserDefaults(suiteName: "node.test.\(UUID().uuidString)")!)
        let node = FakeNodeControl(status: NodeStatus(state: .ready), peers: [PeerInfo(aid: ownerAID, name: "Mac", role: .owner, pairing: .awaitingTrust)])
        let client = NodeBackedANetClient(node: node, events: AsyncStream { $0.finish() }, settings: settings)
        #expect(!client.isPaired)
        settings.activeCache = true
        #expect(client.isPaired)
        await #expect(throws: ANetError.self) { _ = try await NodeBackedANetClient(node: node, events: AsyncStream { $0.finish() }, settings: HarnessSettings(defaults: UserDefaults(suiteName: "node.test.\(UUID().uuidString)")!)).submit(TaskSubmission(taskID: "t", text: "x", agent: nil, trust: 0, dueAt: nil, memoryRefs: [])) }
    }

    @MainActor @Test func pairingFlowThroughTheModel() async throws {
        let model = NodeModel(enabled: true)
        let node = FakeNodeControl(status: NodeStatus(state: .notSetUp))
        model.attach(node: node)
        #expect(model.isAvailable && model.owner == nil)
        let invite = PairInvite(peerAID: ownerAID, hubURL: URL(string: "https://hub.example.org")!, hubAID: nil, name: "Office computer")
        let p = try await model.pair(invite)
        #expect(p.role == .owner && p.pairing == .invited)
        #expect(model.owner?.aid == ownerAID)
        let again = try await model.recheck(invite)
        #expect(again.role == .owner)                    // removed and re-added alone: still the owner
        await model.unpair(aid: ownerAID)
        #expect(model.owner == nil)
        model.detach()
        #expect(!model.isAvailable)
    }

    @MainActor @Test func policySwitchReachesTheNode() async {
        let model = NodeModel(enabled: true)
        let node = FakeNodeControl(status: NodeStatus(state: .ready))
        model.attach(node: node)
        await model.setAsksAboutNewSenders(true)
        #expect(model.asksAboutNewSenders)
        await model.setAsksAboutNewSenders(false)
        #expect(!model.asksAboutNewSenders)
        model.detach()
    }
}
