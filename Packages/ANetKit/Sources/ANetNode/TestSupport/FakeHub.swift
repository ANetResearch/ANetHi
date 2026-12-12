#if DEBUG
import Foundation
import ANetWire

/// An in-process hub for tests (DEBUG builds only): the endpoints of Doc11 s3 with real relayauth verification, session MACs, witness
/// notices, directory boxes and delivery tokens. Mock transport for `ANetNodeTests` and `ANetBridgeTests`; the interop tests use the real hub.
public actor FakeHub: HubTransport {
    struct Agent { var kel: [SignedEvent]; var keys: [UInt8]?; var keysSeq: UInt64 = 0; var name = "" }
    struct Row { var id: Int64; var rid: [UInt8]; var digest: [UInt8]; var envelope: [UInt8]; var acceptedAt: UInt64 }
    struct Script { var status: Int; var reason: String; var retryAfter: Int?; var remaining: Int }

    public nonisolated let hubAID: String
    let hubKEL: [SignedEvent]
    let hubSeed: [UInt8]
    let clock: NodeClock
    var admission: Set<String>? = nil          // nil = open; set = closed list
    var agents: [String: Agent] = [:]
    var rows: [String: [Row]] = [:]
    var nextID: Int64 = 1
    var dacks: [String: [UInt8]] = [:]         // handle (hex) -> dack
    var ridToHandleRow: [String: (to: String, id: Int64)] = [:]
    var sessions: [String: [UInt8]] = [:]      // sid hex -> key
    var scripts: [String: [Script]] = [:]
    var powChallenge: [UInt8]?
    public private(set) var log: [String] = []
    public private(set) var sendCount = 0
    /// `X-ANet-Home` of every `/relay/send` (nil: none), and the number of polls with `wait_ms` (wire-4 long poll).
    public private(set) var homeHeaders: [String?] = []
    public private(set) var longPolls = 0
    var rowObservers: [@Sendable (String) -> Void] = []
    var dackObservers: [@Sendable () -> Void] = []
    /// The push and watch simulation (`FakePushHub`) learns of new rows and stored dacks.
    public func observe(rows: @escaping @Sendable (String) -> Void, dacks: @escaping @Sendable () -> Void) { rowObservers.append(rows); dackObservers.append(dacks) }
    public var datePolicy: (() -> Date)?
    /// Tests: the next successful /register is applied, then answered with a 503 (a lost response).
    public var loseNextRegisterResponse = false
    public func loseRegisterResponse() { loseNextRegisterResponse = true }

    public init(clock: NodeClock = SystemNodeClock(), closed: Bool = false) throws {
        self.clock = clock
        let seed = sha256(Array("fakehub/k0".utf8))
        hubSeed = seed
        let icp = try KELBuilder.inception(k0Pub: Ed25519.publicKey(seed: seed), nextDigest: sha256(Ed25519.publicKey(seed: sha256(Array("fakehub/k1".utf8)))),
                                           ts: clock.nowMS() - 60_000, toad: KELBuilder.toadHub) { try Ed25519.sign(seed: seed, message: $0) }
        hubKEL = [icp]; hubAID = icp.eventID
        if closed { admission = [] }
    }

    public func admit(_ aid: String) { admission?.insert(aid) }
    public func setClosed(_ v: Bool) { admission = v ? (admission ?? []) : nil }
    public func requirePoW(_ seed: [UInt8]?) { powChallenge = seed }
    /// Make the next `count` calls of `path` answer `status` with `reason` (and Retry-After).
    public func script(path: String, status: Int, reason: String, retryAfter: Int? = nil, count: Int = 1) { scripts[path, default: []].append(Script(status: status, reason: reason, retryAfter: retryAfter, remaining: count)) }
    public func mailboxCount(_ aid: String) -> Int { rows[aid]?.count ?? 0 }
    public func registered(_ aid: String) -> Bool { agents[aid] != nil }
    public func storedKeysSeq(_ aid: String) -> UInt64 { agents[aid]?.keysSeq ?? 0 }
    public func resetSessions() { sessions = [:] }

    // MARK: HubTransport

    func respond(_ status: Int, _ json: [String: Any] = [:], headers: [String: String] = [:]) -> HubResponse {
        var h = headers
        h["date"] = Self.httpDate((datePolicy?() ?? Date()))
        return HubResponse(status: status, headers: h, body: JSONCodec.encode(json))
    }
    static func httpDate(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f.string(from: d)
    }
    func fail(_ status: Int, _ reason: String, _ extra: [String: Any] = [:], retryAfter: Int? = nil, line: Int = #line) -> HubResponse {
        log.append("  -> \(status) \(reason) @\(line)")
        var j = extra; j["reason"] = reason; if j["error"] == nil { j["error"] = reason }
        return respond(status, j, headers: retryAfter.map { ["retry-after": String($0)] } ?? [:])
    }

    public func send(_ r: HubRequest, base: URL) async throws -> HubResponse {
        log.append("\(r.method) \(r.target)")
        if r.path == "/relay/send" { homeHeaders.append(r.headers["X-ANet-Home"]) }
        guard let wire = r.headers["X-ANet-Wire"], wire == "3" || wire == "4" else { return fail(426, "wire_too_old") }
        if var s = scripts[r.path], let i = s.firstIndex(where: { $0.remaining > 0 }) {
            s[i].remaining -= 1; scripts[r.path] = s
            return fail(s[i].status, s[i].reason, retryAfter: s[i].retryAfter)
        }
        switch (r.method, r.path) {
        case ("GET", "/hub/identity"):
            return respond(200, ["aid": hubAID, "kel": B64URL.encode((try? KELCodec.marshal(hubKEL)) ?? []), "wire": Int(wire) ?? 3, "dir_max_bits": 0])
        case ("POST", "/register"):
            let out = register(r)
            if loseNextRegisterResponse, (200..<300).contains(out.status), (JSONCodec.object(r.body)?["check_only"] as? Bool) != true {
                loseNextRegisterResponse = false
                return fail(503, "hub_error")
            }
            return out
        case ("POST", "/directory:bucket"): return directory(r)
        case ("POST", "/relay/session"): return session(r)
        case ("POST", "/relay/send"): return relaySend(r)
        case ("POST", "/relay/poll"): return poll(r)
        case ("POST", "/relay/ack"): return ack(r)
        case ("POST", "/relay/status"): return status(r)
        default:
            if r.method == "POST", r.path.hasPrefix("/agents/"), r.path.hasSuffix("/keys") { return publishKeys(r) }
            return fail(404, "not_found")
        }
    }

    // MARK: auth

    /// relayauth v2: headers, window, signature under the KEL the hub holds (or the submitted one for /register).
    func authenticate(_ r: HubRequest, action: String, kel: [SignedEvent]? = nil) -> (aid: String, error: HubResponse?) {
        let h = r.headers
        guard let aid = h["X-ANet-AID"], let tsS = h["X-ANet-TS"], let ts = UInt64(tsS), let seqS = h["X-ANet-Seq"], let seq = UInt64(seqS), let sigS = h["X-ANet-Sig"], let sig = RelayAuth.decodeSig(sigS) else {
            return ("", fail(401, "unauthorized"))
        }
        guard let k = kel ?? agents[aid]?.kel else { return (aid, fail(401, "unauthorized", ["error": "not registered here; register first"])) }
        let now = clock.nowMS()
        if (ts > now ? ts - now : now - ts) > Limits.clockSkewMS { return (aid, fail(401, "unauthorized", ["error": "more than 5 minutes from this hub's clock"])) }
        let pre = RelayAuth.preimageV2(action: action, aid: aid, hubAID: hubAID, ts: ts, method: r.method, pathAndQuery: r.target, body: r.body)
        guard let states = try? KEL.replay(k), Int(seq) < states.count, let key = states[Int(seq)].currentKey, Int(seq) == states.count - 1,
              Ed25519.verify(pub: key, message: pre, sig: sig) else { return (aid, fail(401, "unauthorized")) }
        return (aid, nil)
    }

    func notice(for aid: String) -> String? {
        guard let kel = agents[aid]?.kel, let states = try? KEL.replay(kel), let tip = states.last, let last = kel.last else { return nil }
        var b = NoticeBody(); b.aid = aid; b.seq = tip.keyStateSeq; b.head = last.eventID; b.observedAt = clock.nowMS(); b.witness = hubAID
        guard let w = try? Notice.sign(b, signer: SeedSigner(aid: hubAID, keyStateSeq: 0, seed: hubSeed)) else { return nil }
        return B64URL.encode(w)
    }

    // MARK: endpoints

    func register(_ r: HubRequest) -> HubResponse {
        guard let j = JSONCodec.object(r.body), let aid = j["aid"] as? String, let kb = (j["kel"] as? String).flatMap({ B64URL.decodeStrict($0) }), let kel = try? KELCodec.unmarshal(kb),
              (try? KEL.replayedAID(kel)) == aid else { return fail(400, "bad_request") }
        let (_, err) = authenticate(r, action: RelayAction.register, kel: kel)
        if let err { return err }
        if let a = admission, !a.contains(aid) { return fail(403, "admission_required", ["aid": aid]) }
        if let seed = powChallenge {
            let p = j["pow"] as? [String: Any]
            let ps = (p?["seed"] as? String).flatMap { B64URL.decodeStrict($0) }
            let pn = (p?["nonce"] as? String).flatMap { B64URL.decodeStrict($0) }
            var ok = false
            if ps == seed, let pn { ok = RegPow.check(hubAID: hubAID, aid: aid, seed: seed, nonce: pn, want: 8) }
            if !ok { return fail(402, "pow_required", ["challenge": ["seed": B64URL.encode(seed), "bits": 8, "not_after": clock.nowMS() + 3_600_000]]) }
        }
        if let old = agents[aid], kel.count < old.kel.count { return fail(409, "kel_rollback") }   // the hub holds a longer KEL (ExtendsKEL)
        if (j["check_only"] as? Bool) == true { return respond(200, ["status": "admitted"]) }
        guard let states = try? KEL.replay(kel), let tip = states.last, tip.toad == 1, tip.witness == hubAID else { return fail(400, "witness_not_this_hub") }
        if let old = agents[aid] { do { try KEL.extends(old: old.kel, next: kel) } catch { return fail(409, "kel_fork") } }
        var a = agents[aid] ?? Agent(kel: kel, keys: nil)
        a.kel = kel; a.name = j["name"] as? String ?? ""
        var keysStatus = "absent"
        if let ek = (j["enc_keys"] as? String).flatMap({ B64URL.decodeStrict($0) }) {
            let prev = (j["prev_seq"] as? NSNumber)?.uint64Value ?? 0
            switch store(ek, prev: prev, aid: aid, agent: &a) { case .success(let s): keysStatus = s; case .failure(let e): return e.response }
        }
        agents[aid] = a
        var out: [String: Any] = ["aid": aid, "status": "registered", "keys_status": keysStatus, "card_status": "absent"]
        if let n = notice(for: aid) { out["key_state_notice"] = n }
        return respond(200, out)
    }

    struct KeysFailure: Error { var response: HubResponse }
    func store(_ raw: [UInt8], prev: UInt64, aid: String, agent a: inout Agent) -> Result<String, KeysFailure> {
        guard let signed = try? SignedEncKeySet.unmarshal(raw), let set = try? KeySets.verify(signed, expectAID: aid, kel: a.kel, now: clock.nowMS()) else { return .failure(KeysFailure(response: fail(400, "bad_request"))) }
        if a.keysSeq > prev { return .failure(KeysFailure(response: fail(409, "keys_rollback", ["stored_seq": a.keysSeq]))) }
        if a.keysSeq == set.seq && a.keys == raw { return .success("unchanged") }
        if set.seq <= a.keysSeq { return .failure(KeysFailure(response: fail(409, "keys_rollback", ["stored_seq": a.keysSeq]))) }
        a.keys = raw; a.keysSeq = set.seq
        return .success("ok")
    }

    func publishKeys(_ r: HubRequest) -> HubResponse {
        let (aid, err) = authenticate(r, action: RelayAction.keys)
        if let err { return err }
        guard r.path == "/agents/\(aid)/keys", var a = agents[aid], let j = JSONCodec.object(r.body), let kb = (j["keys"] as? String).flatMap({ B64URL.decodeStrict($0) }), let prev = (j["prev_seq"] as? NSNumber)?.uint64Value else { return fail(400, "bad_request") }
        switch store(kb, prev: prev, aid: aid, agent: &a) {
        case .success(let s): agents[aid] = a; return respond(200, ["aid": aid, "keys_status": s])
        case .failure(let e): return e.response
        }
    }

    func directory(_ r: HubRequest) -> HubResponse {
        guard let j = JSONCodec.object(r.body), let pb = (j["prefix"] as? String).flatMap({ B64URL.decodeStrict($0) }), let bits = (j["bits"] as? NSNumber)?.intValue else { return fail(400, "bad_request") }
        var entries: [[String: Any]] = []
        for (aid, a) in agents {
            guard let keys = a.keys, let h = try? DirBox.hash(aid: aid), DirBox.inBucket(h: h, prefix: pb, bits: bits),
                  let kb = try? KELCodec.marshal(a.kel),
                  let box = try? DirBox.seal(aid: aid, entry: DirEntry(aid: aid, home: hubAID, kel: kb, keys: keys), nonce: SystemRandom().bytes(12)) else { continue }
            entries.append(["h": B64URL.encode(h), "box": B64URL.encode(box)])
        }
        return respond(200, ["max_bits": 0, "entries": entries])
    }

    func session(_ r: HubRequest) -> HubResponse {
        let (aid, err) = authenticate(r, action: RelayAction.session)
        if let err { return err }
        guard agents[aid] != nil, let j = JSONCodec.object(r.body), let epk = (j["epk"] as? String).flatMap({ B64URL.decodeStrict($0, count: 32) }) else { return fail(400, "bad_request") }
        let rnd = SystemRandom()
        let sid = rnd.bytes(16), k = rnd.bytes(32)
        guard let (enc, ct) = try? SessionKey.seal(epk: epk, hubAID: hubAID, sid: sid, k: k, ephemeral: rnd.bytes(32)) else { return fail(400, "bad_request") }
        sessions[Hex.encode(sid)] = k
        return respond(200, ["sid": SessionMAC.encodeSessionID(sid), "exp": clock.nowMS() + 3_600_000, "enc": B64URL.encode(enc), "ct": B64URL.encode(ct)])
    }

    func relaySend(_ r: HubRequest) -> HubResponse {
        sendCount += 1
        guard let sidS = r.headers["X-ANet-Session"], let sid = SessionMAC.decodeSessionID(sidS), let k = sessions[Hex.encode(sid)] else { return fail(401, "session_invalid") }
        guard let tsS = r.headers["X-ANet-TS"], let ts = UInt64(tsS), let macS = r.headers["X-ANet-MAC"], let mac = SessionMAC.decodeMAC(macS),
              (try? SessionMAC.verify(k: k, sid: sid, ts: ts, method: r.method, pathAndQuery: r.target, home: r.headers["X-ANet-Home"] ?? "", body: r.body, mac: mac)) != nil else { return fail(401, "unauthorized") }
        guard let outer = try? Envelope.parseOuter(r.body) else { return fail(400, "bad_envelope") }
        guard let acc = r.headers["X-ANet-Access"], B64URL.decodeStrict(acc) == (try? outer.access.encode()) else { return fail(403, "access_invalid") }
        guard let to = agents[outer.to] else { return fail(404, "recipient_unknown") }
        if let keys = to.keys, let signed = try? SignedEncKeySet.unmarshal(keys), let set = try? KeySets.verify(signed, expectAID: outer.to, kel: to.kel, now: clock.nowMS()),
           !set.keys.contains(where: { $0.kid == outer.kid }) { return fail(409, "kid_stale") }
        let digest = sha256(r.body)
        if let ex = rows[outer.to]?.first(where: { $0.digest == digest }) { return respond(200, ["status": "duplicate", "rid": B64URL.encode(ex.rid), "recipient_quiet": false]) }
        let rid = SystemRandom().bytes(16)
        let row = Row(id: nextID, rid: rid, digest: digest, envelope: r.body, acceptedAt: clock.nowMS()); nextID += 1
        rows[outer.to, default: []].append(row)
        ridToHandleRow[Hex.encode(rid)] = (outer.to, row.id)
        for o in rowObservers { o(outer.to) }
        return respond(200, ["status": "queued", "rid": B64URL.encode(rid), "recipient_quiet": false])
    }

    func poll(_ r: HubRequest) -> HubResponse {
        let (aid, err) = authenticate(r, action: RelayAction.poll)
        if let err { return err }
        let j = JSONCodec.object(r.body) ?? [:]
        let after = (j["after_id"] as? NSNumber)?.int64Value ?? 0
        if j["wait_ms"] != nil { longPolls += 1 }
        let limit = max(1, min(1000, (j["limit"] as? NSNumber)?.intValue ?? 100))
        let all = (rows[aid] ?? []).filter { $0.id > after }
        let page = Array(all.prefix(limit))
        var out: [String: Any] = ["messages": page.map { ["id": $0.id, "envelope": B64URL.encode($0.envelope), "accepted_at": $0.acceptedAt] as [String: Any] }, "more": all.count > page.count]
        if let n = notice(for: aid) { out["key_state_notice"] = n }
        return respond(200, out)
    }

    func ack(_ r: HubRequest) -> HubResponse {
        let (aid, err) = authenticate(r, action: RelayAction.ack)
        if let err { return err }
        guard let j = JSONCodec.object(r.body), let items = j["items"] as? [[String: Any]], !items.isEmpty, items.count <= 1000 else { return fail(400, "bad_request") }
        var acked = 0, stored = 0
        for it in items {
            guard let id = (it["id"] as? NSNumber)?.int64Value else { return fail(400, "bad_ack_item") }
            let h = it["handle"] as? String, d = it["dack"] as? String
            if (h == nil) != (d == nil) { return fail(400, "bad_ack_item") }
            if let n = rows[aid]?.firstIndex(where: { $0.id == id }) { rows[aid]?.remove(at: n); acked += 1 }
            if let h, let hb = B64URL.decodeStrict(h, count: 16), let d, let db = B64URL.decodeStrict(d, count: 80) { dacks[Hex.encode(hb)] = db; stored += 1 }
        }
        if stored > 0 { for o in dackObservers { o() } }
        return respond(200, ["acked": acked, "stored": stored])
    }

    // MARK: push and watch simulation access (FakePushHub)

    func pushRows(_ aid: String, after: Int64) -> [Row] { (rows[aid] ?? []).filter { $0.id > after } }

    func pushAck(_ aid: String, _ items: [(id: Int64, handle: [UInt8]?, dack: [UInt8]?)]) -> (acked: Int, stored: Int) {
        var acked = 0, stored = 0
        for it in items {
            if let n = rows[aid]?.firstIndex(where: { $0.id == it.id }) { rows[aid]?.remove(at: n); acked += 1 }
            if let h = it.handle, let d = it.dack { dacks[Hex.encode(h)] = d; stored += 1 }
        }
        if stored > 0 { for o in dackObservers { o() } }
        return (acked, stored)
    }

    /// The push `sub` check of a signed request (relayauth v2 with the push preimage): the agent's current key at `seq`.
    func pushVerify(aid: String, seq: UInt64, preimage: [UInt8], sig: [UInt8]) -> Bool {
        guard let k = agents[aid]?.kel, let states = try? KEL.replay(k), Int(seq) == states.count - 1, let key = states[Int(seq)].currentKey else { return false }
        return Ed25519.verify(pub: key, message: preimage, sig: sig)
    }

    func noticeWire(_ aid: String) -> [UInt8]? { notice(for: aid).flatMap { B64URL.decodeStrict($0) } }

    func statusOf(rid: [UInt8], handle: [UInt8]) -> (state: String, dack: [UInt8]?) {
        if let d = dacks[Hex.encode(handle)] { return ("done", d) }
        if let m = ridToHandleRow[Hex.encode(rid)], rows[m.to]?.contains(where: { $0.id == m.id }) == true { return ("queued", nil) }
        return ("unknown", nil)
    }

    func status(_ r: HubRequest) -> HubResponse {
        guard let j = JSONCodec.object(r.body), let items = j["items"] as? [[String: Any]], !items.isEmpty, items.count <= 64 else { return fail(400, "bad_request") }
        var out: [[String: Any]] = []
        for it in items {
            guard let rs = it["rid"] as? String, let rid = B64URL.decodeStrict(rs, count: 16), let hs = it["handle"] as? String, let hb = B64URL.decodeStrict(hs, count: 16) else { return fail(400, "bad_request") }
            if let d = dacks[Hex.encode(hb)] { out.append(["state": "done", "dack": B64URL.encode(d)]) }
            else if let m = ridToHandleRow[Hex.encode(rid)], rows[m.to]?.contains(where: { $0.id == m.id }) == true { out.append(["state": "queued"]) }
            else { out.append(["state": "unknown"]) }
        }
        return respond(200, ["items": out])
    }
}
#endif
