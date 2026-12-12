import Foundation
import ANetWire

// The push channel, node side (connectivity v2 section 3.1; 7.3 phase K1: foreground only, closed on entering the background).
//
// Security rules this file carries (SR-1, 3.1.3):
// - The hub AID is the one pinned at join; the hub never supplies it. A `hello` naming another AID closes the connection with 4400,
//   counts `push-hello-mismatch` and signs nothing on that connection.
// - The `sub` signature covers the hello nonce, the pinned hub AID and the authority of the URL this node dialled, so a relaying hub
//   obtains a signature only for its own authority or AID, which the real hub refuses.
// - The `sub` time comes from the hub's per-signer clock that signed HTTP requests use (RC1): above every time used at this hub.
// - Every frame is decoded strictly (WSFrame); anything else closes the connection (4400, or 1009 above 4 MiB).

/// What the push channel needs of the node, all on the node actor.
extension ANetNode {
    /// The hub and identity the channel subscribes, or nil before the node has joined (nothing is dialled then).
    func pushTarget() -> (aid: String, hubAID: String)? {
        guard isRegistered, let aid = ident.aid, let hubAID else { return nil }
        return (aid, hubAID)
    }

    /// Push URLs in preference order (3.1.2): the kv override `push_urls` (space-separated; tests and a future hub record), else from
    /// the hub URL: `https://h[:p]` gives `wss://h:8443/v4/push` (the hub's own listener) then `wss://h[:p]/v4/push` (through nginx);
    /// `http://h:p` (a local test hub) gives `ws://h:p/v4/push`.
    func pushURLs() -> [URL] {
        if let o = store.kvText("push_urls") { return o.split(separator: " ").compactMap { URL(string: String($0)) } }
        return Self.defaultPushURLs(hubURL: hubURL)
    }

    static func defaultPushURLs(hubURL: URL?) -> [URL] {
        guard let u = hubURL, var c = URLComponents(url: u, resolvingAgainstBaseURL: false), let scheme = c.scheme?.lowercased() else { return [] }
        c.percentEncodedPath = PushSub.path; c.query = nil; c.fragment = nil; c.user = nil; c.password = nil
        switch scheme {
        case "https":
            c.scheme = "wss"
            var direct = c; direct.port = 8443
            return [direct.url, c.url].compactMap { $0 }.reduce(into: [URL]()) { if !$0.contains($1) { $0.append($1) } }
        case "http":
            c.scheme = "ws"
            return [c.url].compactMap { $0 }
        default: return []
        }
    }

    /// The signed `sub` frame for this connection: `ts` above every time used at this hub, the pinned hub AID, the dialled authority.
    func pushSubFrame(nonce: [UInt8], authority: String, after: UInt64) async throws -> [UInt8] {
        guard let hub, let (aid, hubAID) = pushTarget() else { throw NodeError.notReady("not joined") }
        let signer = try ident.currentSigner()
        let ts = UInt64(max(0, await hub.nextSigningTS()))
        guard let pre = PushSub.preimage(aid: aid, pinnedHubAID: hubAID, ts: ts, nonce: nonce, authority: authority) else { throw NodeError.invalid("push authority") }
        let signed = try signer.sign(pre)
        return PushNodeFrame.sub(aid: aid, seq: signed.keyStateSeq, ts: ts, authority: authority, sig: signed.sig, after: after)
    }

    /// Persists and decides envelopes the hub pushed (the same pipeline as a poll: persist, decide, hand off), then returns what the
    /// channel answers: an ack item for every row ready to be acked, and the pushed rows refused for now (`defer`).
    func pushAccept(_ msgs: [PollMsg]) async -> (acks: [PushNodeFrame.AckItem], deferred: [UInt64]) {
        var rep = DrainSummary()
        if !msgs.isEmpty {
            do { try persist(PollPage(msgs: msgs, more: false)) } catch { return ([], []) }
            var seen = Set<Int64>()
            processFetched(seen: &seen, report: &rep, deadline: Date().addingTimeInterval(60), only: Set(msgs.map(\.id)))
        }
        await handoffPending(&rep)
        lastPollAt = Date()
        let handed = (try? store.db.query("SELECT hub_id, ack_handle, dack FROM inbox WHERE state='handed' ORDER BY hub_id LIMIT 1000")) ?? []
        let acks = handed.map { PushNodeFrame.AckItem(id: $0.uint(0), handle: $0.optBlob(1), dack: $0.optBlob(2)) }
        var deferred: [UInt64] = []
        if !msgs.isEmpty {
            let ids = msgs.map { String($0.id) }.joined(separator: ",")
            deferred = ((try? store.db.query("SELECT hub_id FROM inbox WHERE state='fetched' AND hub_id IN (\(ids))")) ?? []).map { $0.uint(0) }
        }
        publish()
        return (acks, deferred)
    }

    /// The hub confirmed an `ack` frame: those rows leave the local inbox, as after `POST /relay/ack`.
    func pushAcked(_ ids: [UInt64]) {
        _ = try? store.db.transaction {
            for id in ids { try store.db.exec("DELETE FROM inbox WHERE hub_id=? AND state='handed'", [.u(id)]) }
        }
    }

    /// A notice from the home hub (`sub_ok`, `notice`): verified and kept as a poll answer's is.
    func pushNotice(_ wire: [UInt8]) { storeNotice(B64URL.encode(wire)) }

    /// Milliseconds since the newest witness notice was observed (nil: none).
    func noticeAge() -> UInt64? { store.kvInt("notice_at").map { now > $0 ? now - $0 : 0 } }

    /// A large envelope announced without `env`: `POST /relay/poll {"after_id": id-1, "limit": 1}` with the 15-minute bound. Only a
    /// row with exactly that id is used; an answer without it means the row is gone (SR-23); a failed request is `failed`.
    func pushFetchLarge(_ id: UInt64) async -> LargeFetch {
        guard id > 0 else { return .gone }
        do {
            let page = try await pollPage(after: Int64(id - 1), limit: 1, deadline: Date().addingTimeInterval(15 * 60 + 5), timeout: 15 * 60)
            if let m = page.msgs.first(where: { $0.id == Int64(id) }) { return .row(m) }
            return .gone
        } catch { return .failed }
    }

    /// One round of the long-poll fallback (3.1.8): wait up to `waitMS` for a row, then decide, hand off and ack as a drain does.
    func pushLongPoll(waitMS: Int) async -> Int {
        var rep = DrainSummary()
        do {
            let page = try await pollPage(after: 0, limit: 100, deadline: Date().addingTimeInterval(Double(waitMS) / 1000 + 20), waitMS: waitMS, timeout: Double(waitMS) / 1000 + 15)
            try persist(page)
            var seen = Set<Int64>()
            processFetched(seen: &seen, report: &rep, deadline: Date().addingTimeInterval(60))
            await handoffPending(&rep)
            try await ackReady(&rep, deadline: Date().addingTimeInterval(20))
            publish()
            return page.msgs.count
        } catch { return -1 }
    }

    func setPushLive(_ v: Bool) { pushGate.set(v) }

    /// `sub_err unauthorized` while `hello.ts` is more than 5 minutes from this clock: a clock error, not a key problem (3.1.3).
    func pushClockSkew(helloTS: UInt64) -> Bool {
        let off = Int64(clamping: helloTS) - Int64(clamping: now)
        guard abs(off) > RelayAuth.maxSkewMillis else { return false }
        store.bump("push-clock-skew")
        setState(.clockSkew(seconds: Int(off / 1000)))
        return true
    }

    func pushHelloMismatch() { store.bump("push-hello-mismatch") }

    /// `sub_err unknown_aid`: the hub no longer holds this registration; the next foreground drain joins again.
    func pushLostRegistration() {
        try? store.kvDelete("registered_hub")
        setState(.joining(.register))
    }

    /// The resume cursor of 3.1.5: every row up to it was acked or deferred.
    func pushCursor() -> UInt64 { store.kvInt("push_after." + (hubAID ?? "")) ?? 0 }
    func setPushCursor(_ c: UInt64) {
        let k = "push_after." + (hubAID ?? "")
        if c > (store.kvInt(k) ?? 0) { try? store.kvSet(k, c) }
    }
}

/// Whether the push channel carries the mailbox. `close()` (leaving the foreground) clears it at once and keeps it clear until the
/// channel starts again, whatever frames still arrive.
public final class PushLiveGate: @unchecked Sendable {
    private let lock = NSLock()
    private var _live = false, closing = false
    public init() {}
    public var live: Bool { lock.withLock { _live } }
    func set(_ v: Bool) { lock.withLock { if v && closing { return }; _live = v } }
    func open() { lock.withLock { closing = false } }
    func close() { lock.withLock { closing = true; _live = false } }
}

/// The outcome of fetching a large envelope announced without `env`.
enum LargeFetch: Sendable { case row(PollMsg), gone, failed }

public enum PushState: Sendable, Equatable { case off, connecting, live, backoff, longPoll }

public enum PushEvent: Sendable, Equatable {
    /// `sub_ok`: the hub delivers this mailbox now.
    case live
    /// The connection ended (the channel reconnects with backoff).
    case down
    /// Envelopes were decided or acked: the app may run its turn.
    case mail(Int)
}

/// The timing rules of 3.1.5-3.1.7 (tests shorten them).
public struct PushTiming: Sendable {
    public var upgradeTimeout: TimeInterval = 15
    public var hello: TimeInterval = 10
    public var pingAfter: TimeInterval = 40
    public var pingTimeout: TimeInterval = 20
    public var tick: TimeInterval = 0.1
    public var ackDelay: TimeInterval = 0.2
    public var ackBatch = 100
    public var redoEvery: TimeInterval = 60
    public var noticeCheckEvery: TimeInterval = 60
    public var noticeMaxAgeMS: UInt64 = 30 * Limits.minuteMS
    public var backoff: [TimeInterval] = [1, 2, 4, 8, 16, 32, 60]
    public var jitter = 0.25
    public var resetAfter: TimeInterval = 300
    public var ladderRetry: TimeInterval = 600
    public var longPollWaitMS = 25_000
    public var notJoinedRecheck: TimeInterval = 5
    public init() {}
}

/// One push connection to the home hub with reconnect, endpoint ladder and long-poll fallback. Started on entering the foreground,
/// stopped on leaving it.
public actor PushClient {
    public static let userAgent = "anet/0.4.0 ANetKit"
    public static let maxHubFrame = 4 << 20

    let node: ANetNode
    let dialer: WebSocketDialer
    let timing: PushTiming
    public nonisolated let events: AsyncStream<PushEvent>
    private let cont: AsyncStream<PushEvent>.Continuation
    private var runner: Task<Void, Never>?
    private var conn: (any WebSocketConnection)?
    public private(set) var state: PushState = .off
    private var backoffIndex = 0
    private var urlIndex = 0
    private var failures: [String: Int] = [:]
    private var longPollUntil: Date?
    /// Connections that reached `sub_ok`, and the reason of the latest `sub_err` (tests and diagnostics).
    public private(set) var subscriptions = 0
    public private(set) var lastRefusal: String?

    public init(node: ANetNode, dialer: WebSocketDialer, timing: PushTiming = PushTiming()) {
        self.node = node; self.dialer = dialer; self.timing = timing
        (events, cont) = AsyncStream<PushEvent>.makeStream(bufferingPolicy: .bufferingNewest(64))
    }

    public func start() {
        guard runner == nil else { return }
        node.pushGate.open()
        backoffIndex = 0
        runner = Task { [weak self] in await self?.run() }
    }

    /// Synchronous part of leaving the foreground: drains stop trusting the channel at once (security review F4).
    public nonisolated func markClosing() { node.pushGate.close() }

    public func stop() async {
        markClosing()
        runner?.cancel(); runner = nil
        conn?.close(code: 1000); conn = nil
        state = .off
    }

    // MARK: loop

    enum Ended { case failedUpgrade(retryAfter: TimeInterval?), ended(retryAfter: TimeInterval?, liveFor: TimeInterval) }

    private func run() async {
        while !Task.isCancelled {
            let urls = await node.pushURLs()
            guard !urls.isEmpty, await node.pushTarget() != nil else { await sleep(timing.notJoinedRecheck); continue }
            if let until = longPollUntil, Date() < until {
                state = .longPoll
                let began = Date()
                let n = await node.pushLongPoll(waitMS: timing.longPollWaitMS)
                if n > 0 { cont.yield(.mail(n)) }
                if n < 0 { await sleep(backoffDelay()) }
                else if n == 0, Date().timeIntervalSince(began) < 1 { await sleep(1) }      // a hub that does not hold the request
                continue
            }
            longPollUntil = nil
            let url = urls[urlIndex % urls.count]
            state = .connecting
            let r = await connectOnce(url)
            if Task.isCancelled { break }
            await node.setPushLive(false)
            cont.yield(.down)
            var minWait: TimeInterval?
            switch r {
            case .failedUpgrade(let ra):
                failures[url.absoluteString, default: 0] += 1
                if urls.allSatisfy({ (failures[$0.absoluteString] ?? 0) >= 2 }) {
                    // two failed upgrades in a row on every URL: long poll, WebSocket again in 10 minutes (3.1.7)
                    longPollUntil = Date().addingTimeInterval(timing.ladderRetry)
                    failures = [:]
                    continue
                }
                urlIndex += 1
                minWait = ra
            case .ended(let ra, let liveFor):
                if liveFor >= timing.resetAfter { backoffIndex = 0 }
                minWait = ra
            }
            state = .backoff
            await sleep(max(backoffDelay(), minWait ?? 0))
        }
    }

    private func backoffDelay() -> TimeInterval {
        let base = timing.backoff[min(backoffIndex, timing.backoff.count - 1)]
        backoffIndex += 1
        return base * (1 + Double.random(in: -timing.jitter...timing.jitter))
    }

    private func sleep(_ s: TimeInterval) async { if s > 0 { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) } }

    // MARK: one connection

    enum Ev: Sendable { case msg(WSMessage), closed(WSError), tick, fetched(UInt64, LargeFetch), pong, pingFailed }

    private var evSink: AsyncStream<Ev>.Continuation?
    private var fetchTask: Task<Void, Never>?

    /// Large envelopes are fetched one at a time (a hub can announce 100 per frame).
    private func startNextFetch() {
        guard !s.fetching, !s.largeQueue.isEmpty, let sink = evSink else { return }
        let id = s.largeQueue.removeFirst()
        s.fetching = true
        let n = node
        fetchTask = Task { let r = await n.pushFetchLarge(id); sink.yield(.fetched(id, r)) }
    }

    /// The state of the current connection (reset by `connectOnce`).
    private struct Session {
        var aid = "", pinned = "", authority = ""
        var opened = Date()
        var hello: (ts: UInt64, nonce: [UInt8])?
        var liveSince: Date?
        var subRetried = false
        var sawBye = false
        var byeRetry: TimeInterval?
        var lastRecv = Date()
        var pinging = false
        var pending: [PushNodeFrame.AckItem] = []
        var ackDue: Date?
        var refs: [UInt64: [UInt64]] = [:]
        var nextRef: UInt64 = 1
        var ackOut = Set<UInt64>()
        var inflight = Set<UInt64>()
        var deferred = Set<UInt64>()
        var maxSeen: UInt64 = 0
        var lastRedo = Date()
        var lastNoticeCheck = Date.distantPast
        var largeQueue: [UInt64] = []
        var fetching = false
        var liveFor: TimeInterval { liveSince.map { Date().timeIntervalSince($0) } ?? 0 }
    }
    private var s = Session()

    private func sendSub(_ c: any WebSocketConnection) async -> Bool {
        guard let h = s.hello, let f = try? await node.pushSubFrame(nonce: h.nonce, authority: s.authority, after: s.maxSeen) else { return false }
        return (try? await c.send(f)) != nil
    }

    private func advanceCursor() async {
        let cur = s.inflight.min().map { $0 > 0 ? $0 - 1 : 0 } ?? s.maxSeen
        await node.setPushCursor(cur)
    }

    /// Queues the ack items and sends `defer` for rows refused for now.
    private func take(_ r: (acks: [PushNodeFrame.AckItem], deferred: [UInt64]), _ c: any WebSocketConnection) async -> Bool {
        for a in r.acks where !s.ackOut.contains(a.id) && !s.pending.contains(where: { $0.id == a.id }) { s.pending.append(a) }
        if !s.pending.isEmpty && s.ackDue == nil { s.ackDue = Date().addingTimeInterval(timing.ackDelay) }
        let fresh = r.deferred.filter { !s.deferred.contains($0) }
        if !fresh.isEmpty {
            s.deferred.formUnion(fresh); s.inflight.subtract(fresh)
            var i = 0
            while i < fresh.count {
                let chunk = Array(fresh[i..<min(i + 1000, fresh.count)]); i += 1000
                guard (try? await c.send(PushNodeFrame.deferRows(aid: s.aid, ids: chunk))) != nil else { return false }
            }
            await advanceCursor()
        }
        return true
    }

    private func flushAcks(_ c: any WebSocketConnection) async -> Bool {
        while !s.pending.isEmpty {
            let batch = Array(s.pending.prefix(1000)); s.pending.removeFirst(batch.count)
            let ref = s.nextRef; s.nextRef += 1
            s.refs[ref] = batch.map(\.id); s.ackOut.formUnion(batch.map(\.id))
            guard (try? await c.send(PushNodeFrame.ack(ref: ref, aid: s.aid, items: batch))) != nil else { return false }
        }
        s.ackDue = nil
        return true
    }

    private func connectOnce(_ url: URL) async -> Ended {
        guard let authority = PushSub.authority(of: url) else { return .failedUpgrade(retryAfter: nil) }
        let headers = ["X-ANet-Wire": String(Limits.wireVersion), "User-Agent": Self.userAgent]
        let c: any WebSocketConnection
        do { c = try await dialer.connect(url: url, subprotocol: PushSub.subprotocol, headers: headers, maxMessageBytes: Self.maxHubFrame, timeout: timing.upgradeTimeout) }
        catch let WSError.upgrade(_, ra) { return .failedUpgrade(retryAfter: ra) }
        catch { return .failedUpgrade(retryAfter: nil) }
        failures[url.absoluteString] = 0
        conn = c
        defer { c.close(code: 1000); conn = nil }

        let (stream, sink) = AsyncStream<Ev>.makeStream(bufferingPolicy: .unbounded)
        let receiver = Task {
            while !Task.isCancelled {
                do { sink.yield(.msg(try await c.receive())) }
                catch { sink.yield(.closed(error as? WSError ?? .network("\(error)"))); break }
            }
        }
        let tick = timing.tick
        let ticker = Task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: UInt64(tick * 1e9)); sink.yield(.tick) } }
        var helpers: [Task<Void, Never>] = []
        evSink = sink
        defer { receiver.cancel(); ticker.cancel(); helpers.forEach { $0.cancel() }; fetchTask?.cancel(); fetchTask = nil; evSink = nil; sink.finish() }

        guard let (aid, pinned) = await node.pushTarget() else { return .ended(retryAfter: nil, liveFor: 0) }
        s = Session()
        s.aid = aid; s.pinned = pinned; s.authority = authority
        s.maxSeen = await node.pushCursor()

        for await ev in stream {
            if Task.isCancelled { break }
            switch ev {
            case .tick:
                let now = Date()
                if s.hello == nil, now.timeIntervalSince(s.opened) > timing.hello { c.close(code: 4408); return .ended(retryAfter: nil, liveFor: 0) }
                if let due = s.ackDue, now >= due || s.pending.count >= timing.ackBatch { guard await flushAcks(c) else { return .ended(retryAfter: nil, liveFor: s.liveFor) } }
                let silent = now.timeIntervalSince(s.lastRecv)
                if silent >= timing.pingAfter + timing.pingTimeout { c.close(code: 4408); return .ended(retryAfter: nil, liveFor: s.liveFor) }
                if silent >= timing.pingAfter, !s.pinging {
                    s.pinging = true
                    let pt = timing.pingTimeout
                    helpers.append(Task { do { try await c.ping(timeout: pt); sink.yield(.pong) } catch { sink.yield(.pingFailed) } })
                }
                if !s.deferred.isEmpty, now.timeIntervalSince(s.lastRedo) >= timing.redoEvery, let low = s.deferred.min() {
                    s.lastRedo = now
                    s.deferred.removeAll()           // re-offered rows come back as mail and are decided again
                    _ = try? await c.send(PushNodeFrame.redo(aid: aid, after: low > 0 ? low - 1 : 0))
                }
                if s.liveSince != nil, now.timeIntervalSince(s.lastNoticeCheck) >= timing.noticeCheckEvery {
                    s.lastNoticeCheck = now
                    if (await node.noticeAge() ?? .max) > timing.noticeMaxAgeMS { _ = try? await c.send(PushNodeFrame.noticeReq(aid: aid)) }
                }
            case .pong:
                s.lastRecv = Date(); s.pinging = false
            case .pingFailed:
                c.close(code: 4408); return .ended(retryAfter: nil, liveFor: s.liveFor)
            case .closed:
                // a 4503 without a preceding bye is a bye without retry_after (rev 5): the backoff applies either way
                return .ended(retryAfter: s.sawBye ? s.byeRetry : nil, liveFor: s.liveFor)
            case .fetched(let id, let result):
                s.fetching = false
                switch result {
                case .row(let m):
                    let r = await node.pushAccept([m])
                    guard await take(r, c) else { return .ended(retryAfter: nil, liveFor: s.liveFor) }
                    cont.yield(.mail(1))
                case .gone:
                    s.inflight.remove(id)                    // acked or expired meanwhile: nothing to decide
                    await advanceCursor()
                case .failed:
                    // keep it: deferred rows leave the window and come back with the next redo (review F5)
                    guard await take(([], [id]), c) else { return .ended(retryAfter: nil, liveFor: s.liveFor) }
                }
                startNextFetch()
            case .msg(.binary):
                c.close(code: 4400); return .ended(retryAfter: nil, liveFor: s.liveFor)
            case .msg(.text(let bytes)):
                s.lastRecv = Date()
                let f: PushHubFrame
                do { f = try PushHubFrame.decode(bytes) }
                catch WSFrame.Failure.tooLarge { c.close(code: 1009); return .ended(retryAfter: nil, liveFor: s.liveFor) }
                catch { c.close(code: 4400); return .ended(retryAfter: nil, liveFor: s.liveFor) }
                if s.hello == nil {
                    guard case .hello(let hub, let nonce, let ts, _, _, _) = f else { c.close(code: 4400); return .ended(retryAfter: nil, liveFor: 0) }
                    guard hub == pinned else {
                        // SR-1: never sign for a hub this node did not pin
                        await node.pushHelloMismatch()
                        c.close(code: 4400)
                        return .failedUpgrade(retryAfter: nil)          // counts on the endpoint ladder
                    }
                    s.hello = (ts, nonce)
                    guard await sendSub(c) else { return .ended(retryAfter: nil, liveFor: 0) }
                    continue
                }
                switch f {
                case .hello:
                    c.close(code: 4400); return .ended(retryAfter: nil, liveFor: s.liveFor)
                case .subOK(let a, _, let notice, _):
                    guard a == aid else { c.close(code: 4400); return .ended(retryAfter: nil, liveFor: s.liveFor) }
                    s.liveSince = s.liveSince ?? Date(); subscriptions += 1
                    state = .live
                    await node.setPushLive(true)
                    if let n = notice { await node.pushNotice(n) }
                    cont.yield(.live)
                    // rows the drain decided but has not acked yet go out on this connection
                    let r = await node.pushAccept([])
                    guard await take(r, c) else { return .ended(retryAfter: nil, liveFor: s.liveFor) }
                case .subErr(let a, let reason, let ra):
                    guard a == aid else { continue }
                    lastRefusal = reason
                    let wasSubscribed = s.liveSince != nil
                    await node.setPushLive(false)
                    let retry = ra.map { TimeInterval($0) }
                    if reason == "unknown_aid" { await node.pushLostRegistration(); return .ended(retryAfter: retry, liveFor: s.liveFor) }
                    if reason == "unauthorized", let h = s.hello, await node.pushClockSkew(helloTS: h.ts) {
                        return .ended(retryAfter: max(retry ?? 0, 60), liveFor: s.liveFor)    // a clock error: do not retry faster
                    }
                    if reason == "unauthorized", wasSubscribed, !s.subRetried {
                        // a subscription ended by a key event: one new sub at once on this connection, signed with the current key and a
                        // time above every one used (3.1.3 rev 5); anything else, and a second refusal, backs off
                        s.subRetried = true
                        guard await sendSub(c) else { return .ended(retryAfter: nil, liveFor: s.liveFor) }
                        continue
                    }
                    return .ended(retryAfter: retry, liveFor: s.liveFor)
                case .mail(let a, let items, _):
                    guard a == aid else { c.close(code: 4400); return .ended(retryAfter: nil, liveFor: s.liveFor) }
                    var inline: [PollMsg] = []
                    for it in items {
                        s.maxSeen = max(s.maxSeen, it.id)
                        s.inflight.insert(it.id)
                        if let env = it.env { inline.append(PollMsg(id: Int64(clamping: it.id), envelope: env, acceptedAt: it.at)) }
                        else if !s.largeQueue.contains(it.id) { s.largeQueue.append(it.id) }
                    }
                    startNextFetch()
                    if !inline.isEmpty {
                        let r = await node.pushAccept(inline)
                        guard await take(r, c) else { return .ended(retryAfter: nil, liveFor: s.liveFor) }
                        cont.yield(.mail(inline.count))
                    }
                case .acked(let a, let ref, _, _):
                    guard a == aid, let ids = s.refs.removeValue(forKey: ref) else { continue }
                    await node.pushAcked(ids)
                    s.ackOut.subtract(ids); s.inflight.subtract(ids)
                    await advanceCursor()
                    cont.yield(.mail(0))
                case .notice(let a, let notice, _):
                    if a == aid, let n = notice { await node.pushNotice(n) }
                case .moved(let a):
                    guard a == aid else { continue }
                    return .ended(retryAfter: nil, liveFor: s.liveFor)
                case .bye(_, let ra):
                    s.sawBye = true; s.byeRetry = ra.map { TimeInterval($0) }
                case .err(let reason, let ref, _, _):
                    if reason == "bad_frame" { c.close(code: 4400); return .ended(retryAfter: nil, liveFor: s.liveFor) }
                    if reason == "bad_ack_item", let ref, let ids = s.refs.removeValue(forKey: ref) { s.ackOut.subtract(ids) }   // the drain acks them
                }
            }
        }
        return .ended(retryAfter: nil, liveFor: s.liveFor)
    }
}
