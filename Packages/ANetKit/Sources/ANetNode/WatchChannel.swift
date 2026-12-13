import Foundation
import ANetWire

// The watch channel, node side (connectivity v2 section 3.2): delivery status for this node's own sends while in the foreground.
// Anonymous (no identity on the connection), one outbox row per connection (its versions, at most 64), at most 15 minutes. A `done`
// item's dack is verified under that version's ack key before anything changes, then `got` tells the hub the dack arrived. A watch
// that ends with an item still open asks `POST /relay/status` once within 60 s; a 4503 close (hub overloaded or shutting down) or a
// failed upgrade falls back to `/relay/status` at once.

struct WatchItem: Sendable { var rid: [UInt8]; var handle: [UInt8]; var ackKey: [UInt8]; var viaHub: String? }

extension ANetNode {
    /// Sent rows waiting for their dack, oldest first.
    func watchCandidates(limit: Int) -> [Int64] {
        ((try? store.db.query("SELECT DISTINCT o.id FROM outbox o JOIN outbox_ver v ON v.outbox_id=o.id WHERE o.state='sent' AND v.rid IS NOT NULL ORDER BY o.id LIMIT ?",
                              [.int(Int64(limit))])) ?? []).map { $0.int(0) }
    }

    /// The versions of one sent row that carry a rid (newest 64).
    func watchItems(_ outboxID: Int64) -> [WatchItem] {
        let rows = (try? store.db.query("SELECT v.rid, v.ack_key, v.via_hub FROM outbox_ver v JOIN outbox o ON o.id=v.outbox_id WHERE v.outbox_id=? AND o.state='sent' AND v.rid IS NOT NULL ORDER BY v.id DESC LIMIT 64",
                                        [.int(outboxID)])) ?? []
        return rows.compactMap { r in
            guard r.blob(0).count == 16, let key = AckKey(r.blob(1)) else { return nil }
            return WatchItem(rid: r.blob(0), handle: key.handle, ackKey: r.blob(1), viaHub: r.optText(2))
        }
    }

    func outboxSettled(_ outboxID: Int64) -> Bool {
        ((try? store.db.query("SELECT state FROM outbox WHERE id=?", [.int(outboxID)]))?.first?.text(0)).map { $0 != "sent" } ?? true
    }

    /// A `done` item of a watch: settles the row only when the dack verifies under the version's ack key.
    func watchDone(outboxID: Int64, ackKey: [UInt8], dack: [UInt8]) -> Bool {
        let ok = (try? applyDack(outboxID: outboxID, ackKey: ackKey, dack: dack)) ?? false
        if ok { publish() }
        return ok
    }

    /// The `/relay/status` fallback of a watch.
    func watchStatusFallback() async {
        var rep = DrainSummary()
        await checkDeliveries(deadline: Date().addingTimeInterval(20), report: &rep)
        publish()
    }

    /// Watch URLs: the push URLs with the path `/v4/watch`.
    func watchURLs() -> [URL] {
        pushURLs().compactMap { u in
            guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return nil }
            c.percentEncodedPath = WatchNodeFrame.path
            return c.url
        }
    }
}

public struct WatchTiming: Sendable {
    public var upgradeTimeout: TimeInterval = 15
    public var hello: TimeInterval = 10
    public var lifetime: TimeInterval = 15 * 60
    public var statusAfterOpenClose: ClosedRange<TimeInterval> = 5...60
    public var maxWatches = 8
    public init() {}
}

/// Watches the node's sent rows while the app is in the foreground.
public actor WatchClient {
    public static let maxFrame = 64 << 10
    let node: ANetNode
    let dialer: WebSocketDialer
    let timing: WatchTiming
    private var running: [Int64: Task<Void, Never>] = [:]
    private var openConns: [Int64: any WebSocketConnection] = [:]
    private var stopped = true
    /// Rows settled through a watch (tests and diagnostics).
    public private(set) var settledByWatch = 0
    public private(set) var fallbacks = 0

    public init(node: ANetNode, dialer: WebSocketDialer, timing: WatchTiming = WatchTiming()) { self.node = node; self.dialer = dialer; self.timing = timing }

    public func start() { stopped = false }

    public func stop() {
        stopped = true
        for t in running.values { t.cancel() }
        for c in openConns.values { c.close(code: 1000) }          // ends a pending receive at once
        running = [:]; openConns = [:]
    }

    /// Opens a watch for every sent row not watched yet (at most `maxWatches` at a time).
    public func refresh() async {
        guard !stopped else { return }
        let free = timing.maxWatches - running.count
        guard free > 0 else { return }
        for id in await node.watchCandidates(limit: timing.maxWatches * 2) where running[id] == nil {
            if running.count >= timing.maxWatches { break }
            running[id] = Task { [weak self] in await self?.watch(id); await self?.finished(id) }
        }
    }

    public var active: Int { running.count }

    private func finished(_ id: Int64) { running[id] = nil }

    enum Outcome { case settled, open, fallbackNow }

    private func watch(_ id: Int64) async {
        let items = await node.watchItems(id)
        guard !items.isEmpty else { return }
        // one connection per hub asked (`via_hub` is per connection): the versions sent through the home hub's own mailbox first
        let groups = Dictionary(grouping: items, by: { $0.viaHub ?? "" })
        var outcome = Outcome.settled
        for (via, group) in groups.sorted(by: { $0.key < $1.key }) {
            if Task.isCancelled { return }
            if await node.outboxSettled(id) { return }
            let o = await watchOnce(id, Array(group.prefix(64)), viaHub: via.isEmpty ? nil : via)
            if case .settled = o { return }
            if case .fallbackNow = o { outcome = .fallbackNow } else if case .settled = outcome { outcome = .open }
        }
        if Task.isCancelled { return }
        switch outcome {
        case .settled: return
        case .fallbackNow: break
        case .open:
            try? await Task.sleep(nanoseconds: UInt64(Double.random(in: timing.statusAfterOpenClose) * 1e9))
            if Task.isCancelled { return }
        }
        if await node.outboxSettled(id) { return }
        fallbacks += 1
        await node.watchStatusFallback()
    }

    private func watchOnce(_ id: Int64, _ items: [WatchItem], viaHub: String?) async -> Outcome {
        guard let pinned = await node.pushTarget()?.hubAID else { return .fallbackNow }
        let headers = ["X-ANet-Wire": String(Limits.wireVersion), "User-Agent": PushClient.userAgent]
        var conn: (any WebSocketConnection)?
        for url in await node.watchURLs() {
            if let c = try? await dialer.connect(url: url, subprotocol: WatchNodeFrame.subprotocol, headers: headers, maxMessageBytes: Self.maxFrame, timeout: timing.upgradeTimeout) { conn = c; break }
        }
        guard let c = conn else { return .fallbackNow }
        if stopped { c.close(code: 1000); return .open }
        openConns[id] = c
        defer { c.close(code: 1000); openConns[id] = nil }
        let byRid = Dictionary(items.map { (B64URL.encode($0.rid), $0) }, uniquingKeysWith: { a, _ in a })
        var open = Set(byRid.keys)
        let deadline = Date().addingTimeInterval(timing.lifetime)
        let helloBy = Date().addingTimeInterval(timing.hello)
        var helloSeen = false
        // the receive loop ends at the lifetime: a timer closes the connection, which ends `receive`
        let life = timing.lifetime
        let timer = Task { try? await Task.sleep(nanoseconds: UInt64(life * 1e9)); if !Task.isCancelled { c.close(code: 1000) } }
        let helloTimer = Task { [hello = timing.hello] in try? await Task.sleep(nanoseconds: UInt64(hello * 1e9)); if !Task.isCancelled { c.close(code: 1000) } }
        defer { timer.cancel(); helloTimer.cancel() }
        while !Task.isCancelled {
            let m: WSMessage
            do { m = try await c.receive() }
            catch let WSError.closed(code) where code == 4503 { return .fallbackNow }
            catch { break }
            guard case .text(let b) = m, let f = try? WatchHubFrame.decode(b) else { c.close(code: 4400); return .fallbackNow }
            switch f {
            case .hello(let hub):
                guard !helloSeen, Date() <= helloBy, hub == pinned else { c.close(code: 4400); return .fallbackNow }
                helloSeen = true; helloTimer.cancel()
                let frame = WatchNodeFrame.watch(items: items.map { ($0.rid, $0.handle) }, viaHub: viaHub)
                guard (try? await c.send(frame)) != nil else { return .fallbackNow }
            case .status(let st):
                guard helloSeen else { c.close(code: 4400); return .fallbackNow }
                var got: [[UInt8]] = []
                for it in st {
                    let k = B64URL.encode(it.rid)
                    guard let w = byRid[k], open.contains(k) else { continue }
                    switch it.state {
                    case "done":
                        if let d = it.dack, await node.watchDone(outboxID: id, ackKey: w.ackKey, dack: d) { open.remove(k); got.append(it.rid) }
                    case "unknown": open.remove(k)              // the hub has no record of this rid: nothing will come
                    default: break
                    }
                }
                if !got.isEmpty { _ = try? await c.send(WatchNodeFrame.got(rids: got)) }
                if await node.outboxSettled(id) { settledByWatch += 1; return .settled }
                if open.isEmpty { return .open }
            case .err:
                return .fallbackNow
            }
            if Date() > deadline { break }
        }
        return await node.outboxSettled(id) ? .settled : .open
    }
}
