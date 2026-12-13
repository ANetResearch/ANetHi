import Foundation
import ANetWire

// Joining a hub (Doc10 5.1-5.3, Doc11 3.1): pin, probe (check_only), regpow if asked, witness rot, register with the key set, adopt.

enum JoinAnswer: Equatable {
    case ok
    case admissionRequired
    case powRequired(seed: [UInt8], bits: Int)
    case clockSkew(String)
    case quota(retryAfter: TimeInterval?)
    case keysRollback(storedSeq: UInt64)
    case transient(String)
    case refused(String)
}

extension ANetNode {
    static func classifyJoin(_ r: HubResponse) -> JoinAnswer {
        if (200..<300).contains(r.status) { return .ok }
        let code = JSONCodec.reason(r.body)
        if r.status == 426 { return .refused("wire_too_old") }
        if r.status >= 500 { return .transient(code.isEmpty ? "hub_error" : code) }
        if r.status == 429 { return code == "registration_quota" ? .quota(retryAfter: r.retryAfter) : .transient(code.isEmpty ? "busy" : code) }
        switch code {
        case "admission_required": return .admissionRequired
        case "pow_required":
            if let c = r.json?["challenge"] as? [String: Any], let seedS = c["seed"] as? String, let seed = B64URL.decodeStrict(seedS, count: 32),
               let bits = (c["bits"] as? NSNumber)?.intValue, bits >= 1, bits <= RegPow.bits { return .powRequired(seed: seed, bits: bits) }
            return .refused("pow_required")
        case "kel_ts_out_of_window", "ts_stale": return .clockSkew(code)
        case "unauthorized" where (r.json?["error"] as? String ?? "").contains("5 minutes"): return .clockSkew(code)
        case "replayed": return .transient(code)
        case "keys_rollback": return .keysRollback(storedSeq: (r.json?["stored_seq"] as? NSNumber)?.uint64Value ?? 0)
        default: return .refused(code.isEmpty ? "hub_refused" : code)
        }
    }

    // MARK: pin

    /// GET /hub/identity: pin the hub's AID and KEL (Doc10 5.1 step 1). A later KEL must extend the pinned one; a fork is refused.
    func pinHub() async throws {
        guard let hub, hubURL != nil else { throw NodeError.notConfigured }
        setState(.joining(.pinHub))
        let resp: HubResponse
        do { resp = try await hub.anonymous(method: "GET", path: "/hub/identity").ok() }
        catch let e as HubTransportError { throw NodeError.network("\(e)") }
        guard let j = resp.json, let aid = j["aid"] as? String, AID.isValid(aid), let ks = j["kel"] as? String, let kb = B64URL.decodeStrict(ks),
              (j["wire"] as? NSNumber)?.intValue == Limits.wireVersion else { throw NodeError.hubPinMismatch("identity answer") }
        let events: [SignedEvent]
        do { events = try Envelope.parseKEL(kb) } catch { throw NodeError.hubPinMismatch("hub KEL does not parse") }
        guard let states = try? KEL.replay(events), let tip = states.last, tip.aid == aid, tip.toad == 0 else { throw NodeError.hubPinMismatch("hub KEL") }
        let expected = expectedHubAID ?? store.kvText("hub_aid_expected")
        if let expected, expected != aid { throw NodeError.hubPinMismatch("expected hub AID differs") }
        if let pinned = hubAID, pinned != aid { throw NodeError.hubPinMismatch("hub AID changed") }
        var use = events
        if !hubKEL.isEmpty {
            do { use = try KEL.merge(stored: hubKEL, incoming: events, now: now).use } catch { throw NodeError.hubPinMismatch("hub KEL forked") }
        }
        let dirBits = UInt64(max(0, (j["dir_max_bits"] as? NSNumber)?.intValue ?? 0))
        try store.db.transaction {
            try store.kvSet("hub_aid", aid)
            try store.kvSet("hub_kel", try KELCodec.marshal(use))
            try store.kvSet("dir_max_bits", dirBits)
            if let e = expectedHubAID { try store.kvSet("hub_aid_expected", e) }
        }
        hubAID = aid; hubKEL = use
        dirMaxBits = Int(dirBits)
        await hub.setHubAID(aid)
        await checkClock()
    }

    // MARK: notice

    /// Verify and keep a witness notice about our own tip (spec 2.5). The newest valid one wins.
    @discardableResult
    func storeNotice(_ b64: String?) -> Bool {
        guard let s = b64, let wire = B64URL.decodeStrict(s), let hubAID else { return false }
        let hk = hubKEL
        do {
            let body = try Notice.verify(wire, subjectKEL: ident.kel, hubKELs: { $0 == hubAID ? hk : nil }, arrival: now)
            if let old = store.kvInt("notice_at"), old > body.observedAt { return true }
            try store.kvSet("notice", wire)
            try store.kvSet("notice_at", body.observedAt)
            try? store.kvDelete("notice_error")
            return true
        } catch {
            try? store.kvSet("notice_error", "\(error)")
            return false
        }
    }

    // MARK: key set

    /// Builds and signs the key set. `enc_seq` is persisted before the set is used (it may never go back, Doc10 6.1).
    func buildKeySet(signer: Signer, storedSeq: UInt64? = nil) throws -> (signed: SignedEncKeySet, prev: UInt64, validThrough: UInt64) {
        guard let aid = ident.aid else { throw NodeError.identityKeysMissing }
        let last = max(store.kvInt("enc_seq") ?? 0, storedSeq ?? 0)
        let seq = KeySets.nextSeq(now: now, last: last)
        try store.kvSet("enc_seq", seq)
        let r = try ring.signedSet(aid: aid, now: now, seq: seq, signer: signer)
        ringCache = [:]
        return (r.signed, last, r.validThrough)
    }

    /// Keeps the set the home hub took, with its seq and the `prev_seq` it was published under: a standby hub receives the same
    /// publication (connectivity v2 3.3.4, SR-11).
    func recordPublished(_ signed: SignedEncKeySet, validThrough: UInt64, prev: UInt64) throws {
        try store.kvSet("own_keyset", try signed.marshal())
        try store.kvSet("own_keyset_prev", prev)
        if let set = try? KeySets.verify(signed, expectAID: ident.aid ?? "", kel: ident.kel, now: now) { try store.kvSet("own_keyset_seq", set.seq) }
        try store.kvSet("keys_published_at", now)
        try store.kvSet("keys_valid_through", validThrough)
    }

    /// POST /agents/{aid}/keys; on 409 keys_rollback re-sign above the hub's `stored_seq` and publish once more (Doc10 6.2, I8).
    /// `storedSeq`: a seq some mailbox hub already holds (a standby's `keys_rollback`), signed above from the start.
    func publishKeys(signer: Signer, storedSeq start: UInt64? = nil) async throws {
        guard let hub, let aid = ident.aid else { throw NodeError.notConfigured }
        var storedSeq: UInt64? = start
        for attempt in 0..<2 {
            let (signed, prev, valid) = try buildKeySet(signer: signer, storedSeq: storedSeq)
            let body: [String: Any] = ["keys": B64URL.encode(try signed.marshal()), "prev_seq": prev]
            let r = try await hub.signedJSON(action: RelayAction.keys, path: "/agents/\(aid)/keys", json: JSONBody(body), signer: signer)
            switch Self.classifyJoin(r) {
            case .ok:
                try recordPublished(signed, validThrough: valid, prev: prev)
                return
            case .keysRollback(let s) where attempt == 0: storedSeq = s
            case .clockSkew: throw NodeError.clockSkew
            case let a: throw NodeError.hub(reason: "\(a)", status: r.status)
            }
        }
    }

    /// Republish when the last publication is older than 6 days (the set covers 14, spec 2.5 asks for 7), so a phone that wakes
    /// after a long sleep refreshes before anything else.
    func republishKeysIfNeeded() async {
        guard let published = store.kvInt("keys_published_at"), now > published + 6 * Limits.dayMS else { return }
        do { try await publishKeys(signer: ident.currentSigner()) } catch { /* retried at the next drain */ }
    }

    // MARK: join

    /// One join attempt. Returns true when the node is registered and may poll.
    func runJoin(deadline: Date) async -> Bool {
        guard let hub, hubURL != nil else { setState(.notSetUp); return false }
        do {
            if hubAID == nil || hubKEL.isEmpty { try await pinHub() }
            guard let hubAID else { return false }
            let aid = try ensureIdentity()
            var kel = ident.kel
            var signer: Signer
            var rot: SignedEvent?
            let witnessed = ident.isWitnessed && ident.witness == hubAID
            if ident.isWitnessed && !witnessed { setState(.failed(code: "witness_other_hub")); return false }

            if !witnessed {
                // 2. probe: would the hub take this AID? (icp only, no key set, signed by k0 at seq 0). Skipped when a witness rot is already
                // pending: the hub may hold [icp, rot1] from an interrupted join, and it would refuse the shorter KEL as kel_rollback. Registering
                // [icp, rot1] again is idempotent there.
                var pow: (seed: [UInt8], nonce: [UInt8])?
                if store.kvGet("pending_rot") == nil {
                setState(.joining(.probe))
                for _ in 0..<2 {
                    var body: [String: Any] = ["aid": aid, "kel": B64URL.encode(try KELCodec.marshal(kel)), "check_only": true]
                    if let p = pow { body["pow"] = ["seed": B64URL.encode(p.seed), "nonce": B64URL.encode(p.nonce)] }
                    let r = try await hub.signedJSON(action: RelayAction.register, path: "/register", json: JSONBody(body), signer: try ident.currentSigner())
                    switch Self.classifyJoin(r) {
                    case .ok: break
                    case .admissionRequired: setState(.awaitingAdmission); return false
                    case .powRequired(let seed, let bits):
                        if pow != nil { setState(.failed(code: "pow_required")); return false }
                        setState(.joining(.solvePow))
                        pow = (seed, try await RegPow.solve(hubAID: hubAID, aid: aid, seed: seed, want: bits))
                        try? store.kvSet("pow_solved_bits", UInt64(bits))
                        continue
                    case .clockSkew: await checkClock(); setState(.clockSkew(seconds: Int(((await hub.dateOffsetMS) ?? 0) / 1000))); return false
                    case .quota, .transient: setState(.offline(since: Date())); return false
                    case .refused(let c) where c == "kel_rollback" || c == "kel_invalid": break   // the hub holds a longer KEL: try [icp, rot1]
                    case .refused(let c): setState(.failed(code: c)); return false
                    case .keysRollback: setState(.failed(code: "keys_rollback")); return false
                    }
                    break
                }
                }
                // 3. the witness rot, prepared once and kept until the hub has it (rebuilt only when its time was refused)
                if let raw = store.kvGet("pending_rot"), let ev = try? KELCodec.unmarshal(raw).first { rot = ev }
                else {
                    let r = try ident.prepareWitnessRot(hubAID: hubAID, now: now)
                    try store.kvSet("pending_rot", try KELCodec.marshal([r]))
                    rot = r
                }
                kel = [kel[0], rot!]
                signer = try ident.rotSigner(aid: aid)
            } else {
                signer = try ident.currentSigner()
            }

            // 4. register with the key set
            setState(.joining(.register))
            var storedSeq: UInt64?
            var powProof: (seed: [UInt8], nonce: [UInt8])?
            var resp: HubResponse? = nil
            var published: (SignedEncKeySet, UInt64, UInt64)?
            for _ in 0..<3 {
                let (signed, prev, valid) = try buildKeySet(signer: signer, storedSeq: storedSeq)
                var body: [String: Any] = ["aid": aid, "name": store.kvText("node_name") ?? deviceName, "kel": B64URL.encode(try KELCodec.marshal(kel)),
                                           "enc_keys": B64URL.encode(try signed.marshal()), "prev_seq": prev]
                if let p = powProof { body["pow"] = ["seed": B64URL.encode(p.seed), "nonce": B64URL.encode(p.nonce)] }
                let r = try await hub.signedJSON(action: RelayAction.register, path: "/register", json: JSONBody(body), signer: signer, timeout: 20)
                switch Self.classifyJoin(r) {
                case .ok: resp = r; published = (signed, valid, prev)
                case .admissionRequired: setState(.awaitingAdmission); return false
                case .powRequired(let seed, let bits):
                    if powProof != nil { setState(.failed(code: "pow_required")); return false }
                    setState(.joining(.solvePow))
                    powProof = (seed, try await RegPow.solve(hubAID: hubAID, aid: aid, seed: seed, want: bits))
                    try? store.kvSet("pow_solved_bits", UInt64(bits))
                    setState(.joining(.register))
                    continue
                case .keysRollback(let s) where storedSeq == nil: storedSeq = s; continue
                case .clockSkew(let c):
                    if c == "kel_ts_out_of_window" { try? store.kvDelete("pending_rot") }
                    await checkClock(); setState(.clockSkew(seconds: Int(((await hub.dateOffsetMS) ?? 0) / 1000))); return false
                case .quota, .transient: setState(.offline(since: Date())); return false
                case .refused(let c): setState(.failed(code: c)); return false
                case .keysRollback: setState(.failed(code: "keys_rollback")); return false
                }
                break
            }
            guard let resp, let published, let j = resp.json else { setState(.failed(code: "register")); return false }

            // 5. adopt the rot, keep the notice and the key set
            if let rot { try ident.adoptRot(rot); try store.kvDelete("pending_rot") }
            storeNotice(j["key_state_notice"] as? String)
            let ks = j["keys_status"] as? String ?? ""
            try store.kvSet("registered_hub", hubAID)
            if ks == "ok" || ks == "unchanged" { try recordPublished(published.0, validThrough: published.1, prev: published.2) }
            else {
                setState(.joining(.publishKeys))
                try await publishKeys(signer: ident.currentSigner())
            }
            setState(.ready)
            await checkClock()
            return true
        } catch let e as HubTransportError {
            setState(.offline(since: Date())); _ = e; return false
        } catch let e as NodeError {
            switch e {
            case .network: setState(.offline(since: Date()))
            case .protectedDataUnavailable: break
            case .identityKeysMissing, .identityKeysMismatch: break          // state already set
            default: setState(.failed(code: "\(e)"))
            }
            return false
        } catch is CancellationError {
            return false
        } catch {
            setState(.failed(code: "join_error"))
            return false
        }
    }
}
