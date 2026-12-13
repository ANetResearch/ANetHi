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

/// What the push channel needs of the node, all on the node actor. `standby` names the mailbox hub (3.3.1): nil is the home hub,
/// otherwise the AID of a standby hub where this identity holds a standby mailbox (3.3.6).
extension ANetNode {
    /// The identity and the pinned hub AID the channel subscribes, or nil before the node has joined (nothing is dialled then) and
    /// for a standby hub that holds no registration.
    func pushTarget(_ standby: String? = nil) -> (aid: String, hubAID: String)? {
        guard isRegistered, let aid = ident.aid, let hubAID else { return nil }
        guard let sb = standby else { return (aid, hubAID) }
        guard let row = store.standby(sb), row.registered else { return nil }
        return (aid, row.hubAID)
    }

    /// Push URLs in preference order (3.1.2, 3.4.3): the URLs of the hub's record when the node holds a verified record for it; for
    /// the home hub without a record, the kv override `push_urls` (space-separated, tests) or the URLs derived from the hub URL.
    func pushURLs(_ standby: String? = nil) -> [URL] {
        if let sb = standby {
            if let urls = recordPushURLs(sb) { return urls }
            let api = heldRoster()?.hub(sb)?.api ?? store.standby(sb)?.api
            return Self.defaultPushURLs(hubURL: api.flatMap { URL(string: $0) })
        }
        if let o = store.kvText("push_urls") { return o.split(separator: " ").compactMap { URL(string: String($0)) } }
        if let h = hubAID, let urls = recordPushURLs(h) { return urls }
        return Self.defaultPushURLs(hubURL: hubURL)
    }

    /// The push URLs of a hub's held record that the held roster allows now (SR-1, at use: a newer roster may have moved the hub's
    /// api or relay since the record was verified); nil when none is left.
    func recordPushURLs(_ aid: String) -> [URL]? {
        guard let h = heldRoster()?.hub(aid), let rec = heldRecord(aid) else { return nil }
        let allowed = HubRecord.allowedPushURLs(h)
        let urls = rec.push.filter { u in allowed.contains { StrictJSON.same($0, u) } }.compactMap { URL(string: $0) }
        return urls.isEmpty ? nil : urls
    }

    /// Without a hub record (a hub outside the roster): `https://h[:p]` gives `wss://h:8443/v4/push` (the hub's own listener) then
    /// `wss://h[:p]/v4/push` (through nginx); `http://h:p` (a local test hub) gives `ws://h:p/v4/push`.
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
    func pushSubFrame(nonce: [UInt8], authority: String, after: UInt64, standby: String? = nil) async throws -> [UInt8] {
        guard let client = mailboxClient(standby), let (aid, hubAID) = pushTarget(standby) else { throw NodeError.notReady("not joined") }
        let signer = try ident.currentSigner()
        let ts = UInt64(max(0, await client.nextSigningTS()))
        guard let pre = PushSub.preimage(aid: aid, pinnedHubAID: hubAID, ts: ts, nonce: nonce, authority: authority) else { throw NodeError.invalid("push authority") }
        let signed = try signer.sign(pre)
        return PushNodeFrame.sub(aid: aid, seq: signed.keyStateSeq, ts: ts, authority: authority, sig: signed.sig, after: after)
    }

    /// Persists and decides envelopes the hub pushed (the same pipeline as a poll: persist, decide, hand off), then returns what the
    /// channel answers: an ack item for every row of this hub ready to be acked, and the pushed rows refused for now (`defer`). Ids
    /// on the channel are the hub's own.
    func pushAccept(_ msgs: [PollMsg], from standby: String? = nil) async -> (acks: [PushNodeFrame.AckItem], deferred: [UInt64]) {
        var rep = DrainSummary()
        if !msgs.isEmpty {
            let local: [Int64]
            do { local = try persist(PollPage(msgs: msgs, more: false), from: standby) } catch { return ([], []) }
            var seen = Set<Int64>()
            processFetched(seen: &seen, report: &rep, deadline: Date().addingTimeInterval(60), only: Set(local))
        }
        await handoffPending(&rep)
        lastPollAt = Date()
        let acks = handedRows(from: standby, limit: 1000).map { PushNodeFrame.AckItem(id: UInt64(max(0, $0.id)), handle: $0.handle, dack: $0.dack) }
        var deferred: [UInt64] = []
        if !msgs.isEmpty {
            let ids = Set(msgs.map(\.id))
            deferred = fetchedRows(from: standby).filter { ids.contains($0) }.map { UInt64(max(0, $0)) }
        }
        publish()
        return (acks, deferred)
    }

    /// The hub confirmed an `ack` frame: those rows leave the local inbox, as after `POST /relay/ack`.
    func pushAcked(_ ids: [UInt64], from standby: String? = nil) {
        deleteAcked(ids.map { Int64(clamping: $0) }, from: standby)
    }

    /// A notice from the home hub (`sub_ok`, `notice`): verified and kept as a poll answer's is. A standby hub is not the witness and
    /// sends none; anything it sends is ignored (3.3.6).
    func pushNotice(_ wire: [UInt8], standby: String? = nil) { if standby == nil { storeNotice(B64URL.encode(wire)) } }

    /// Milliseconds since the newest witness notice was observed (nil: none).
    func noticeAge() -> UInt64? { store.kvInt("notice_at").map { now > $0 ? now - $0 : 0 } }

    /// A large envelope announced without `env`: `POST /relay/poll {"after_id": id-1, "limit": 1}` with the 15-minute bound. Only a
    /// row with exactly that id is used; an answer without it means the row is gone (SR-23); a failed request is `failed`.
    func pushFetchLarge(_ id: UInt64, from standby: String? = nil) async -> LargeFetch {
        guard id > 0 else { return .gone }
        do {
            let page = try await pollPage(after: Int64(id - 1), limit: 1, deadline: Date().addingTimeInterval(15 * 60 + 5), timeout: 15 * 60, from: standby)
            if let m = page.msgs.first(where: { $0.id == Int64(id) }) { return .row(m) }
            return .gone
        } catch { return .failed }
    }

    /// One round of the long-poll fallback (3.1.8): wait up to `waitMS` for a row, then decide, hand off and ack as a drain does.
    func pushLongPoll(waitMS: Int, from standby: String? = nil) async -> Int {
        var rep = DrainSummary()
        do {
            let page = try await pollPage(after: 0, limit: 100, deadline: Date().addingTimeInterval(Double(waitMS) / 1000 + 20), waitMS: waitMS,
                                          timeout: Double(waitMS) / 1000 + 15, from: standby)
            _ = try persist(page, from: standby)
            var seen = Set<Int64>()
            processFetched(seen: &seen, report: &rep, deadline: Date().addingTimeInterval(60))
            await handoffPending(&rep)
            try await ackReady(&rep, deadline: Date().addingTimeInterval(20), from: standby)
            publish()
            return page.msgs.count
        } catch { return -1 }
    }

    func setPushLive(_ v: Bool, standby: String? = nil) { pushGate.set(v, standby ?? "") }

    /// `sub_err unauthorized` while `hello.ts` is more than 5 minutes from this clock: a clock error, not a key problem (3.1.3). Only
    /// the home hub's clock moves the node into the clock-skew state; a standby's is counted only.
    func pushClockSkew(helloTS: UInt64, standby: String? = nil) -> Bool {
        let off = Int64(clamping: helloTS) - Int64(clamping: now)
        guard abs(off) > RelayAuth.maxSkewMillis else { return false }
        store.bump("push-clock-skew")
        if standby == nil { setState(.clockSkew(seconds: Int(off / 1000))) }
        return true
    }

    func pushHelloMismatch() { store.bump("push-hello-mismatch") }

    /// An upgrade the hub answered with an HTTP status instead of 101 (`push-upgrade-<status>`).
    func pushUpgradeRefused(_ status: Int) { store.bump("push-upgrade-\(status)") }

    /// A `hello` naming a roster `seq` above the held one: refresh the hub directory at the next drain (3.4.5).
    func pushRosterSeq(_ seq: UInt64) {
        if seq > (heldRosterSeq() ?? 0) { try? store.kvSet("roster_due", 1) }
    }

    /// `sub_err unknown_aid`: the hub no longer holds this registration. At the home hub the next foreground drain joins again; at a
    /// standby hub the next drain registers the standby mailbox again.
    func pushLostRegistration(_ standby: String? = nil) {
        if let sb = standby {
            if var row = store.standby(sb) { row.registeredAt = 0; row.lastError = "unknown_aid"; try? store.saveStandby(row) }
            return
        }
        try? store.kvDelete("registered_hub")
        setState(.joining(.register))
    }

    /// `sub_err ts_stale`: the hub's floor for this signer is above the time signed. A push frame carries no floor, so one signed HTTP
    /// request learns it (`HubClient.signed` raises the floor from the 401 answer); the next `sub` is signed above it.
    func pushLearnFloor(_ standby: String? = nil) async {
        _ = try? await pollPage(after: Int64(StrictJSON.maxSafeInteger), limit: 1, deadline: Date().addingTimeInterval(20), from: standby)
    }

    /// After `sub_ok` with `pending` 0 and a cursor above 0: true when the hub holds a row at or below the cursor that this node has
    /// not stored, which only a hub whose database went back (a restore) can show. The channel then starts again from the head.
    func pushStaleCursor(_ cursor: UInt64, from standby: String? = nil) async -> Bool {
        guard cursor > 0, let page = try? await pollPage(after: 0, limit: 20, deadline: Date().addingTimeInterval(20), from: standby) else { return false }
        let known = Set(knownRows(from: standby))
        return page.msgs.contains { $0.id > 0 && UInt64($0.id) <= cursor && !known.contains($0.id) }
    }

    /// The resume cursor of 3.1.5 per mailbox hub: every row up to it was acked, or is stored here.
    func pushCursor(_ standby: String? = nil) -> UInt64 { store.kvInt("push_after." + (standby ?? hubAID ?? "")) ?? 0 }
    func setPushCursor(_ c: UInt64, standby: String? = nil) {
        let k = "push_after." + (standby ?? hubAID ?? "")
        if c > (store.kvInt(k) ?? 0) { try? store.kvSet(k, c) }
    }
    func resetPushCursor(_ standby: String? = nil) {
        store.bump("push-cursor-reset")
        try? store.kvDelete("push_after." + (standby ?? hubAID ?? ""))
    }
}

/// Which mailbox hubs' push channels carry the mailbox (key "" is the home hub, otherwise a standby hub's AID). `close()` (leaving the
/// foreground) clears every hub at once and keeps them clear until the channels start again, whatever frames still arrive.
public final class PushLiveGate: @unchecked Sendable {
    private let lock = NSLock()
    private var hubs = Set<String>()
    private var closing = false
    public init() {}
    /// The home hub's channel carries the mailbox.
    public var live: Bool { live("") }
    public func live(_ key: String) -> Bool { lock.withLock { hubs.contains(key) } }
    func set(_ v: Bool, _ key: String = "") { lock.withLock { if !v { hubs.remove(key) } else if !closing { hubs.insert(key) } } }
    func open() { lock.withLock { closing = false } }
    func close() { lock.withLock { closing = true; hubs.removeAll() } }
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

/// One push connection to a mailbox hub (the home hub, or one standby hub: `standby`) with reconnect, endpoint ladder and long-poll
/// fallback. Started on entering the foreground, stopped on leaving it.
public actor PushClient {
    public static let userAgent = "anet/0.4.0 ANetKit"
    public static let maxHubFrame = 4 << 20

    let node: ANetNode
    let dialer: WebSocketDialer
    let timing: PushTiming
    /// nil: the home hub; otherwise the AID of the standby hub this client subscribes at.
    public nonisolated let standby: String?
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

    public init(node: ANetNode, dialer: WebSocketDialer, timing: PushTiming = PushTiming(), standby: String? = nil) {
        self.node = node; self.dialer = dialer; self.timing = timing; self.standby = standby
        (events, cont) = AsyncStream<PushEvent>.makeStream(bufferingPolicy: .bufferingNewest(64))
    }

    public func start() {
        node.pushGate.open()
        if runner != nil {
            // A quick return to the foreground: the connection of the last stay still runs. While it is subscribed it carries the
            // mailbox again; otherwise its next `sub_ok` says so.
            if state == .live { node.pushGate.set(true, gateKey); cont.yield(.live) }
            return
        }
        backoffIndex = 0
        runner = Task { [weak self] in await self?.run() }
    }

    /// Synchronous part of leaving the foreground: drains stop trusting the channel at once (security review F4).
    public nonisolated func markClosing() { node.pushGate.close() }

    /// Stops this client. Leaving the foreground clears every hub first (`markClosing`); stopping one standby hub's client clears
    /// only that hub.
    public func stop() async {
        node.pushGate.set(false, gateKey)
        runner?.cancel(); runner = nil
        conn?.close(code: 1000); conn = nil
        state = .off
    }

    private nonisolated var gateKey: String { standby ?? "" }

    // MARK: loop

    /// `exhausted`: the URL cannot work as dialled (an upgrade answered 400 or 426): it counts as two failures at once.
    enum Ended { case failedUpgrade(retryAfter: TimeInterval?, exhausted: Bool), ended(retryAfter: TimeInterval?, liveFor: TimeInterval) }

    private func run() async {
        while !Task.isCancelled {
            let urls = await node.pushURLs(standby)
            guard !urls.isEmpty, await node.pushTarget(standby) != nil else { await sleep(timing.notJoinedRecheck); continue }
            if let until = longPollUntil, Date() < until {
                state = .longPoll
                let began = Date()
                let n = await node.pushLongPoll(waitMS: timing.longPollWaitMS, from: standby)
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
            await node.setPushLive(false, standby: standby)
            cont.yield(.down)
            var minWait: TimeInterval?
            switch r {
            case .failedUpgrade(let ra, let exhausted):
                failures[url.absoluteString, default: 0] += exhausted ? 2 : 1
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

    enum Ev: Sendable { case msg(WSMessage), closed(WSError), tick, fetched(UInt64, LargeFetch), pong, pingFailed, staleCursor(Bool) }

    private var evSink: AsyncStream<Ev>.Continuation?
    private var fetchTask: Task<Void, Never>?

    /// Large envelopes are fetched one at a time (a hub can announce 100 per frame).
    private func startNextFetch() {
        guard !s.fetching, !s.largeQueue.isEmpty, let sink = evSink else { return }
        let id = s.largeQueue.removeFirst()
        s.fetching = true
        let n = node, sb = standby
        fetchTask = Task { let r = await n.pushFetchLarge(id, from: sb); sink.yield(.fetched(id, r)) }
    }

    /// The state of the current connection (reset by `connectOnce`).
    private struct Session {
        var aid = "", pinned = "", authority = ""
        var opened = Date()
        var hello: (ts: UInt64, nonce: [UInt8])?
        var liveSince: Date?
        var subRetried = false
        var floorRetried = false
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
        guard let h = s.hello, let f = try? await node.pushSubFrame(nonce: h.nonce, authority: s.authority, after: s.maxSeen, standby: standby) else { return false }
        return (try? await c.send(f)) != nil
    }

    /// The cursor stays below every row still in flight and every deferred row, so that a later connection is offered them again.
    private func advanceCursor() async {
        let cur = s.inflight.union(s.deferred).min().map { $0 > 0 ? $0 - 1 : 0 } ?? s.maxSeen
        await node.setPushCursor(cur, standby: standby)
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
        guard let authority = PushSub.authority(of: url) else { return .failedUpgrade(retryAfter: nil, exhausted: true) }
        let headers = ["X-ANet-Wire": String(Limits.wireVersion), "User-Agent": Self.userAgent]
        let c: any WebSocketConnection
        do { c = try await dialer.connect(url: url, subprotocol: PushSub.subprotocol, headers: headers, maxMessageBytes: Self.maxHubFrame, timeout: timing.upgradeTimeout) }
        catch let WSError.upgrade(status, ra) {
            // reported (`lastRefusal`, counter); a 400 or 426 says this node's request cannot work there: no quick retry of that URL
            lastRefusal = "upgrade_\(status)"
            await node.pushUpgradeRefused(status)
            return .failedUpgrade(retryAfter: ra, exhausted: status == 400 || status == 426)
        }
        catch { return .failedUpgrade(retryAfter: nil, exhausted: false) }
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

        guard let (aid, pinned) = await node.pushTarget(standby) else { return .ended(retryAfter: nil, liveFor: 0) }
        s = Session()
        s.aid = aid; s.pinned = pinned; s.authority = authority
        s.maxSeen = await node.pushCursor(standby)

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
                    // re-offered rows come back as mail and are decided again; until then they hold the cursor as rows in flight
                    s.inflight.formUnion(s.deferred)
                    s.deferred.removeAll()
                    _ = try? await c.send(PushNodeFrame.redo(aid: aid, after: low > 0 ? low - 1 : 0))
                }
                if standby == nil, s.liveSince != nil, now.timeIntervalSince(s.lastNoticeCheck) >= timing.noticeCheckEvery {
                    s.lastNoticeCheck = now
                    if (await node.noticeAge() ?? .max) > timing.noticeMaxAgeMS { _ = try? await c.send(PushNodeFrame.noticeReq(aid: aid)) }
                }
            case .pong:
                s.lastRecv = Date(); s.pinging = false
            case .pingFailed:
                c.close(code: 4408); return .ended(retryAfter: nil, liveFor: s.liveFor)
            case .staleCursor(let stale):
                guard stale else { continue }
                // the hub's ids went back (a restored database): offer everything again from the head
                await node.resetPushCursor(standby)
                s.maxSeen = 0; s.inflight.removeAll(); s.deferred.removeAll(); s.lastRedo = Date()
                guard (try? await c.send(PushNodeFrame.redo(aid: aid, after: 0))) != nil else { return .ended(retryAfter: nil, liveFor: s.liveFor) }
            case .closed:
                // a 4503 without a preceding bye is a bye without retry_after (rev 5): the backoff applies either way
                return .ended(retryAfter: s.sawBye ? s.byeRetry : nil, liveFor: s.liveFor)
            case .fetched(let id, let result):
                s.fetching = false
                switch result {
                case .row(let m):
                    let r = await node.pushAccept([m], from: standby)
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
                    guard case .hello(let hub, let nonce, let ts, _, _, let rosterSeq) = f else { c.close(code: 4400); return .ended(retryAfter: nil, liveFor: 0) }
                    guard StrictJSON.same(hub, pinned) else {
                        // SR-1: never sign for a hub this node did not pin
                        await node.pushHelloMismatch()
                        c.close(code: 4400)
                        return .failedUpgrade(retryAfter: nil, exhausted: false)      // counts on the endpoint ladder
                    }
                    failures[url.absoluteString] = 0        // the URL works: it reached the pinned hub
                    s.hello = (ts, nonce)
                    await node.pushRosterSeq(rosterSeq)
                    guard await sendSub(c) else { return .ended(retryAfter: nil, liveFor: 0) }
                    continue
                }
                switch f {
                case .hello:
                    c.close(code: 4400); return .ended(retryAfter: nil, liveFor: s.liveFor)
                case .subOK(let a, let pending, let notice, _):
                    guard a == aid else { c.close(code: 4400); return .ended(retryAfter: nil, liveFor: s.liveFor) }
                    s.liveSince = s.liveSince ?? Date(); subscriptions += 1
                    state = .live
                    await node.setPushLive(true, standby: standby)
                    if let n = notice { await node.pushNotice(n, standby: standby) }
                    cont.yield(.live)
                    // rows the drain decided but has not acked yet go out on this connection
                    let r = await node.pushAccept([], from: standby)
                    guard await take(r, c) else { return .ended(retryAfter: nil, liveFor: s.liveFor) }
                    if pending == 0, s.maxSeen > 0 {
                        let n = node, sb = standby, cur = s.maxSeen
                        helpers.append(Task { sink.yield(.staleCursor(await n.pushStaleCursor(cur, from: sb))) })
                    }
                case .subErr(let a, let reason, let ra):
                    guard a == aid else { continue }
                    lastRefusal = reason
                    let wasSubscribed = s.liveSince != nil
                    await node.setPushLive(false, standby: standby)
                    let retry = ra.map { TimeInterval($0) }
                    if reason == "unknown_aid" { await node.pushLostRegistration(standby); return .ended(retryAfter: retry, liveFor: s.liveFor) }
                    if reason == "ts_stale", !s.floorRetried {
                        // a push frame carries no floor: learn it with one signed HTTP request, then sign once more above it
                        s.floorRetried = true
                        await node.pushLearnFloor(standby)
                        guard await sendSub(c) else { return .ended(retryAfter: nil, liveFor: s.liveFor) }
                        continue
                    }
                    if reason == "unauthorized", let h = s.hello, await node.pushClockSkew(helloTS: h.ts, standby: standby) {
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
                        let r = await node.pushAccept(inline, from: standby)
                        guard await take(r, c) else { return .ended(retryAfter: nil, liveFor: s.liveFor) }
                        cont.yield(.mail(inline.count))
                    }
                case .acked(let a, let ref, _, _):
                    guard a == aid, let ids = s.refs.removeValue(forKey: ref) else { continue }
                    await node.pushAcked(ids, from: standby)
                    s.ackOut.subtract(ids); s.inflight.subtract(ids)
                    await advanceCursor()
                    cont.yield(.mail(0))
                case .notice(let a, let notice, _):
                    if a == aid, let n = notice { await node.pushNotice(n, standby: standby) }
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
