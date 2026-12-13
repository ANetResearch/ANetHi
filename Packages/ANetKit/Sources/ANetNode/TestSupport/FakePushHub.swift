#if DEBUG
import Foundation
import ANetWire

/// The push and watch channels of `FakeHub` for tests (DEBUG builds only): `hello`, a strictly checked `sub` (signature over the push
/// preimage with the hub's own AID and authority, time window, per-AID floor), `mail` for new rows (inline up to `inlineMax`), `ack`
/// with `acked`, `defer`, `redo`, `notice_req`; the watch channel with `status` on change. Knobs for the failure paths.
public actor FakePushHub: WebSocketDialer {
    final class Conn: WebSocketConnection, @unchecked Sendable {
        let id: Int
        weak var hub: FakePushHub?
        private let lock = NSLock()
        private var queue: [WSMessage] = []
        private var waiter: CheckedContinuation<WSMessage, Error>?
        private(set) var closeCode: Int?
        init(id: Int, hub: FakePushHub) { self.id = id; self.hub = hub }

        func deliver(_ m: WSMessage) {
            let w: CheckedContinuation<WSMessage, Error>? = lock.withLock {
                if closeCode != nil { return nil }
                if let w = waiter { waiter = nil; return w }
                queue.append(m); return nil
            }
            w?.resume(returning: m)
        }
        func shut(_ code: Int) {
            let w: CheckedContinuation<WSMessage, Error>? = lock.withLock {
                if closeCode != nil { return nil }
                closeCode = code; defer { waiter = nil }; return waiter
            }
            w?.resume(throwing: WSError.closed(code: code))
        }
        func send(_ text: [UInt8]) async throws {
            if let c = lock.withLock({ closeCode }) { throw WSError.closed(code: c) }
            await hub?.received(id, text)
        }
        func receive() async throws -> WSMessage {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<WSMessage, Error>) in
                let r: Result<WSMessage, Error>? = lock.withLock {
                    if !queue.isEmpty { return .success(queue.removeFirst()) }
                    if let code = closeCode { return .failure(WSError.closed(code: code)) }
                    waiter = c; return nil
                }
                if let r { c.resume(with: r) }
            }
        }
        func ping(timeout: TimeInterval) async throws { if let c = lock.withLock({ closeCode }) { throw WSError.closed(code: c) } }
        func close(code: Int) { let h = hub, i = id; shut(code); Task { await h?.closed(i, code) } }
    }

    struct State { let conn: Conn; let kind: String; var nonce: [UInt8]; var aid: String?; var sent = Set<Int64>(); var watched: [(rid: [UInt8], handle: [UInt8])] = []; var via: String? }

    let hub: FakeHub
    let authority: String
    var conns: [Int: State] = [:]
    var nextConn = 1
    var floors: [String: UInt64] = [:]
    public var helloAID: String?
    public var upgradeFailures = 0
    public var upgradeStatus = 503
    public var inlineMax = 262_144
    public var refuseSubs: [String] = []
    public var closeWatchWith: Int?
    public private(set) var connects = 0
    public private(set) var subTimes: [UInt64] = []
    public private(set) var acceptedSubs = 0
    public private(set) var nodeFrames: [String] = []
    public private(set) var nodeCloses: [Int] = []

    public init(hub: FakeHub, authority: String = "127.0.0.1:18088") async {
        self.hub = hub; self.authority = authority
        await hub.observe(rows: { [weak self] aid in Task { await self?.rowsChanged(aid) } }, dacks: { [weak self] in Task { await self?.dacksChanged() } })
    }

    public func set(helloAID: String?) { self.helloAID = helloAID }
    public func set(upgradeFailures n: Int, status: Int = 503) { upgradeFailures = n; upgradeStatus = status }
    public func set(inlineMax n: Int) { inlineMax = n }
    public func refuseNextSubs(_ reasons: [String]) { refuseSubs = reasons }
    public func set(closeWatchWith code: Int?) { closeWatchWith = code }
    public func closeAll(code: Int, bye: UInt64? = nil) {
        for (_, s) in conns where s.kind == "push" {
            if let b = bye { s.conn.deliver(.text(Array(#"{"t":"bye","reason":"shutdown","retry_after":\#(b)}"#.utf8))) }
            s.conn.shut(code)
        }
        conns = conns.filter { $0.value.kind != "push" }
    }
    public var openPush: Int { conns.values.filter { $0.kind == "push" }.count }
    /// Ends the subscription of `aid` on every connection with `sub_err` (as a KEL event does at the hub).
    public func revoke(_ aid: String, reason: String = "unauthorized") {
        for (id, var st) in conns where st.kind == "push" && st.aid == aid {
            send(st.conn, #"{"t":"sub_err","aid":"\#(aid)","reason":"\#(reason)"}"#)
            st.aid = nil; conns[id] = st
        }
    }

    public func connect(url: URL, subprotocol: String, headers: [String: String], maxMessageBytes: Int, timeout: TimeInterval) async throws -> any WebSocketConnection {
        connects += 1
        if upgradeFailures > 0 { upgradeFailures -= 1; throw WSError.upgrade(status: upgradeStatus, retryAfter: nil) }
        guard headers["X-ANet-Wire"] == "4" else { throw WSError.upgrade(status: 426, retryAfter: nil) }
        let kind: String
        switch (url.path, subprotocol) {
        case (PushSub.path, PushSub.subprotocol): kind = "push"
        case (WatchNodeFrame.path, WatchNodeFrame.subprotocol): kind = "watch"
        default: throw WSError.upgrade(status: 400, retryAfter: nil)
        }
        let c = Conn(id: nextConn, hub: self); nextConn += 1
        let nonce = SystemRandom().bytes(32)
        conns[c.id] = State(conn: c, kind: kind, nonce: nonce)
        let hubAID = helloAID ?? hub.hubAID
        if kind == "push" {
            send(c, #"{"t":"hello","v":4,"hub":"\#(hubAID)","nonce":"\#(B64URL.encode(nonce))","ts":\#(UInt64(Date().timeIntervalSince1970 * 1000)),"inline_max":\#(inlineMax),"hb":25,"roster_seq":0}"#)
        } else {
            send(c, #"{"t":"hello","v":4,"hub":"\#(hubAID)"}"#)
        }
        return c
    }

    func send(_ c: Conn, _ s: String) { c.deliver(.text(Array(s.utf8))) }

    func closed(_ id: Int, _ code: Int) { if conns.removeValue(forKey: id) != nil { nodeCloses.append(code) } }

    func received(_ id: Int, _ text: [UInt8]) async {
        guard var st = conns[id] else { return }
        let channel = st.kind == "push" ? WSFrame.push : WSFrame.watch
        let t: String, v: StrictJSON
        do { (t, v) = try WSFrame.validate(channel, from: .node, text) }
        catch { send(st.conn, #"{"t":"err","reason":"bad_frame"}"#); st.conn.shut(4400); conns[id] = nil; return }
        nodeFrames.append(t)
        let aid = v.member("aid")?.text ?? ""
        switch t {
        case "sub":
            let ts = v.member("ts")?.uint ?? 0, seq = v.member("seq")?.uint ?? 0, after = v.member("after")?.uint ?? 0
            let sig = v.member("sig")?.text.flatMap { B64URL.decodeStrict($0) } ?? []
            subTimes.append(ts)
            func refuse(_ r: String) { send(st.conn, #"{"t":"sub_err","aid":"\#(aid)","reason":"\#(r)"}"#) }
            if !refuseSubs.isEmpty { refuse(refuseSubs.removeFirst()); return }
            guard v.member("authority")?.text == authority else { refuse("bad_authority"); return }
            let now = UInt64(Date().timeIntervalSince1970 * 1000)
            guard (ts > now ? ts - now : now - ts) <= Limits.clockSkewMS else { refuse("unauthorized"); return }
            guard let pre = PushSub.preimage(aid: aid, pinnedHubAID: hub.hubAID, ts: ts, nonce: st.nonce, authority: authority),
                  await hub.pushVerify(aid: aid, seq: seq, preimage: pre, sig: sig) else { refuse("unauthorized"); return }
            if let f = floors[aid], ts <= f { refuse("ts_stale"); return }
            if await hub.floorCheck(aid, ts) != nil { refuse("ts_stale"); return }
            floors[aid] = ts
            st.aid = aid; st.sent = []
            conns[id] = st
            acceptedSubs += 1
            let pending = await hub.pushRows(aid, after: Int64(after)).count
            var ok = #"{"t":"sub_ok","aid":"\#(aid)","pending":\#(pending)"#
            if let n = await hub.noticeWire(aid) { ok += #","notice":"\#(B64URL.encode(n))""# }
            send(st.conn, ok + "}")
            await pump(id, after: Int64(after))
        case "ack":
            let ref = v.member("ref")?.uint ?? 0
            let items: [(id: Int64, handle: [UInt8]?, dack: [UInt8]?)] = (v.member("items")?.items ?? []).map { it in
                (Int64(it.member("id")?.uint ?? 0), it.member("handle")?.text.flatMap { B64URL.decodeStrict($0) }, it.member("dack")?.text.flatMap { B64URL.decodeStrict($0) })
            }
            let r = await hub.pushAck(aid, items)
            send(st.conn, #"{"t":"acked","aid":"\#(aid)","ref":\#(ref),"acked":\#(r.acked),"stored":\#(r.stored)}"#)
        case "redo":
            st.sent = st.sent.filter { $0 <= Int64(v.member("after")?.uint ?? 0) }; conns[id] = st
            await pump(id, after: Int64(v.member("after")?.uint ?? 0))
        case "notice_req":
            if let n = await hub.noticeWire(aid) { send(st.conn, #"{"t":"notice","aid":"\#(aid)","notice":"\#(B64URL.encode(n))"}"#) }
        case "watch":
            if let code = closeWatchWith { st.conn.shut(code); conns[id] = nil; return }
            st.watched = (v.member("items")?.items ?? []).compactMap { it in
                guard let r = it.member("rid")?.text.flatMap({ B64URL.decodeStrict($0) }), let h = it.member("handle")?.text.flatMap({ B64URL.decodeStrict($0) }) else { return nil }
                return (r, h)
            }
            st.via = v.member("via_hub")?.text
            conns[id] = st
            await status(id, all: true)
        default: break                                       // defer, unsub, got
        }
    }

    func pump(_ id: Int, after: Int64) async {
        guard var st = conns[id], let aid = st.aid else { return }
        let rows = await hub.pushRows(aid, after: after).filter { !st.sent.contains($0.id) }
        guard !rows.isEmpty else { return }
        for page in stride(from: 0, to: rows.count, by: 100).map({ Array(rows[$0..<min($0 + 100, rows.count)]) }) {
            let items = page.map { r -> String in
                r.envelope.count <= inlineMax ? #"{"id":\#(r.id),"at":\#(r.acceptedAt),"size":\#(r.envelope.count),"env":"\#(B64URL.encode(r.envelope))"}"#
                                               : #"{"id":\#(r.id),"at":\#(r.acceptedAt),"size":\#(r.envelope.count)}"#
            }
            send(st.conn, #"{"t":"mail","aid":"\#(aid)","items":[\#(items.joined(separator: ","))],"more":false}"#)
            st.sent.formUnion(page.map(\.id))
        }
        conns[id] = st
    }

    func rowsChanged(_ aid: String) async {
        for (id, st) in conns where st.kind == "push" && st.aid == aid { await pump(id, after: 0) }
    }

    func dacksChanged() async { for (id, st) in conns where st.kind == "watch" && !st.watched.isEmpty { await status(id, all: false) } }

    func status(_ id: Int, all: Bool) async {
        guard let st = conns[id] else { return }
        var items: [String] = []
        for w in st.watched {
            let s = await hub.statusOf(rid: w.rid, handle: w.handle)
            if !all && s.state != "done" { continue }
            items.append(s.dack.map { #"{"rid":"\#(B64URL.encode(w.rid))","state":"done","dack":"\#(B64URL.encode($0))"}"# } ?? #"{"rid":"\#(B64URL.encode(w.rid))","state":"\#(s.state)"}"#)
        }
        if !items.isEmpty { send(st.conn, #"{"t":"status","items":[\#(items.joined(separator: ","))]}"#) }
    }
}
#endif
