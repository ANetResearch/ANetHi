import Foundation
import ANetWire

// The receive pipeline (Doc10 7.7, spec 2.6): open and verify one mailbox row, decide its class (A accepted, P permanent refusal, T temporary),
// and describe its effects. `processRow` reads and decides; `apply` writes the effects and the row state in one transaction.

enum RxToken { case none, processed, refused(String) }
enum RxClass { case accepted, dropped, transient }

struct RxVerdict {
    var cls: RxClass
    var token: RxToken = .none
    var reason: String = ""
    var ack: AckKey?
    var opened = false
    var needsHandoff = false
    var held = false
    var effects: [@Sendable (NodeStore) throws -> Void] = []
    var events: [NodeEvent] = []
    /// An ANet Inbox's wake: who sent it and its counter (0 when it carries none that reads as one).
    var wake: (aid: String, n: UInt64)?

    static func noToken(_ reason: String) -> RxVerdict { RxVerdict(cls: .dropped, token: .none, reason: reason) }
    static func transient(_ reason: String, ack: AckKey?) -> RxVerdict { RxVerdict(cls: .transient, reason: reason, ack: ack, opened: ack != nil) }
    static func refuse(_ ack: AckKey, note: String, reason: String) -> RxVerdict { RxVerdict(cls: .dropped, token: .refused(note), reason: reason, ack: ack, opened: true) }
}

extension ANetNode {
    func ringMap() -> [[UInt8]: EncKeyPair] {
        let day = now / Limits.dayMS
        if ringDay == day, !ringCache.isEmpty { return ringCache }
        let all = (try? ring.all()) ?? []
        ringCache = Dictionary(all.map { ($0.pub.kid, $0) }, uniquingKeysWith: { a, _ in a })
        ringDay = day
        return ringCache
    }

    /// Decide one row. No writes.
    func processRow(hubID hid: Int64, arrival: UInt64, envelope env: [UInt8], attempts: Int, ringMap: [[UInt8]: EncKeyPair]) -> RxVerdict {
        let nowMS = now
        guard let selfAID = ident.aid else { return .noToken("no_identity") }
        guard let outer = try? Envelope.parseOuter(env) else { return .noToken("bad_envelope") }
        if outer.exp != nil { return .noToken("one_shot") }                    // never answered with a token (ENG-V6)
        let opened: OpenedEnvelope
        do { opened = try Envelope.open(env, selfAID: selfAID, ring: { ringMap[$0] }) }
        catch let f as OpenFailure {
            guard let ack = f.ackKey else { return .noToken(f.error.reason) }
            return .refuse(ack, note: NoteReason.badRequest, reason: f.error.reason)
        } catch let w as WireError { return .noToken(w.reason) }
        catch { return .noToken("open") }
        let ack = opened.ackKey, inner = opened.inner
        let final = attempts >= 19
        func refuse(_ note: String, _ reason: String) -> RxVerdict { .refuse(ack, note: note, reason: reason) }
        func later(_ reason: String) -> RxVerdict { final ? refuse(NoteReason.keyState, reason) : .transient(reason, ack: ack) }

        if env.count > 2 << 20 { return refuse(NoteReason.badRequest, "oversize") }
        // 4a: the keys each type must carry
        switch inner.type {
        case MessageType.delegate, MessageType.message, MessageType.status, MessageType.result:
            guard inner.kel != nil, inner.notices.count == 1, inner.keys != nil, !inner.ix.isEmpty else { return refuse(NoteReason.badRequest, "keys-missing") }
        case MessageType.peerCred:
            // grant-only (connectivity v2 4.2.3): verified like any message, acknowledged, the body ignored
            guard inner.kel != nil, inner.notices.count == 1 else { return refuse(NoteReason.badRequest, "keys-missing") }
        default: return refuse(NoteReason.badRequest, "unknown-type")
        }
        // 5: time window
        do { try Envelope.checkTime(inner, now: nowMS) }
        catch let w as WireError { return refuse(NoteReason.badRequest, w.reason) }
        catch { return refuse(NoteReason.badRequest, "time") }

        // 6: sender KEL against the stored one
        let from = inner.from
        let peer = store.peer(from)
        let merged: [SignedEvent]; let replaceKEL: Bool
        do { let m = try KEL.merge(stored: peer?.kel ?? [], incoming: opened.kel, now: nowMS); merged = m.use; replaceKEL = m.replace }
        catch let w as WireError { return refuse(w.reason == "kel-from-future" ? NoteReason.keyState : NoteReason.badRequest, w.reason) }
        catch { return refuse(NoteReason.badRequest, "kel") }
        // 6.5: the witness notice of the carried KEL, under the pinned KEL of this node's hub or the verified KEL of another roster hub
        // (held from its hub record, connectivity v2 3.4.3)
        let hk = hubKEL, haid = hubAID
        let rosterKEL: (String) -> [SignedEvent]? = { [self] aid in
            guard heldRoster()?.hub(aid) != nil else { return nil }
            let k = heldHubKEL(aid)
            return k.isEmpty ? nil : k
        }
        do { try Envelope.checkNotice(inner, kel: opened.kel, hubKELs: { $0 == haid ? hk : rosterKEL($0) }, arrival: arrival) }
        catch let w as WireError {
            if w.reason == "witness-unknown" { return later(w.reason) }
            return refuse(w.reason.hasPrefix("witness-") ? NoteReason.keyState : NoteReason.badRequest, w.reason)
        } catch { return refuse(NoteReason.badRequest, "notice") }
        // 7: signature under the merged KEL at the arrival
        do { try Envelope.verifyInnerSig(inner, preimage: opened.preimage, kel: merged, arrival: arrival) }
        catch let w as WireError {
            return refuse(w.reason == "revoked-key" || w.reason == "rotation-grace-expired" ? NoteReason.keyState : NoteReason.badRequest, w.reason)
        } catch { return refuse(NoteReason.badRequest, "sig") }

        // 8: attached key set (advisory), kept for known peers
        var keysBytes: [UInt8]?; var keysSeq: UInt64 = 0; var verifiedSet: EncKeySet?
        if let (signed, set) = try? Envelope.verifyInnerKeys(inner, kel: merged, now: nowMS) { keysBytes = (try? signed.marshal()); keysSeq = set.seq; verifiedSet = set }

        let keysB = keysBytes, keysS = keysSeq
        // 8.5: replay
        if (try? store.db.scalar("SELECT COUNT(*) FROM replay WHERE from_aid=? AND mid=?", [.text(from), .blob(inner.mid)])) ?? 0 > 0 {
            if inner.type == MessageType.delegate, let i = store.interaction(inner.ix), i.role == "provider", i.handedAt == nil { return later("duplicate-pending") }
            var v = RxVerdict(cls: .accepted, token: .processed, reason: "duplicate", ack: ack, opened: true)
            v.events = []
            return v
        }

        // common effects of an accepted message
        let mid = inner.mid, exp = inner.exp, ix = inner.ix, bodyBytes = inner.body, ts = inner.ts, type = inner.type
        let mergedBytes = (try? KELCodec.marshal(merged)) ?? []
        let known = peer != nil
        // A listed peer: on this identity's owner, trust or allow list and not refused (rule-5 holders, 4.2.3-4.2.4)
        let listed: Bool = {
            guard let p = peer, p.pairing != .refused else { return false }
            return InboundPolicy.decide(role: p.role, policy: policy) == .accept
        }()
        let grantFx = grantEffect(inner, kel: merged, verifiedKeys: verifiedSet, listed: listed, now: nowMS)
        var common: [@Sendable (NodeStore) throws -> Void] = [
            { st in try st.db.exec("INSERT OR IGNORE INTO replay(from_aid,mid,exp) VALUES(?,?,?)", [.text(from), .blob(mid), .u(exp)]) },
            { st in
                guard known else { return }
                try st.db.exec("UPDATE peer SET last_seen_at=?, kel=CASE WHEN ? THEN ? ELSE kel END WHERE aid=?", [.u(nowMS), .int(replaceKEL ? 1 : 0), .blob(mergedBytes), .text(from)])
                if let k = keysB { try st.db.exec("UPDATE peer SET keyset=?, keyset_seq=? WHERE aid=? AND keyset_seq<?", [.blob(k), .u(keysS), .text(from), .u(keysS)]) }
            },
        ]
        if let g = grantFx { common.append(g) }
        func accepted(_ extra: [@Sendable (NodeStore) throws -> Void], events: [NodeEvent] = [], handoff: Bool = false, held: Bool = false) -> RxVerdict {
            var v = RxVerdict(cls: .accepted, token: .processed, reason: "accepted", ack: ack, opened: true, needsHandoff: handoff, held: held)
            v.effects = common + extra
            v.events = events
            if known, let p = peer, p.pairing != .active, p.pairing != .refused {
                v.effects.append { st in try st.db.exec("UPDATE peer SET pairing='active' WHERE aid=? AND pairing IN ('invited','awaitingTrust')", [.text(from)]) }
                v.events.append(.pairing(aid: from, .active))
            }
            return v
        }
        let storeMessage: @Sendable (NodeStore) throws -> Void = { st in
            try st.db.exec("INSERT OR IGNORE INTO message(ix,mid,dir,kind,body,ts) VALUES(?,?,'in',?,?,?)", [.text(ix), .blob(mid), .text(type), .blob(bodyBytes), .u(ts)])
        }
        let existing = store.interaction(ix)

        switch inner.type {
        case MessageType.peerCred:
            // Sent only to holders in gate state yes, which are listed peers (4.2.3, N-14): anyone else is answered as an unknown
            // sender's message would be, with no replay row and no effect (security review F3).
            guard listed else {
                if case .refuse(let note) = InboundPolicy.decide(role: peer?.role, policy: policy) { return refuse(note, "peercred-not-listed") }
                return refuse(NoteReason.notAccepting, "peercred-not-listed")
            }
            var v = RxVerdict(cls: .accepted, token: .processed, reason: "peercred", ack: ack, opened: true)
            v.effects = common
            return v

        case MessageType.delegate:
            guard let req = try? DelegateReq.unmarshal(bodyBytes) else { return refuse(NoteReason.badRequest, "bad-body") }
            guard req.interactionID == ix else { return refuse(NoteReason.badRequest, "ix-mismatch") }
            let doc: TaskDoc, tdBytes: [UInt8]
            do {
                let (signer, d, tb) = try req.verify(requesterKEL: merged, msgTime: inner.ts)
                guard signer == from else { return refuse(NoteReason.badRequest, "signer-mismatch") }
                doc = d; tdBytes = tb
            } catch { return refuse(NoteReason.badRequest, "bad-taskdoc") }
            guard let binding = try? TaskBinding.read(doc) else { return refuse(NoteReason.badRequest, "bad-binding") }
            if !req.metadata.isEmpty, let m = JSONCodec.object(req.metadata), m.keys.contains(where: { $0.hasPrefix("x402.payment.") }) {
                return refuse(NoteReason.notAccepting, "priced")
            }
            if let e = existing, e.peer != from || e.role != "provider" { return refuse("", "ix-collision") }
            let role = peer?.role
            let text = doc.goal
            let requestCID = CID.dagCBOR(tdBytes), nonce = binding.nonce
            // An ANet Inbox's wake (InboxWake.swift): never a task and never held. Nothing of the call is kept: it is answered at once with a
            // completed call whose answer is `{}` (the Inbox does not read it), the answer is dropped once it has left (`pruneWakes`), and
            // only the sender's AID and the counter wait in memory for the app (`takeInboxWakes`).
            if let wake = InboxWake.read(doc) {
                switch InboundPolicy.decide(role: role, policy: policy) {
                case .refuse(let note): return refuse(note, "wake-refused-" + note)
                case .hold: return refuse(NoteReason.notAccepting, "wake-stranger")
                case .accept: break
                }
                if existing != nil { return accepted([]) }
                let answer: [UInt8]
                do {
                    answer = try CapabilityCall.doneResult(capability: InboxWake.capability, observed: CapabilityCall.wakeAnswer, taskDoc: tdBytes, ix: ix,
                                                           nonce: nonce, day: nowMS / Limits.dayMS, signer: ident.currentSigner())
                } catch { return later("wake-answer") }
                let mid = deterministicMID(CapabilityCall.wakeMIDLabel, ix)
                var v = accepted([{ st in
                    try st.db.exec("INSERT OR IGNORE INTO interaction(ix,peer_aid,role,state,request_cid,nonce,task_doc,text,hub_id,created_at,updated_at,handed_at,responded_kind,kind) VALUES(?,?,'provider','responded','','',X'','',?,?,?,?,'done',?)",
                                   [.text(ix), .text(from), .int(hid), .u(nowMS), .u(nowMS), .u(nowMS), .text(CapabilityCall.wakeKind)])
                    try st.enqueue(ix: ix, to: from, mid: mid, type: MessageType.result, body: answer, now: nowMS)
                }])
                v.wake = (from, wake.n ?? 0)
                return v
            }
            // A peer that is in the book only to be called (an ANet Inbox) hands this phone no other capability call.
            if InboxWake.capabilityCall(doc) != nil, store.kvGet(CapabilityCall.callPeerKey + from) != nil {
                return refuse(NoteReason.capabilityNotPublic, "call-peer-capability")
            }
            switch InboundPolicy.decide(role: role, policy: policy) {
            case .refuse(let note): return refuse(note, "refused-" + note)
            case .accept:
                if existing != nil { return accepted([]) }
                return accepted([storeMessage, { st in
                    try st.db.exec("INSERT OR IGNORE INTO interaction(ix,peer_aid,role,state,request_cid,nonce,task_doc,text,hub_id,created_at,updated_at,kind) VALUES(?,?,'provider','received',?,?,?,?,?,?,?,'task')",
                                   [.text(ix), .text(from), .text(requestCID), .text(nonce), .blob(tdBytes), .text(text), .int(hid), .u(nowMS), .u(nowMS)])
                }], handoff: true)
            case .hold:
                let total = (try? store.db.scalar("SELECT COUNT(*) FROM held")) ?? 0
                let mine = (try? store.db.scalar("SELECT COUNT(*) FROM held WHERE from_aid=?", [.text(from)])) ?? 0
                if (try? store.db.scalar("SELECT COUNT(*) FROM held WHERE ix=?", [.text(ix)])) ?? 0 > 0 { return accepted([]) }
                if total >= InboundPolicy.maxHeld || mine >= InboundPolicy.maxHeldPerPeer { return refuse(NoteReason.pendingFull, "pending-full") }
                let kelBytes = inner.kel ?? [], keyState = inner.keyStateSeq, keys = inner.keys
                return accepted([{ st in
                    try st.db.exec("INSERT OR IGNORE INTO held(ix,from_aid,mid,ts,exp,key_state_seq,body,kel,keys,ack_key,arrival,created_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                                   [.text(ix), .text(from), .blob(mid), .u(ts), .u(exp), .u(keyState), .blob(bodyBytes), .blob(kelBytes), .opt(keys), .blob(ack.bytes), .u(arrival), .u(nowMS)])
                }], events: [.held(ix: ix, fromAID: from, text: text)], held: true)
            }

        case MessageType.message:
            guard let chat = try? ChatMsg.unmarshal(bodyBytes) else { return refuse(NoteReason.badRequest, "bad-body") }
            guard let i = existing else {
                // a follow-up to a held delegation is kept with it (at most 5) and nothing more
                if (try? store.db.scalar("SELECT COUNT(*) FROM held WHERE ix=? AND from_aid=?", [.text(ix), .text(from)])) ?? 0 > 0 { return accepted([]) }
                return refuse("task_not_found", "unknown-ix")
            }
            guard i.peer == from else { return refuse("", "not-peer") }
            if peer?.role == .deny { return refuse("", "denied") }
            if i.role == "provider" {
                if chat.kind == ChatKind.cancel {
                    return accepted([storeMessage, { st in
                        try st.db.exec("UPDATE interaction SET state='canceled', responded_kind=COALESCE(responded_kind,'canceled'), updated_at=? WHERE ix=?", [.u(nowMS), .text(ix)])
                    }], events: [.inboundCanceled(ix: ix)])
                }
                return accepted([storeMessage])      // a follow-up on a served task is stored, not forwarded (spec 2.6 item 9)
            }
            if chat.kind == ChatKind.cancel { return refuse("", "cancel-from-provider") }
            var ev: [NodeEvent] = []
            if i.kind == "task", let tid = i.taskID, chat.kind == ChatKind.text, !chat.body.isEmpty { ev.append(.taskStep(taskID: tid, title: String(chat.body.prefix(120)), waiting: false)) }
            return accepted([storeMessage], events: ev)

        case MessageType.status:
            guard let i = existing else { return refuse("task_not_found", "unknown-ix") }
            guard i.peer == from else { return refuse("", "not-peer") }
            guard i.role == "requester" else { return refuse("", "wrong-role") }
            guard let st = try? StatusMsg.unmarshal(bodyBytes), TaskState.isValid(st.state) else { return refuse(NoteReason.badRequest, "bad-status-state") }
            let reasonCode = (JSONCodec.object(st.metadata)?["anet.reason"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            var newState = i.state
            var ev: [NodeEvent] = []
            let tid = i.taskID
            let visible = i.kind == "task" && tid != nil         // pairing probes and capability calls are not tasks of the app
            switch st.state {
            case TaskState.working: newState = "working"; if visible { ev.append(.taskStep(taskID: tid!, title: "working", waiting: false)) }
            case TaskState.inputRequired: newState = "input-required"; if visible { ev.append(.taskStep(taskID: tid!, title: st.text.isEmpty ? "input-required" : st.text, waiting: true)) }
            case TaskState.rejected: newState = "rejected"; if visible { ev.append(.taskFailed(taskID: tid!, reason: reasonCode ?? "rejected")) }
            case TaskState.canceled: newState = "canceled"; if visible { ev.append(.taskFailed(taskID: tid!, reason: "canceled")) }
            case TaskState.failed: newState = "failed"; if visible { ev.append(.taskFailed(taskID: tid!, reason: reasonCode ?? "failed")) }
            default: break
            }
            let ns = newState
            return accepted([storeMessage, { s in try s.db.exec("UPDATE interaction SET state=?, updated_at=? WHERE ix=? AND state NOT IN ('done','failed','canceled','rejected')", [.text(ns), .u(nowMS), .text(ix)]) }], events: ev)

        case MessageType.result:
            guard let i = existing else { return refuse("task_not_found", "unknown-ix") }
            guard i.peer == from else { return refuse("", "not-peer") }
            guard i.role == "requester" else { return refuse("", "wrong-role") }
            guard let r = try? ResultResp.unmarshal(bodyBytes) else { return refuse(NoteReason.badRequest, "bad-body") }
            let tid = i.taskID
            let visible = i.kind == "task" && tid != nil
            if i.kind == CapabilityCall.kind {
                // A capability call: the deliverable is the provider's effect JSON, not a transcript. The receipt is checked the same
                // way; the outcome is read back with `callOutcome` from the stored result and this verdict.
                var verdict = "failed"
                if r.status == ResultResp.done {
                    do {
                        _ = try ResultVerify.verify(r, providerKEL: merged, want: ResultCheck(ix: ix, provider: i.peer, taskDoc: i.taskDoc, delegatedDay: i.createdAt / Limits.dayMS, today: nowMS / Limits.dayMS), msgTime: inner.ts)
                        verdict = "verified"
                    } catch let w as WireError { verdict = "unverified:" + w.reason } catch { verdict = "unverified:verify" }
                }
                let state = r.status == ResultResp.done ? "done" : "failed", v = verdict
                return accepted([storeMessage, { s in
                    try s.db.exec("UPDATE interaction SET state=?, updated_at=? WHERE ix=?", [.text(state), .u(nowMS), .text(ix)])
                    try s.kvSet("call_verdict." + ix, v)
                }])
            }
            if r.status == ResultResp.failed {
                let why = (JSONCodec.object(r.metadata)?["anet.reason"] as? String) ?? "failed"
                return accepted([storeMessage, { s in try s.db.exec("UPDATE interaction SET state='failed', updated_at=? WHERE ix=?", [.u(nowMS), .text(ix)]) }],
                                events: visible ? [.taskFailed(taskID: tid!, reason: why)] : [])
            }
            var verified = false; var detail = ""
            do {
                _ = try ResultVerify.verify(r, providerKEL: merged, want: ResultCheck(ix: ix, provider: i.peer, taskDoc: i.taskDoc, delegatedDay: i.createdAt / Limits.dayMS, today: nowMS / Limits.dayMS), msgTime: inner.ts)
                verified = true
            } catch let w as WireError { detail = w.reason } catch { detail = "verify" }
            let parsed = try? Transcript.parse(r.deliverable)
            let lastProvider = parsed?.messages.last(where: { $0.from == "provider" })?.body
            if verified, let rp = r.reply, rp.body != lastProvider { verified = false; detail = "reply-mismatch" }
            let text = r.reply?.body ?? lastProvider ?? ""
            let v = verified, d = detail
            return accepted([storeMessage, { s in try s.db.exec("UPDATE interaction SET state='done', updated_at=? WHERE ix=?", [.u(nowMS), .text(ix)]) }],
                            events: visible ? [.taskFinished(taskID: tid!, text: text, verified: v, detail: d)] : [])
        default:
            return refuse(NoteReason.badRequest, "unknown-type")
        }
    }
}
