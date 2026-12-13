import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire
@testable import ANetHiBridge

/// The foreground channels (connectivity v2 7.3 phase K1): one push client per mailbox hub, and the order of `open` and `close`
/// when the app returns to the foreground before the close of the last stay ran.
@Suite(.serialized) struct ForegroundChannelTests {
    static var fast: PushTiming {
        var t = PushTiming()
        t.hello = 2; t.pingAfter = 5; t.pingTimeout = 2; t.tick = 0.02; t.ackDelay = 0.05; t.backoff = [0.05, 0.1, 0.2]; t.jitter = 0
        t.ladderRetry = 30; t.longPollWaitMS = 100; t.notJoinedRecheck = 0.1
        return t
    }

    static func until(_ timeout: TimeInterval = 5, _ cond: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if await cond() { return true }; try? await Task.sleep(nanoseconds: 20_000_000) }
        return await cond()
    }

    static func node(_ transport: HubTransport, hub: URL, keys: [[UInt8]] = []) async throws -> ANetNode {
        let n = try await ANetNode(config: NodeConfig(directory: tmp(), keystore: MemoryKeystore(), transport: transport, federationKeys: keys))
        try await n.configureHub(hub, expectedHubAID: nil)
        _ = try await n.ownCard()
        let r = await n.drain(reason: .foreground, deadline: Date().addingTimeInterval(60))
        #expect(r.errors.isEmpty, "\(r.errors)")
        return n
    }

    @Test func aQuickReturnToTheForegroundKeepsPushOn() async throws {
        let hub = try FakeHub()
        let push = await FakePushHub(hub: hub)
        let node = try await Self.node(hub, hub: URL(string: "http://127.0.0.1:18088")!)
        let ch = NodeForegroundChannel(node: node, dialer: push, timing: Self.fast)
        await ch.open()
        #expect(await Self.until { ch.isLive && node.pushGate.live })
        // leaving: the node stops trusting the channel at once; the close itself is queued
        ch.markClosing()
        #expect(!ch.isLive && !node.pushGate.live)
        // back before the queued close ran: the late close must not stop push for this stay
        await ch.open()
        await ch.close()
        #expect(await Self.until { ch.isLive && node.pushGate.live })
        #expect(await push.openPush == 1)
        // a real close (no open after it) stops everything
        ch.markClosing()
        await ch.close()
        #expect(await Self.until { await push.openPush == 0 })
        #expect(!node.pushGate.live)
    }

    @Test func eachStandbyHubGetsItsOwnPushChannel() async throws {
        let fedSeed = sha256(Array("k1 bridge federation key".utf8))
        let h1 = try FakeHub(name: "h1"), h2 = try FakeHub(name: "h2")
        let p1 = await FakePushHub(hub: h1, authority: "h1.test"), p2 = await FakePushHub(hub: h2, authority: "h2.test")
        let net = FakeNet(hubs: ["h1.test": h1, "h2.test": h2], push: ["h1.test": p1, "h2.test": p2])
        try await FakeHub.federate([(h1, "https://h1.test", "r1"), (h2, "https://h2.test", "r2")], fedSeed: fedSeed, now: SystemNodeClock().nowMS())
        let node = try await Self.node(net, hub: URL(string: "https://h1.test")!, keys: [try Ed25519.publicKey(seed: fedSeed)])
        #expect(await node.standbyHubs() == [h2.hubAID])
        let ch = NodeForegroundChannel(node: node, dialer: net, timing: Self.fast)
        await ch.open()
        #expect(await Self.until { ch.standbyChannels == [h2.hubAID] })
        #expect(await Self.until { let a = await p1.acceptedSubs, b = await p2.acceptedSubs; return a == 1 && b == 1 })
        #expect(await Self.until { node.pushGate.live && node.pushGate.live(h2.hubAID) })
        // the standby is left: its channel goes at the next refresh
        try await node.setStandbyMode(.none)
        _ = await node.drain(reason: .foreground, deadline: Date().addingTimeInterval(60))
        #expect(await Self.until { ch.standbyChannels.isEmpty })
        #expect(!node.pushGate.live(h2.hubAID) && node.pushGate.live)
        ch.markClosing()
        await ch.close()
    }
}
