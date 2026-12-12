import Foundation
@testable import ANetNode
@testable import ANetWire

/// Phase `push-v4` (connectivity v2 phase K1) against a hub 0.4.0 built from ANetHub main and run locally with open admission: two
/// phones in one process; the receiver gets mail only on the push channel (no poll, no HTTP ack), the sender learns the delivery
/// from the watch channel (no `/relay/status`); a `sub` naming an authority the hub does not serve is refused (SR-1 binding); with
/// no working push URL the receiver falls back to the wire-4 long poll.
enum PushInterop {
    static func until(_ timeout: TimeInterval, _ cond: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if await cond() { return true }; try? await Task.sleep(nanoseconds: 100_000_000) }
        return await cond()
    }

    static func run() async throws {
        let run = Env.get("ANET_RUN") ?? "k1"
        let a = try await InteropPhone.open(name: "\(run)-a"), b = try await InteropPhone.open(name: "\(run)-b")
        for p in [a, b] {
            try await p.configure()
            _ = try await p.node.ownCard()
            let ok = await p.pump(60) { await p.node.status().state == .ready }
            let st = await p.node.status().state
            try check(ok, "join: \(st)")
        }
        let aAID = try await a.node.ownCard().aid, bAID = try await b.node.ownCard().aid
        out("a_aid", aAID); out("b_aid", bAID)
        _ = try? await a.node.addPeer(aid: bAID, name: "B", role: .owner, hello: false)
        _ = try? await b.node.addPeer(aid: aAID, name: "A", role: .owner, hello: false)
        let host = Env.hubURL?.host ?? "127.0.0.1"
        let dialer = URLSessionWebSocketDialer(allowedHosts: [host, "localhost"])
        var timing = PushTiming(); timing.backoff = [0.2, 0.5, 1]; timing.longPollWaitMS = 5_000; timing.ladderRetry = 120

        // 1. push: sub_ok from the real hub (signature over the push preimage, pinned AID, authority, RC1 time)
        let push = PushClient(node: b.node, dialer: dialer, timing: timing)
        await push.start()
        let live = await until(15) { await push.state == .live }
        let pstate = await push.state
        try check(live, "push did not reach sub_ok: \(pstate)")
        say("push live at \(await b.node.pushURLs().map(\.absoluteString))")
        let watch = WatchClient(node: a.node, dialer: dialer)
        await watch.start()

        let bStart = b.transport.paths.count, aStart = a.transport.paths.count
        _ = try await a.node.submit(taskID: "k1-push", to: bAID, text: "delivered by push")
        await watch.refresh()
        let arrived = await until(20) { b.sink.accepted.count >= 1 }
        try check(arrived, "the task did not arrive by push")
        let bPaths = Array(b.transport.paths.dropFirst(bStart))
        try check(!bPaths.contains { $0.hasSuffix("/relay/poll") || $0.hasSuffix("/relay/ack") }, "the receiver used HTTP: \(bPaths)")
        // 2. watch: the dack the receiver acked on the push channel reaches the sender as a status frame
        let delivered = await until(20) { a.events.has { if case .delivery("k1-push", .delivered) = $0 { true } else { false } } }
        let aPaths = Array(a.transport.paths.dropFirst(aStart))
        try check(delivered, "no delivered event; sender paths \(aPaths)")
        try check(!aPaths.contains { $0.hasSuffix("/relay/status") }, "the sender asked /relay/status: \(aPaths)")
        let settled = await watch.settledByWatch
        try check(settled >= 1, "not settled by the watch")
        await watch.stop()
        await push.stop()
        // the push ack removed the row at the hub: a signed poll finds nothing
        let page = try await b.node.pollPage(after: 0, limit: 10, deadline: Date().addingTimeInterval(20))
        try check(page.msgs.isEmpty, "rows left at the hub: \(page.msgs.map(\.id))")
        out("push", "ok")

        // 3. authority binding: dialling the hub under a name it does not serve gets sub_err bad_authority, never sub_ok
        try b.node.store.kvSet("push_urls", "ws://localhost:\(Env.hubURL?.port ?? 80)/v4/push")
        let wrong = PushClient(node: b.node, dialer: dialer, timing: timing)
        await wrong.start()
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        let wrongState = await wrong.state, wrongSubs = await wrong.subscriptions, refusal = await wrong.lastRefusal
        await wrong.stop()
        try check(wrongSubs == 0 && wrongState != .live, "a sub for another authority was accepted (\(wrongState))")
        try check(refusal == "bad_authority", "refusal \(refusal ?? "none")")
        out("authority_refused", "ok")

        // 4. no working push URL (404 at upgrade): two failures, then the wire-4 long poll with wait_ms
        try b.node.store.kvSet("push_urls", "ws://\(host):\(Env.hubURL?.port ?? 80)/v4/push-missing")
        let lp = PushClient(node: b.node, dialer: dialer, timing: timing)
        await lp.start()
        let fell = await until(10) { await lp.state == .longPoll }
        let lstate = await lp.state
        try check(fell, "no long-poll fallback: \(lstate)")
        _ = try await a.node.submit(taskID: "k1-lp", to: bAID, text: "delivered by long poll")
        let lpDelivered = await until(30) { b.sink.accepted.count >= 2 }
        try check(lpDelivered, "the long poll did not deliver")
        await lp.stop()
        try b.node.store.kvDelete("push_urls")
        out("long_poll", "ok")
        out("counters_b", "\(await b.node.counters())")
    }
}
