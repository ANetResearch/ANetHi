import Foundation
import Testing
@testable import HiCore

// WP0 acceptance 8.1 item 1: PairInvite round trip, HubURLPolicy table, fakes smoke, hooks.

private let aidA = "b" + String(repeating: "a", count: 58)
private let aidH = "b" + String(repeating: "h", count: 58)

@Suite struct PairInviteTests {
    @Test func uriRoundTrip() throws {
        let inv = PairInvite(peerAID: aidA, hubURL: URL(string: "https://hub.example.org")!, hubAID: aidH, name: "Studio Mac & more")
        let back = try PairInvite.parse(inv.uri)
        #expect(back == inv)
        #expect(inv.uri.hasPrefix("anethi://pair?v=1&aid=\(aidA)&hub=https%3A%2F%2Fhub.example.org&hubaid=\(aidH)&n=Studio%20Mac%20%26%20more&chk="))
    }

    @Test func uriWithoutOptionalFields() throws {
        let inv = PairInvite(peerAID: aidA, hubURL: URL(string: "https://hub.example.org:8443")!)
        #expect(try PairInvite.parse(inv.uri) == inv)
    }

    @Test func bareAIDNeedsAHub() throws {
        #expect(throws: NodeContractError.missingHub) { try PairInvite.parse(aidA) }
        let hub = URL(string: "https://hub.example.org")!
        let inv = try PairInvite.parse("  " + aidA + "\n", hub: hub, hubAID: aidH)
        #expect(inv == PairInvite(peerAID: aidA, hubURL: hub, hubAID: aidH))
        #expect(throws: NodeContractError.invalidAID) { try PairInvite.parse(aidA, hub: hub, hubAID: "short") }
    }

    @Test func badChecksumIsRejected() throws {
        let uri = PairInvite(peerAID: aidA, hubURL: URL(string: "https://hub.example.org")!).uri
        let tampered = String(uri.dropLast()) + (uri.hasSuffix("a") ? "b" : "a")
        #expect(throws: NodeContractError.badChecksum) { try PairInvite.parse(tampered) }
        #expect(throws: NodeContractError.badChecksum) { try PairInvite.parse(uri.replacingOccurrences(of: aidA, with: "b" + String(repeating: "c", count: 58))) }
        #expect(throws: NodeContractError.badChecksum) { try PairInvite.parse("anethi://pair?v=1&aid=\(aidA)&hub=https%3A%2F%2Fh.org&chk=bad") }
    }

    @Test func malformedInvitesAreRejected() {
        for bad in ["", "hello", "anethi://peer?v=1", "anethi://pair?v=2&aid=x&chk=aaaaaaaa", "https://example.org/pair?v=1", "anethi://pair?v=1&v=1", aidA + "x"] {
            #expect(throws: (any Error).self) { try PairInvite.parse(bad) }
        }
    }

    @Test func cleartextHubInInviteIsRefusedWithoutDebugAllowance() throws {
        // The invite codec validates with the build default; this checks the pure policy in both modes.
        let u = URL(string: "http://192.168.1.5:18088")!
        #expect(throws: NodeContractError.invalidHubURL) { try HubURLPolicy.validate(u, allowLocalCleartext: false) }
        #expect(try HubURLPolicy.validate(u, allowLocalCleartext: true) == u)
    }

    @Test func ownCardCommands() throws {
        let c = OwnCard(aid: aidA, hubURL: URL(string: "https://hub.example.org")!, hubAID: aidH, name: "Phone")
        #expect(c.trustCommand == "anet peers trust \(aidA)")
        #expect(c.admitCommand == "anet-hub admit \(aidA)")
        #expect(c.uri.hasPrefix("anethi://peer?v=1&aid=\(aidA)&hub="))
    }
}

@Suite struct HubURLPolicyTests {
    private func ok(_ s: String, cleartext: Bool) -> Bool { (try? HubURLPolicy.validate(s, allowLocalCleartext: cleartext)) != nil }

    @Test func table() {
        // (url, accepted in Release, accepted in DEBUG)
        let rows: [(String, Bool, Bool)] = [
            ("https://hub.example.org", true, true),
            ("https://hub.example.org:8443/", true, true),
            ("https://127.0.0.1:8443", true, true),
            ("http://hub.example.org", false, false),
            ("http://127.0.0.1:18088", false, true),
            ("http://localhost:18088", false, true),
            ("http://[::1]:18088", false, true),
            ("http://10.1.2.3", false, true),
            ("http://172.16.0.1", false, true),
            ("http://172.31.255.255", false, true),
            ("http://172.32.0.1", false, false),
            ("http://192.168.0.9:80", false, true),
            ("http://192.169.0.9", false, false),
            ("http://8.8.8.8", false, false),
            ("http://studio.local:18088", false, true),
            ("ftp://hub.example.org", false, false),
            ("ws://127.0.0.1", false, false),
            ("https://user:pw@hub.example.org", false, false),
            ("https://", false, false),
            ("https://bad_host.example.org", false, false),
            ("https://-x.example.org", false, false),
            ("not a url", false, false),
            ("", false, false),
            ("https://hub.example.org:99999", false, false),
        ]
        for (u, release, debug) in rows {
            #expect(ok(u, cleartext: false) == release, "release \(u)")
            #expect(ok(u, cleartext: true) == debug, "debug \(u)")
        }
    }

    @Test func normalisesToOrigin() throws {
        let u = try HubURLPolicy.validate("HTTPS://Hub.Example.org:8443/a/b?x=1#f", allowLocalCleartext: false)
        #expect(u.absoluteString == "https://hub.example.org:8443")
    }
}

@Suite struct NodeFakesTests {
    final class Sink: InboundTaskSink, @unchecked Sendable {
        private let lock = NSLock(); private var _got: [InboundTask] = []; var fail = false
        var got: [InboundTask] { lock.withLock { _got } }
        func accept(_ task: InboundTask) async throws {
            if fail { throw ANetError.unavailable }
            lock.withLock { if !_got.contains(where: { $0.id == task.id }) { _got.append(task) } }
        }
    }

    @Test func fakeNodeDrainsInboundIntoSink() async throws {
        let node = FakeNodeControl()
        let sink = Sink()
        await node.setSink(sink)
        node.enqueueInbound(InboundTask(id: "ix1", fromAID: aidA, fromName: "Mac", role: .owner, text: "hi"))
        var r = await node.drain(reason: .refresh, deadline: .after(5))
        #expect(r.tasksReceived == 1 && r.acked == 1)
        #expect(sink.got.map(\.id) == ["ix1"])
        #expect(await node.unrespondedInbound() == ["ix1"])
        try await node.respond(to: "ix1", .done(text: "ok"))
        try await node.respond(to: "ix1", .done(text: "again"))
        #expect(node.responded.count == 1)
        #expect(await node.unrespondedInbound().isEmpty)
        sink.fail = true
        node.enqueueInbound(InboundTask(id: "ix2", fromAID: aidA, fromName: "Mac", role: .owner, text: "x"))
        r = await node.drain(reason: .manual, deadline: .none)
        #expect(r.acked == 0 && !r.finishedCleanly)
        sink.fail = false
        r = await node.drain(reason: .manual, deadline: .none)
        #expect(r.tasksReceived == 1)
    }

    @Test func fakeNodePairingAndPolicy() async throws {
        let node = FakeNodeControl()
        let inv = PairInvite(peerAID: aidA, hubURL: URL(string: "https://hub.example.org")!, name: "Mac")
        #expect(try await node.pair(inv).role == .owner)
        let second = PairInvite(peerAID: "b" + String(repeating: "c", count: 58), hubURL: inv.hubURL)
        #expect(try await node.pair(second).role == .trust)
        try await node.setPolicy(.approve)
        #expect(await node.status().policy == .approve)
        try await node.removePeer(aid: aidA)
        #expect(await node.peers().count == 1)
        await #expect(throws: NodeContractError.invalidHubURL) { try await node.configureHub(URL(string: "http://hub.example.org")!, expectedHubAID: nil) }
    }

    @Test func fakeEngineEventOrderAndIdempotency() async throws {
        let e = FakeHarnessEngine()
        let input = HarnessInput(requestID: "ix:1", origin: .peer(aid: aidA, role: .owner), text: "do", trustCap: 1, tainted: false)
        let a = try await e.submit(input)
        let b = try await e.submit(input)
        #expect(a == b)
        #expect(e.submitted.count == 1)
        var seen: [String] = []
        for await ev in e.events {
            switch ev {
            case .runStarted: seen.append("start")
            case .progress: seen.append("progress")
            case .runEnded(_, let rid, let o): seen.append("end"); #expect(rid == "ix:1"); #expect(o == .done(text: "ok"))
            default: break
            }
            if seen.count == 3 { break }
        }
        #expect(seen == ["start", "progress", "end"])
        #expect(await e.outcome(for: "ix:1") == .done(text: "ok"))
        #expect(await e.outcome(for: "nope") == nil)
        await e.quiesce()
        #expect(e.calls.last == "quiesce")
    }

    @Test func pollScheduleFollowsD3() {
        #expect(PollSchedule.interval(active: true) == 2)
        #expect(PollSchedule.interval(active: false) == 20)
        #expect([1, 2, 3, 9].map { PollSchedule.interval(active: true, consecutiveErrors: $0) } == [5, 30, 120, 120])
    }

    @Test func taskRecordPrefixes() {
        #expect(TaskRecord(id: "in_ix1", title: "t").isInbound)
        #expect(TaskRecord(id: "hrun_ab", title: "t").isHarnessInternal)
        #expect(!TaskRecord(id: "task_1", title: "t").isInbound && !TaskRecord(id: "task_1", title: "t").isHarnessInternal)
    }
}

@Suite @MainActor struct ApprovalHooksTests {
    final class Obs: ApprovalDecisionObserver, @unchecked Sendable {
        private let lock = NSLock(); private var _log: [String] = []
        var log: [String] { lock.withLock { _log } }
        func approvalDecided(id: String, allow: Bool, scope: ApprovalRecord.Scope) async { lock.withLock { _log.append("\(id):\(allow):\(scope.rawValue)") } }
    }

    @Test func observerSeesAllowAndDeny() async throws {
        let (hub, v) = try mkHub(SpyClient())
        _ = try seedTask(v)
        _ = try seedApproval(v, id: "appr_1"); _ = try seedApproval(v, id: "appr_2")
        let o = Obs(); hub.setApprovalObserver(o)
        await hub.decide("appr_1", .allow, scope: .once)
        await hub.decide("appr_2", .deny, scope: .once)
        #expect(o.log == ["appr_1:true:once", "appr_2:false:once"])
    }

    @Test func inboundRegistrationIsIdempotentAndCompletes() async throws {
        let (hub, _) = try mkHub(SpyClient())
        let t = InboundTask(id: "ix9", fromAID: aidA, fromName: "Mac", role: .owner, text: String(repeating: "x", count: 200))
        await hub.registerInbound(t, agentName: "Mac")
        await hub.registerInbound(t, agentName: "Mac")
        let rec = try #require(hub.task("in_ix9"))
        #expect(rec.state == .running && rec.agent == "Mac" && rec.title.count == 80 && rec.isInbound)
        hub.completeInbound(ix: "ix9", .done(text: "ok"))
        #expect(hub.task("in_ix9")?.state == .done)
    }

    @Test func inboundAndDeliveryEventsAreHandled() async throws {
        let spy = SpyClient()
        let (hub, v) = try mkHub(spy)
        _ = try seedTask(v, id: "task_o", state: .sent)
        hub.start()
        spy.cont.yield(.inbound(InboundTask(id: "ix1", fromAID: aidA, fromName: "Mac", role: .owner, text: "hi")))
        spy.cont.yield(.delivery(taskID: "task_o", .handedToHub))
        spy.cont.yield(.delivery(taskID: "task_o", .refused(reason: "not_accepting")))
        #expect(await waitUntil { hub.task("in_ix1") != nil && (hub.task("task_o")?.steps.count ?? 0) == 2 })
        #expect(hub.task("task_o")?.state == .sent)
        #expect(hub.task("task_o")?.steps.last?.state == .failed)
        hub.stop()
    }
}
