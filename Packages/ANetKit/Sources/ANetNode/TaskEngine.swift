import Foundation
import ANetWire

// Requester and provider state machines (Doc10 9.4, 9.5, spec 2.3, 2.4). Interactions live in `interaction`; every message that leaves goes
// through the outbox, so a response sealed again after a crash carries the same (from, mid) and the receiver's replay table drops the copy.

struct IxRow {
    var ix: String
    var peer: String
    var role: String                 // requester | provider
    var taskID: String?
    var state: String
    var requestCID: String
    var nonce: String
    var rsalt: [UInt8]
    var reviewPub: [UInt8]
    var taskDoc: [UInt8]
    var text: String
    var hubID: Int64?
    var createdAt: UInt64
    var handedAt: UInt64?
    var respondedKind: String?
    var kind: String                 // task | hello
}

extension NodeStore {
    static let ixCols = "ix, peer_aid, role, task_id, state, request_cid, nonce, rsalt, review_pub, task_doc, text, hub_id, created_at, handed_at, responded_kind, kind"
    func ixRow(_ r: Row) -> IxRow {
        IxRow(ix: r.text(0), peer: r.text(1), role: r.text(2), taskID: r.optText(3), state: r.text(4), requestCID: r.text(5), nonce: r.text(6), rsalt: r.blob(7), reviewPub: r.blob(8),
              taskDoc: r.blob(9), text: r.text(10), hubID: r.optInt(11), createdAt: r.uint(12), handedAt: r.optUInt(13), respondedKind: r.optText(14), kind: r.optText(15) ?? "task")
    }
    func interaction(_ ix: String) -> IxRow? { (try? db.query("SELECT \(Self.ixCols) FROM interaction WHERE ix=?", [.text(ix)]))?.first.map(ixRow) }
    func interaction(taskID: String) -> IxRow? { (try? db.query("SELECT \(Self.ixCols) FROM interaction WHERE task_id=? AND role='requester'", [.text(taskID)]))?.first.map(ixRow) }

    /// Persist an outgoing message and its outbox row (idempotent per (ix, mid)). Call inside a transaction when other rows go with it.
    func enqueue(ix: String, to: String, mid: [UInt8], type: String, body: [UInt8], now: UInt64) throws {
        try db.exec("INSERT OR IGNORE INTO message(ix,mid,dir,kind,body,ts) VALUES(?,?,'out',?,?,?)", [.text(ix), .blob(mid), .text(type), .blob(body), .u(now)])
        try db.exec("INSERT OR IGNORE INTO outbox(ix,to_aid,mid,kind,envelope,ack_key,state,created_at,sealed_at) VALUES(?,?,?,?,X'',X'','pending',?,0)",
                    [.text(ix), .text(to), .blob(mid), .text(type), .u(now)])
    }
}

func deterministicMID(_ label: String, _ parts: String...) -> [UInt8] {
    var m = Array(label.utf8)
    for p in parts { m.append(0); m += Array(p.utf8) }
    return Array(sha256(m).prefix(16))
}

func sanitizeReason(_ s: String) -> String {
    s.range(of: "^[a-z][a-z0-9_]{0,29}$", options: .regularExpression) != nil ? s : "failed"
}

public struct HeldItem: Sendable, Equatable {
    public var ix: String
    public var fromAID: String
    public var text: String
    public var receivedAt: Date
    public var expiresAt: Date
}

extension ANetNode {
    // MARK: requester

    /// `capability`: a capability call (C1, Go `internal/daemon/capability.go`): the capability goes into `requires` as
    /// `{id, type "capability", necessity "must"}` and the arguments into the context `args` (format `json`) ahead of the binding,
    /// both inside the signed preimage; `text` is then the goal `invoke capability <id>`.
    @discardableResult
    func createRequest(taskID: String, to peerAID: String, text: String, kind: String, capability: (id: String, args: String)? = nil) throws -> String {
        if store.interaction(taskID: taskID) != nil { return taskID }          // idempotent: same taskID, same task, nothing new sent
        guard let peer = store.peer(peerAID) else { throw NodeError.noSuchPeer }
        guard peer.role != .deny else { throw NodeError.invalid("peer is blocked") }
        guard hubAID != nil, store.kvText("registered_hub") == hubAID else { throw NodeError.notReady("not joined") }
        let aid = try ensureIdentity()
        let signer = try ident.currentSigner()
        let ix = Base32Lower.encode(random.bytes(16))
        let mid = random.bytes(16)
        let nonce = B64URL.encode(random.bytes(16))
        let rsalt = random.bytes(32)
        let reviewPub = try Ed25519.publicKey(seed: random.bytes(32))          // the private half is discarded in v1
        let binding = TaskBinding(nonce: nonce, requesterCommit: try EvidenceCommit.requesterCommit(requesterAID: aid, rsalt: rsalt), reviewKey: reviewPub)
        let summary = text.utf8.count <= 256 ? text : String(text.prefix(200))
        var entry = TaskEntry(intent: TaskIntent(summary: summary, body: text), contexts: try binding.contexts())
        if let capability {
            entry.requires = [TaskRequire(id: capability.id, type: CapabilityCall.requireType, necessity: "must")]
            entry.contexts = [TaskContext(key: CapabilityCall.argsKey, value: capability.args, format: "json")] + entry.contexts
        }
        var doc = TaskDoc(tasks: [entry])
        try doc.sign(with: signer)
        let td = try doc.marshal()
        let body = try DelegateReq(taskDoc: td, envelope: doc.envelope!, interactionID: ix).marshal()
        let t = now
        try store.db.transaction {
            try store.db.exec("""
                INSERT INTO interaction(ix,peer_aid,role,task_id,state,request_cid,nonce,rsalt,review_pub,task_doc,text,created_at,updated_at,kind)
                VALUES(?,?,'requester',?,'submitted',?,?,?,?,?,?,?,?,?)
                """, [.text(ix), .text(peerAID), .text(taskID), .text(CID.dagCBOR(td)), .text(nonce), .blob(rsalt), .blob(reviewPub), .blob(td), .text(text), .u(t), .u(t), .text(kind)])
            try store.enqueue(ix: ix, to: peerAID, mid: mid, type: MessageType.delegate, body: body, now: t)
        }
        publish()
        return taskID
    }

    /// Hand a task to a peer (spec 2.4). Idempotent per `taskID`. Returns the task id (the remote id of the app layer).
    public func submit(taskID: String, to peerAID: String, text: String) async throws -> String {
        try createRequest(taskID: taskID, to: peerAID, text: text, kind: "task")
        if drainTask == nil { var rep = DrainSummary(); await flushOutbox(deadline: Date().addingTimeInterval(15), report: &rep) }
        return taskID
    }

    public func cancel(taskID: String) async throws {
        guard let i = store.interaction(taskID: taskID) else { throw NodeError.noSuchTask }
        guard !["done", "failed", "canceled", "rejected"].contains(i.state) else { return }
        let body = try ChatMsg(kind: ChatKind.cancel).marshal()
        let mid = deterministicMID("anethi-cancel/v1", i.ix)
        let t = now
        try store.db.transaction {
            try store.enqueue(ix: i.ix, to: i.peer, mid: mid, type: MessageType.message, body: body, now: t)
            try store.db.exec("UPDATE interaction SET state='canceled', updated_at=? WHERE ix=?", [.u(t), .text(i.ix)])
        }
        if drainTask == nil { var rep = DrainSummary(); await flushOutbox(deadline: Date().addingTimeInterval(15), report: &rep) }
    }

    // MARK: pairing hello (spec 3.3 step 4)

    func sendPendingHellos() {
        for p in store.allPeers() where store.kvText("hello_pending." + p.aid) != nil && p.role != .deny {
            let id = "hello_\(p.aid.prefix(10))_\(now)"
            if (try? createRequest(taskID: id, to: p.aid, text: "ANet Hi pairing check, no action needed", kind: "hello")) != nil {
                try? store.kvDelete("hello_pending." + p.aid)
            }
        }
    }

    // MARK: provider

    public func unrespondedInbound() -> [String] {
        ((try? store.db.query("SELECT ix FROM interaction WHERE role='provider' AND kind='task' AND handed_at IS NOT NULL AND responded_kind IS NULL ORDER BY created_at")) ?? []).map { $0.text(0) }
    }

    /// Idempotent per interaction: a second call for the same `ix` is ignored. `.needsInput` is not sent in v1 (spec 2.3) and becomes a failure.
    public func respond(to ix: String, _ result: InboundOutcome) async throws {
        guard let i = store.interaction(ix), i.role == "provider" else { throw NodeError.noSuchTask }
        if i.respondedKind != nil { return }
        let signer = try ident.currentSigner()
        let t = now
        let kind: String, type: String, body: [UInt8]
        switch result {
        case .done(let text):
            let transcript = try Transcript.encodeV2(nonce: i.nonce, messages: [TranscriptMessage(from: "requester", body: i.text), TranscriptMessage(from: "provider", body: text)])
            let receipt = try ResultVerify.buildReceipt(taskDoc: i.taskDoc, ix: ix, deliverable: transcript, completedDay: t / Limits.dayMS, signer: signer)
            var r = ResultResp(status: ResultResp.done)
            r.deliverable = transcript
            r.receipt = try receipt.marshal()
            kind = "done"; type = MessageType.result
            r.reply = ReplyMsg(kind: ChatKind.text, body: text, msgID: Hex.encode(deterministicMID("anethi-resp/v1", ix, kind)))
            body = try r.marshal()
        case .failed(let reason), .needsInput(question: let reason):
            var r = ResultResp(status: ResultResp.failed)
            let why: String
            if case .needsInput = result { why = "needs_input" } else { why = sanitizeReason(reason) }
            r.metadata = JSONCodec.encode(["anet.reason": why])
            kind = "failed"; type = MessageType.result; body = try r.marshal()
        case .rejected(let reason):
            let s = StatusMsg(state: TaskState.rejected, text: "", metadata: JSONCodec.encode(["anet.reason": sanitizeReason(reason)]), at: t)
            kind = "rejected"; type = MessageType.status; body = try s.marshal()
        }
        let mid = deterministicMID("anethi-resp/v1", ix, kind)
        try store.db.transaction {
            try store.enqueue(ix: ix, to: i.peer, mid: mid, type: type, body: body, now: t)
            try store.db.exec("UPDATE interaction SET state='responded', responded_kind=?, updated_at=? WHERE ix=? AND responded_kind IS NULL", [.text(kind), .u(t), .text(ix)])
        }
        if drainTask == nil { var rep = DrainSummary(); await flushOutbox(deadline: Date().addingTimeInterval(15), report: &rep) }
    }

    /// `anet.status/1 working`, sent once when the kernel has taken the task (spec 2.3).
    func enqueueWorking(ix: String, to: String) {
        let body = (try? StatusMsg(state: TaskState.working, text: "", metadata: [], at: now).marshal()) ?? []
        guard !body.isEmpty else { return }
        try? store.enqueue(ix: ix, to: to, mid: deterministicMID("anethi-work/v1", ix), type: MessageType.status, body: body, now: now)
    }

    // MARK: held tasks (approve policy, spec 2.6 item 2)

    public func heldItems() -> [HeldItem] {
        let rows = (try? store.db.query("SELECT ix, from_aid, body, created_at FROM held ORDER BY created_at")) ?? []
        return rows.compactMap { r in
            guard let req = try? DelegateReq.unmarshal(r.blob(2)), let doc = try? TaskDoc.decode(req.taskDoc) else { return nil }
            let c = r.uint(3)
            return HeldItem(ix: r.text(0), fromAID: r.text(1), text: doc.goal, receivedAt: Date(timeIntervalSince1970: Double(c) / 1000),
                            expiresAt: Date(timeIntervalSince1970: Double(c + InboundPolicy.heldTTLMS) / 1000))
        }
    }

    func reject(ix: String, to: String, reason: String) {
        let body = (try? StatusMsg(state: TaskState.rejected, text: "", metadata: JSONCodec.encode(["anet.reason": reason]), at: now).marshal()) ?? []
        guard !body.isEmpty else { return }
        try? store.enqueue(ix: ix, to: to, mid: deterministicMID("anethi-rej/v1", ix), type: MessageType.status, body: body, now: now)
    }

    /// Allow adds the sender as `allow` and creates the interaction after re-verifying the delegate against the sender's CURRENT key state
    /// (Go `pending.go:15-20`); deny and expiry tell the sender `rejected` with `denied` or `pending_expired`.
    public func decideHeld(ix: String, allow: Bool) async throws {
        guard let h = (try store.db.query("SELECT from_aid, mid, ts, exp, key_state_seq, body, kel, keys, arrival FROM held WHERE ix=?", [.text(ix)])).first else { throw NodeError.noSuchTask }
        let from = h.text(0), mid = h.blob(1), ts = h.uint(2), exp = h.uint(3), seq = h.uint(4), body = h.blob(5), kelB = h.blob(6), arrival = h.uint(8)
        let t = now
        func drop(_ reason: String) async {
            _ = try? store.db.exec("DELETE FROM held WHERE ix=?", [.text(ix)])
            reject(ix: ix, to: from, reason: reason)
            publish()
            if drainTask == nil { var rep = DrainSummary(); await flushOutbox(deadline: Date().addingTimeInterval(15), report: &rep) }
        }
        guard allow else { await drop("denied"); return }
        guard t <= exp, t <= h.uint(8) + InboundPolicy.heldTTLMS else { await drop("pending_expired"); return }
        do {
            let carried = try Envelope.parseKEL(kelB)
            let stored = store.peer(from)?.kel ?? []
            let merged = try KEL.merge(stored: stored, incoming: carried, now: t).use
            let states = try KEL.replay(merged)
            guard seq < UInt64(states.count), KEL.senderKeyUsable(states[Int(seq)], arrival: arrival) else { throw WireError("revoked-key", "held sender key state") }
            let req = try DelegateReq.unmarshal(body)
            let (signer, doc, td) = try req.verify(requesterKEL: merged, msgTime: ts)
            guard signer == from else { throw WireError("bad-sig", "signer") }
            guard req.envelope.keyStateSeq < UInt64(states.count), KEL.senderKeyUsable(states[Int(req.envelope.keyStateSeq)], arrival: arrival) else { throw WireError("revoked-key", "taskdoc key state") }
            let binding = try TaskBinding.read(doc)
            let kb = try KELCodec.marshal(merged)
            let keysB = h.optBlob(7)
            try store.db.transaction {
                if store.peer(from) == nil {
                    try store.insertPeer(PeerRow(aid: from, name: "Peer " + from.prefix(8), role: .allow, pairing: .active, kel: merged, keyset: keysB, keysetSeq: 0, addedAt: t, lastSeenAt: t, keysCheckedAt: 0))
                } else {
                    try store.db.exec("UPDATE peer SET kel=?, role=CASE WHEN role='deny' THEN 'allow' ELSE role END WHERE aid=?", [.blob(kb), .text(from)])
                }
                try store.db.exec("""
                    INSERT OR IGNORE INTO interaction(ix,peer_aid,role,state,request_cid,nonce,task_doc,text,created_at,updated_at,kind) VALUES(?,?,'provider','received',?,?,?,?,?,?,'task')
                    """, [.text(ix), .text(from), .text(CID.dagCBOR(td)), .text(binding.nonce), .blob(td), .text(doc.goal), .u(t), .u(t)])
                try store.db.exec("INSERT OR IGNORE INTO message(ix,mid,dir,kind,body,ts) VALUES(?,?,'in',?,?,?)", [.text(ix), .blob(mid), .text(MessageType.delegate), .blob(body), .u(ts)])
                try store.db.exec("DELETE FROM held WHERE ix=?", [.text(ix)])
            }
            publish()
            var rep = DrainSummary()
            await handoffPending(&rep)
            if drainTask == nil { await flushOutbox(deadline: Date().addingTimeInterval(15), report: &rep) }
        } catch {
            await drop("pending_expired")
        }
    }

    func expireHeld() {
        let t = now
        for r in (try? store.db.query("SELECT ix, from_aid FROM held WHERE created_at + ? < ?", [.u(InboundPolicy.heldTTLMS), .u(t)])) ?? [] {
            _ = try? store.db.exec("DELETE FROM held WHERE ix=?", [.text(r.text(0))])
            reject(ix: r.text(0), to: r.text(1), reason: "pending_expired")
        }
    }

    // MARK: peers

    @discardableResult
    public func addPeer(aid: String, name: String, role: NodePeerRole? = nil, hello: Bool = true) throws -> NodePeer {
        guard AID.isValid(aid) else { throw NodeError.invalid("AID") }
        if let p = store.peer(aid) {
            // A peer that was only called (an ANet Inbox on the same computer) becomes an agent when it is paired for tasks.
            guard isCallPeer(aid), role != .allow || hello else { return p.info }
            let r = role ?? (store.hasOwner() ? .trust : .owner)
            try store.db.transaction {
                try store.db.exec("UPDATE peer SET role=? WHERE aid=?", [.text(r.rawValue), .text(aid)])
                try store.kvDelete(CapabilityCall.callPeerKey + aid)
                if hello { try store.kvSet("hello_pending." + aid, "1") }
            }
            publish()
            return store.peer(aid)?.info ?? p.info
        }
        let r = role ?? (store.hasOwner() ? .trust : .owner)
        let p = PeerRow(aid: aid, name: name.isEmpty ? "Peer " + aid.prefix(8) : name, role: r, pairing: .invited, kel: [], keyset: nil, keysetSeq: 0, addedAt: now, lastSeenAt: nil, keysCheckedAt: 0)
        try store.insertPeer(p)
        if hello { try store.kvSet("hello_pending." + aid, "1") }
        publish()
        return p.info
    }

    /// "Check again": one more probe, because the first was refused and is final (spec 3.3).
    public func recheck(aid: String) throws {
        guard store.peer(aid) != nil else { throw NodeError.noSuchPeer }
        try store.kvSet("hello_pending." + aid, "1")
    }

    public func setPeerRole(aid: String, _ role: NodePeerRole) throws {
        guard store.peer(aid) != nil else { throw NodeError.noSuchPeer }
        try store.db.exec("UPDATE peer SET role=? WHERE aid=?", [.text(role.rawValue), .text(aid)])
    }

    public func removePeer(aid: String) throws {
        try store.db.transaction {
            try store.db.exec("DELETE FROM peer WHERE aid=?", [.text(aid)])
            try store.db.exec("DELETE FROM held WHERE from_aid=?", [.text(aid)])
            try store.db.exec("DELETE FROM peer_grant WHERE aid=?", [.text(aid)])
            try store.kvDelete("hello_pending." + aid)
            try store.kvDelete(CapabilityCall.callPeerKey + aid)
        }
        publish()
    }

    public func peers() -> [NodePeer] { store.allPeers().map(\.info) }
}
