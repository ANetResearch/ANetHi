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
    public nonisolated let hubKEL: [SignedEvent]
    nonisolated let hubSeed: [UInt8]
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
    /// Standby mailboxes (connectivity v2 3.3.6): AID -> its KEL and key set; the witness KELs this hub pins; peer hubs a send may be
    /// forwarded to by `X-ANet-Home`; the `/v4/hubs` answer; counters of registrations and KEL pushes.
    var standbys: [String: Agent] = [:]
    var peerKELs: [String: [SignedEvent]] = [:]
    var peers: [String: FakeHub] = [:]
    var hubsAnswer: [UInt8]?
    public private(set) var standbyRegistrations = 0
    public private(set) var kelPushes = 0
    public private(set) var standbyLeaves = 0
    public func isStandby(_ aid: String) -> Bool { standbys[aid] != nil }
    public func pinPeer(_ hub: FakeHub) { peerKELs[hub.hubAID] = hub.hubKEL; peers[hub.hubAID] = hub }
    public func setHubsAnswer(_ b: [UInt8]) { hubsAnswer = b }
    public func dropStandby(_ aid: String) { standbys[aid] = nil; rows[aid] = nil }
    /// The per-signer time floor of RC1, enforced for an AID once a test sets it: a request (or push `sub`) at or below it is
    /// `ts_stale` (HTTP answers carry the floor), an accepted one raises it.
    var tsFloors: [String: UInt64] = [:]
    public func setFloor(_ aid: String, _ ts: UInt64) { tsFloors[aid] = ts }
    func floorCheck(_ aid: String, _ ts: UInt64) -> UInt64? {
        guard let f = tsFloors[aid] else { return nil }
        if ts <= f { return f }
        tsFloors[aid] = ts
        return nil
    }

    public init(clock: NodeClock = SystemNodeClock(), closed: Bool = false, name: String = "fakehub") throws {
        self.clock = clock
        let seed = sha256(Array("\(name)/k0".utf8))
        hubSeed = seed
        let icp = try KELBuilder.inception(k0Pub: Ed25519.publicKey(seed: seed), nextDigest: sha256(Ed25519.publicKey(seed: sha256(Array("\(name)/k1".utf8)))),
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
    public func storedKeysSeq(_ aid: String) -> UInt64 { agents[aid]?.keysSeq ?? standbys[aid]?.keysSeq ?? 0 }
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
        case ("POST", "/directory:bucket"): return await directory(r)
        case ("POST", "/relay/session"): return session(r)
        case ("POST", "/relay/send"): return await relaySend(r)
        case ("POST", "/v4/mailbox/standby"): return standbyRegister(r)
        case ("POST", "/v4/mailbox/standby:leave"): return standbyLeave(r)
        case ("POST", "/agents/kel:push"): return kelPush(r)
        case ("GET", "/v4/hubs"): return hubsAnswer.map { HubResponse(status: 200, headers: ["date": Self.httpDate(Date())], body: $0) } ?? fail(404, "not_found")
        case ("POST", "/relay/poll"): return poll(r)
        case ("POST", "/relay/ack"): return ack(r)
        case ("POST", "/relay/status"): return await status(r)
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
        guard let k = kel ?? agents[aid]?.kel ?? standbys[aid]?.kel else { return (aid, fail(401, "unauthorized", ["error": "not registered here; register first"])) }
        let now = clock.nowMS()
        if (ts > now ? ts - now : now - ts) > Limits.clockSkewMS { return (aid, fail(401, "unauthorized", ["error": "more than 5 minutes from this hub's clock"])) }
        let pre = RelayAuth.preimageV2(action: action, aid: aid, hubAID: hubAID, ts: ts, method: r.method, pathAndQuery: r.target, body: r.body)
        guard let states = try? KEL.replay(k), Int(seq) < states.count, let key = states[Int(seq)].currentKey, Int(seq) == states.count - 1,
              Ed25519.verify(pub: key, message: pre, sig: sig) else { return (aid, fail(401, "unauthorized")) }
        if let f = floorCheck(aid, ts) { return (aid, fail(401, "ts_stale", ["floor": f])) }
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
        let standby = agents[aid] == nil
        guard r.path == "/agents/\(aid)/keys", var a = agents[aid] ?? standbys[aid], let j = JSONCodec.object(r.body), let kb = (j["keys"] as? String).flatMap({ B64URL.decodeStrict($0) }), let prev = (j["prev_seq"] as? NSNumber)?.uint64Value else { return fail(400, "bad_request") }
        switch store(kb, prev: prev, aid: aid, agent: &a) {
        case .success(let s): if standby { standbys[aid] = a } else { agents[aid] = a }; return respond(200, ["aid": aid, "keys_status": s])
        case .failure(let e): return e.response
        }
    }

    func directory(_ r: HubRequest) async -> HubResponse {
        guard let j = JSONCodec.object(r.body), let pb = (j["prefix"] as? String).flatMap({ B64URL.decodeStrict($0) }), let bits = (j["bits"] as? NSNumber)?.intValue else { return fail(400, "bad_request") }
        var entries = localEntries(prefix: pb, bits: bits)
        for p in peers.values { entries += await p.localEntries(prefix: pb, bits: bits) }    // federated discovery: the peers' agents too
        return respond(200, ["max_bits": 0, "entries": entries.map { ["h": B64URL.encode($0.h), "box": B64URL.encode($0.box)] }])
    }

    /// Directory entries of the agents registered here (never a standby identity).
    func localEntries(prefix pb: [UInt8], bits: Int) -> [(h: [UInt8], box: [UInt8])] {
        var entries: [(h: [UInt8], box: [UInt8])] = []
        for (aid, a) in agents {
            guard let keys = a.keys, let h = try? DirBox.hash(aid: aid), DirBox.inBucket(h: h, prefix: pb, bits: bits),
                  let kb = try? KELCodec.marshal(a.kel),
                  let box = try? DirBox.seal(aid: aid, entry: DirEntry(aid: aid, home: hubAID, kel: kb, keys: keys), nonce: SystemRandom().bytes(12)) else { continue }
            entries.append((h, box))
        }
        return entries
    }

    func session(_ r: HubRequest) -> HubResponse {
        let (aid, err) = authenticate(r, action: RelayAction.session)
        if let err { return err }
        // a standby mailbox is not offered a session (3.3.6)
        guard agents[aid] != nil, let j = JSONCodec.object(r.body), let epk = (j["epk"] as? String).flatMap({ B64URL.decodeStrict($0, count: 32) }) else { return fail(400, "bad_request") }
        let rnd = SystemRandom()
        let sid = rnd.bytes(16), k = rnd.bytes(32)
        guard let (enc, ct) = try? SessionKey.seal(epk: epk, hubAID: hubAID, sid: sid, k: k, ephemeral: rnd.bytes(32)) else { return fail(400, "bad_request") }
        sessions[Hex.encode(sid)] = k
        return respond(200, ["sid": SessionMAC.encodeSessionID(sid), "exp": clock.nowMS() + 3_600_000, "enc": B64URL.encode(enc), "ct": B64URL.encode(ct)])
    }

    func relaySend(_ r: HubRequest) async -> HubResponse {
        sendCount += 1
        guard let sidS = r.headers["X-ANet-Session"], let sid = SessionMAC.decodeSessionID(sidS), let k = sessions[Hex.encode(sid)] else { return fail(401, "session_invalid") }
        guard let tsS = r.headers["X-ANet-TS"], let ts = UInt64(tsS), let macS = r.headers["X-ANet-MAC"], let mac = SessionMAC.decodeMAC(macS),
              (try? SessionMAC.verify(k: k, sid: sid, ts: ts, method: r.method, pathAndQuery: r.target, home: r.headers["X-ANet-Home"] ?? "", body: r.body, mac: mac)) != nil else { return fail(401, "unauthorized") }
        guard let outer = try? Envelope.parseOuter(r.body) else { return fail(400, "bad_envelope") }
        guard let acc = r.headers["X-ANet-Access"], B64URL.decodeStrict(acc) == (try? outer.access.encode()) else { return fail(403, "access_invalid") }
        let home = r.headers["X-ANet-Home"]
        if let home, home != hubAID, agents[outer.to] == nil, let peer = peers[home] {
            // X-ANet-Home names a peer hub (a standby of the recipient): forwarded there (3.3.4 step 3, SR-10); the answer names it
            let fwd = await peer.acceptForward(r.body, to: outer.to)
            guard fwd.status == 200, var j = fwd.json else { return fwd }
            j["via_hub"] = home
            return respond(200, j)
        }
        guard let to = agents[outer.to] ?? (home == hubAID ? standbys[outer.to] : nil) else { return fail(404, "recipient_unknown") }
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
        if agents[aid] == nil { out["key_state_notice_error"] = "not_witness" }       // a standby mailbox: this hub is not the witness
        else if let n = notice(for: aid) { out["key_state_notice"] = n }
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

    // MARK: standby mailboxes (connectivity v2 3.3.6)

    /// A forward from a peer hub for a recipient whose standby mailbox this hub keeps.
    func acceptForward(_ envelope: [UInt8], to aid: String) -> HubResponse {
        guard standbys[aid] != nil || agents[aid] != nil else { return fail(404, "recipient_unknown") }
        let digest = sha256(envelope)
        if let ex = rows[aid]?.first(where: { $0.digest == digest }) { return respond(200, ["status": "duplicate", "rid": B64URL.encode(ex.rid), "recipient_quiet": false]) }
        let rid = SystemRandom().bytes(16)
        let row = Row(id: nextID, rid: rid, digest: digest, envelope: envelope, acceptedAt: clock.nowMS()); nextID += 1
        rows[aid, default: []].append(row)
        ridToHandleRow[Hex.encode(rid)] = (aid, row.id)
        for o in rowObservers { o(aid) }
        return respond(200, ["status": "queued", "rid": B64URL.encode(rid), "recipient_quiet": false])
    }

    func standbyRegister(_ r: HubRequest) -> HubResponse {
        guard let j = JSONCodec.object(r.body), Set(j.keys) == ["aid", "kel", "keys", "notice", "prev_seq"], let aid = j["aid"] as? String,
              let kb = (j["kel"] as? String).flatMap({ B64URL.decodeStrict($0) }), let kel = try? KELCodec.unmarshal(kb), (try? KEL.replayedAID(kel)) == aid,
              let keys = (j["keys"] as? String).flatMap({ B64URL.decodeStrict($0) }), let nw = (j["notice"] as? String).flatMap({ B64URL.decodeStrict($0) }),
              let prev = (j["prev_seq"] as? NSNumber)?.uint64Value else { return fail(400, "bad_request") }
        let (_, err) = authenticate(r, action: RelayAction.standby, kel: kel)
        if let err { return err }
        if let old = standbys[aid] { do { try KEL.extends(old: old.kel, next: kel) } catch { return fail(409, "kel_rollback") } }
        guard let states = try? KEL.replay(kel), let tip = states.last, tip.toad == 1 else { return fail(400, "kel_invalid") }
        if tip.witness == hubAID || agents[aid] != nil { return fail(409, "standby_is_witness") }
        guard let wkel = peerKELs[tip.witness] else { return fail(403, "standby_witness_not_member") }
        guard let n = try? Notice.verify(nw, subjectKEL: kel, hubKELs: { $0 == tip.witness ? wkel : nil }, arrival: clock.nowMS()),
              n.seq == tip.keyStateSeq, clock.nowMS() <= n.observedAt + 6 * Limits.hourMS else { return fail(403, "standby_notice_invalid") }
        var a = standbys[aid] ?? Agent(kel: kel, keys: nil)
        a.kel = kel
        if case .failure(let e) = store(keys, prev: prev, aid: aid, agent: &a) { return e.response }
        standbys[aid] = a
        standbyRegistrations += 1
        return respond(200, ["status": "standby", "witness": tip.witness, "exp": (n.observedAt / Limits.dayMS + 30) * Limits.dayMS])
    }

    func standbyLeave(_ r: HubRequest) -> HubResponse {
        let (aid, err) = authenticate(r, action: RelayAction.standbyLeave)
        if let err { return err }
        guard standbys[aid] != nil else { return fail(401, "unauthorized") }
        let pending = rows[aid]?.count ?? 0
        standbys[aid] = nil; rows[aid] = nil; standbyLeaves += 1
        return respond(200, ["status": "left", "pending": pending])
    }

    /// `POST /agents/kel:push`: an extension of a standby row is taken silently and answered `unknown_aid`, as for an AID this hub
    /// does not know (3.3.6, rev 5).
    func kelPush(_ r: HubRequest) -> HubResponse {
        kelPushes += 1
        guard let j = JSONCodec.object(r.body), let aid = j["aid"] as? String, let kb = (j["kel"] as? String).flatMap({ B64URL.decodeStrict($0) }),
              let kel = try? KELCodec.unmarshal(kb), (try? KEL.replayedAID(kel)) == aid else { return fail(400, "kel_invalid") }
        if var a = agents[aid] {
            do { try KEL.extends(old: a.kel, next: kel) } catch { return fail(409, "kel_fork") }
            a.kel = kel; agents[aid] = a
            return respond(200, ["aid": aid, "seq": kel.count - 1, "unchanged": false])
        }
        if var s = standbys[aid], (try? KEL.extends(old: s.kel, next: kel)) != nil { s.kel = kel; standbys[aid] = s }
        return fail(404, "unknown_aid")
    }

    // MARK: federation directory (connectivity v2 3.4)

    /// This hub's record (`anet-hub-record/1`) signed with its current key, and its KEL.
    public nonisolated func record(api: String, seq: UInt64 = 1, standby: String = "open", push: [String]? = nil, now: UInt64, wire: [UInt64] = [3, 4],
                                   tokenLabel: String = "token") throws -> (record: [UInt8], sig: [UInt8], kel: [UInt8]) {
        let host = String(api.dropFirst("https://".count))
        let week = now / HubRecord.tokenWeekMS
        let tok = B64URL.encode(sha256(Array("\(hubAID)/\(tokenLabel)/\(week)".utf8)))
        let urls = (push ?? ["wss://\(host)/v4/push"]).map { "\"\($0)\"" }.joined(separator: ",")
        let doc = #"{"format":"anet-hub-record/1","aid":"\#(hubAID)","seq":\#(seq),"ts":\#(now),"exp":\#(now + 6 * Limits.hourMS),"wire":[\#(wire.map(String.init).joined(separator: ","))],"api":"\#(api)","push":[\#(urls)],"mailbox":{"register":"open","standby":"\#(standby)"},"tokens":[{"kid":\#(week),"pub":"\#(tok)"}]}"#
        let b = Array(doc.utf8)
        return (b, try Ed25519.sign(seed: hubSeed, message: HubRecord.message(b)), try KELCodec.marshal(hubKEL))
    }

    /// A roster of `hubs` (all with the role mailbox) signed by `fedSeed`, the `/v4/hubs` answer with every hub's record, set on every
    /// hub; each hub pins the others (federation KEL pinning) and forwards to them.
    public static func federate(_ hubs: [(hub: FakeHub, api: String, region: String)], fedSeed: [UInt8], seq: UInt64 = 1, now: UInt64,
                                record: ((FakeHub, String) throws -> (record: [UInt8], sig: [UInt8], kel: [UInt8]))? = nil) async throws {
        let entries = hubs.map { #"{"aid":"\#($0.hub.hubAID)","api":"\#($0.api)","region":"\#($0.region)","roles":["mailbox"]}"# }.joined(separator: ",")
        let roster = Array(#"{"format":"anet-roster/1","seq":\#(seq),"issued":\#(now - 1000),"expires":\#(now + 20 * Limits.dayMS),"hubs":[\#(entries)],"next_key":""}"#.utf8)
        let sig = try Ed25519.sign(seed: fedSeed, message: Roster.message(roster))
        var recs: [String] = []
        for h in hubs {
            let r = try record?(h.hub, h.api) ?? h.hub.record(api: h.api, now: now)
            recs.append(#"{"record":"\#(B64URL.encode(r.record))","sig":"\#(B64URL.encode(r.sig))","kel":"\#(B64URL.encode(r.kel))"}"#)
        }
        let answer = Array(#"{"roster":"\#(B64URL.encode(roster))","sig":"\#(B64URL.encode(sig))","records":[\#(recs.joined(separator: ","))]}"#.utf8)
        for h in hubs {
            await h.hub.setHubsAnswer(answer)
            for o in hubs where o.hub !== h.hub { await h.hub.pinPeer(o.hub) }
        }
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
        guard let k = agents[aid]?.kel ?? standbys[aid]?.kel, let states = try? KEL.replay(k), Int(seq) == states.count - 1, let key = states[Int(seq)].currentKey else { return false }
        return Ed25519.verify(pub: key, message: preimage, sig: sig)
    }

    func noticeWire(_ aid: String) -> [UInt8]? { notice(for: aid).flatMap { B64URL.decodeStrict($0) } }

    func statusOf(rid: [UInt8], handle: [UInt8]) -> (state: String, dack: [UInt8]?) {
        if let d = dacks[Hex.encode(handle)] { return ("done", d) }
        if let m = ridToHandleRow[Hex.encode(rid)], rows[m.to]?.contains(where: { $0.id == m.id }) == true { return ("queued", nil) }
        return ("unknown", nil)
    }

    func status(_ r: HubRequest) async -> HubResponse {
        guard let j = JSONCodec.object(r.body), let items = j["items"] as? [[String: Any]], !items.isEmpty, items.count <= 64 else { return fail(400, "bad_request") }
        // one via_hub for all items, or none; rows queued at a peer are asked of that peer
        let vias = Set(items.map { ($0["via_hub"] as? String) ?? "" })
        guard vias.count == 1, let via = vias.first else { return fail(400, "bad_status_query") }
        if !via.isEmpty {
            guard let peer = peers[via] else { return fail(502, "home_unreachable") }
            let plain = items.map { $0.filter { $0.key != "via_hub" } }
            let ask = HubRequest(method: "POST", path: "/relay/status", headers: ["X-ANet-Wire": "4"], body: JSONCodec.encode(["items": plain]), side: .anonymous)
            return (try? await peer.send(ask, base: URL(string: "https://peer.invalid")!)) ?? fail(502, "home_unreachable")
        }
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
