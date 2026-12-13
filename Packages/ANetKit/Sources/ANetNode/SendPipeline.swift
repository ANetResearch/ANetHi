import Foundation
import ANetWire

// Outbox and send pipeline (Doc10 11.3, spec 2.4): resolve keys, seal once, persist the envelope before the first send, retry the SAME bytes,
// re-seal only for `kid_stale`, `expired` and a notice that is about to be too old. The send-outcome table of spec 2.4 is `sendRow`.

struct OutRow {
    var id: Int64
    var ix: String
    var to: String
    var mid: [UInt8]
    var type: String
    var envelope: [UInt8]
    var state: String
    var attempts: Int
    var sealedAt: UInt64
    var reseals: Int
    var createdAt: UInt64
}

extension ANetNode {
    static let outCols = "id, ix, to_aid, mid, kind, envelope, state, attempts, sealed_at, reseals, created_at"
    func outRow(_ r: Row) -> OutRow {
        OutRow(id: r.int(0), ix: r.text(1), to: r.text(2), mid: r.blob(3), type: r.text(4), envelope: r.blob(5), state: r.text(6), attempts: Int(r.int(7)), sealedAt: r.uint(8), reseals: Int(r.int(9)), createdAt: r.uint(10))
    }
    func outbox(_ id: Int64) -> OutRow? { (try? store.db.query("SELECT \(Self.outCols) FROM outbox WHERE id=?", [.int(id)]))?.first.map(outRow) }

    static func backoff(_ attempts: Int) -> UInt64 { attempts <= 1 ? 5_000 : (attempts == 2 ? 30_000 : 120_000) }

    // MARK: seal

    /// Build the envelope for an outbox row and persist it with its ack key before anything is sent.
    func sealRow(_ row: OutRow, force: Bool) async throws {
        guard let body = (try? store.db.query("SELECT body FROM message WHERE ix=? AND mid=? AND dir='out'", [.text(row.ix), .blob(row.mid)]))?.first?.blob(0) else { throw NodeError.invalid("message body missing") }
        let t = now
        let (_, set) = try await peerKeys(for: row.to, force: force)
        let key = try KeySets.select(set, now: t)
        // spec 2.5: refuse to send with no confirming notice; one older than 5 hours is not good enough (the receiver allows 6)
        guard let notice = store.kvGet("notice"), let at = store.kvInt("notice_at"), t < at + 5 * Limits.hourMS else { throw NodeError.noNotice }
        guard let ownKeys = store.kvGet("own_keyset"), let aid = ident.aid else { throw NodeError.noNotice }
        let signer = try ident.currentSigner()
        var inner = SealedInner()
        inner.from = aid; inner.keyStateSeq = signer.keyStateSeq; inner.to = row.to; inner.type = row.type; inner.ix = row.ix; inner.mid = row.mid
        inner.ts = t; inner.exp = t + Limits.nodeMessageLifetimeMS; inner.body = body
        inner.kel = try KELCodec.marshal(ident.kel); inner.notices = [notice]; inner.keys = ownKeys
        let sealed = try Envelope.seal(inner: inner, to: key, signer: { try signer.sign($0) }, random: random)
        let env = try Envelope.setAccess(sealed.envelope, .kind0)
        try store.db.transaction {
            try store.db.exec("UPDATE outbox SET envelope=?, ack_key=?, handle=?, state='sealed', sealed_at=?, reseals=reseals+?, next_at=0 WHERE id=?",
                              [.blob(env), .blob(sealed.ackKey.bytes), .blob(sealed.ackKey.handle), .u(t), .int(row.sealedAt > 0 ? 1 : 0), .int(row.id)])
            try store.db.exec("INSERT INTO outbox_ver(outbox_id, ack_key) VALUES(?,?)", [.int(row.id), .blob(sealed.ackKey.bytes)])
        }
    }

    // MARK: flush

    /// The requester interaction a delegate row opened. `hello` is true for every interaction that is not a task of the app (a pairing
    /// probe or a capability call): those never produce task events.
    func taskEvent(for row: OutRow) -> (taskID: String, hello: Bool)? {
        guard row.type == MessageType.delegate, let i = store.interaction(row.ix), i.role == "requester", let tid = i.taskID else { return nil }
        return (tid, i.kind != "task")
    }

    func failRow(_ row: OutRow, _ reason: String, report: inout DrainSummary) {
        _ = try? store.db.exec("UPDATE outbox SET state='failed', last_error=? WHERE id=?", [.text(reason), .int(row.id)])
        if let (tid, hello) = taskEvent(for: row) {
            _ = try? store.db.exec("UPDATE interaction SET state='failed' WHERE ix=? AND state='submitted'", [.text(row.ix)])
            if !hello { emit(.taskFailed(taskID: tid, reason: reason)) }
        }
        report.errors.append("send:\(reason)")
    }

    func flushOutbox(deadline: Date, report: inout DrainSummary) async {
        guard hub != nil, store.kvText("registered_hub") == hubAID, hubAID != nil, !flushing else { return }
        flushing = true
        defer { flushing = false; publish() }
        let ids = ((try? store.db.query("SELECT id FROM outbox WHERE state IN ('pending','sealed','retry') AND next_at<=? ORDER BY id LIMIT 50", [.u(now)])) ?? []).map { $0.int(0) }
        for id in ids {
            if deadline.timeIntervalSinceNow < 4 { report.finishedCleanly = false; return }
            guard var row = outbox(id) else { continue }
            do {
                if row.state == "pending" || (row.sealedAt > 0 && now > row.sealedAt + 5 * Limits.hourMS) {
                    try await sealRow(row, force: false)
                    guard let r = outbox(id) else { continue }
                    row = r
                }
                try await sendRow(row, deadline: deadline, report: &report)
            } catch let e as NodeError {
                switch e {
                case .noNotice, .noUsableKeys, .network, .notReady:
                    _ = try? store.db.exec("UPDATE outbox SET next_at=?, last_error=? WHERE id=?", [.u(now + 30_000), .text("\(e)"), .int(id)])
                    report.errors.append("send:\(e)")
                    if case .noUsableKeys(let s) = e, s == "recipient_unknown", row.attempts >= 5 { failRow(row, "recipient_unknown", report: &report) }
                default: failRow(row, "\(e)", report: &report)
                }
            } catch let e as HubError {
                _ = try? store.db.exec("UPDATE outbox SET next_at=?, last_error=? WHERE id=?", [.u(now + Self.backoff(row.attempts + 1)), .text("\(e)"), .int(id)])
                report.errors.append("send:\(e)")
            } catch let e as HubTransportError {
                _ = try? store.db.exec("UPDATE outbox SET state='retry', attempts=attempts+1, next_at=?, last_error=? WHERE id=?", [.u(now + Self.backoff(row.attempts + 1)), .text("\(e)"), .int(id)])
                report.errors.append("send:\(e)")
                if e != .cancelled, case .offline = state {} else if e != .cancelled { setState(.offline(since: Date())) }
                return
            } catch is CancellationError {
                return
            } catch let e as WireError {
                failRow(row, e.reason, report: &report)
            } catch {
                report.errors.append("send:\(error)")
            }
        }
    }

    /// One row through the hub, following the table of spec 2.4. Resolution of every answer ends in a persisted state.
    func sendRow(_ start: OutRow, deadline: Date, report: inout DrainSummary) async throws {
        guard let hub else { throw NodeError.notConfigured }
        var row = start
        var sessionRetried = false, tsRetried = false
        while true {
            let timeout = min(15, deadline.timeIntervalSinceNow - 3)
            guard timeout >= 1 else { report.finishedCleanly = false; return }
            let access = try Access.kind0.encode()
            let homeHint = failoverHint(row.id, to: row.to)
            let resp = try await hub.sendEnvelope(row.envelope, access: access, signer: ident.currentSigner(), timeout: timeout, home: homeHint)
            let code = JSONCodec.reason(resp.body)
            let t = now
            if (200..<300).contains(resp.status) {
                let rid = (resp.json?["rid"] as? String).flatMap { B64URL.decodeStrict($0, count: 16) }
                // `via_hub` of the answer names the hub that queued the envelope when it is not the one asked (connectivity v2 2.2.3):
                // status and watch requests for this version name it. A hub named in X-ANet-Home that queued locally sends none.
                let via = (resp.json?["via_hub"] as? String).flatMap { AID.isValid($0) && $0 != hubAID ? $0 : nil }
                try store.db.transaction {
                    try store.db.exec("UPDATE outbox SET state='sent', rid=?, attempts=attempts+1, last_error=NULL WHERE id=?", [.opt(rid), .int(row.id)])
                    try store.db.exec("UPDATE outbox_ver SET rid=?, via_hub=? WHERE id=(SELECT MAX(id) FROM outbox_ver WHERE outbox_id=?)", [.opt(rid), .opt(via), .int(row.id)])
                }
                if let (tid, hello) = taskEvent(for: row), !hello { emit(.delivery(taskID: tid, .handedToHub)) }
                return
            }
            switch (resp.status, code) {
            case (401, "session_invalid"):
                await hub.dropSession()
                if sessionRetried { throw NodeError.hub(reason: code, status: 401) }
                sessionRetried = true; continue
            case (401, _):
                // unauthorized / ts_stale on the session MAC: one retry, then the clock check (spec 2.4)
                if !tsRetried { tsRetried = true; await hub.dropSession(); continue }
                await checkClock()
                if case .clockSkew = state { throw NodeError.clockSkew }
                throw NodeError.hub(reason: code, status: 401)
            case (403, "access_invalid"):
                if !sessionRetried { sessionRetried = true; await hub.dropSession(); continue }
                failRow(row, "access_invalid", report: &report); return
            case (409, "kid_stale"):
                guard row.reseals < 2 else { failRow(row, "kid_stale", report: &report); return }
                try await sealRow(row, force: true)
                guard let r = outbox(row.id) else { return }
                row = r; continue
            case (400, "expired"), (400, "bad_exp"):
                guard t < row.createdAt + Limits.nodeMessageLifetimeMS, row.reseals < 3 else { failRow(row, code, report: &report); return }
                try await sealRow(row, force: false)
                guard let r = outbox(row.id) else { return }
                row = r; continue
            case (429, "redelivery_limited"), (429, _):
                let wait = UInt64(min(max(resp.retryAfter ?? 60, 1), 3600) * 1000)
                try store.db.exec("UPDATE outbox SET next_at=?, last_error=? WHERE id=?", [.u(t + wait), .text(code), .int(row.id)])
                return
            case (507, _):
                try store.db.exec("UPDATE outbox SET next_at=?, last_error='mailbox_full' WHERE id=?", [.u(t + Limits.hourMS), .int(row.id)])
                if let (tid, hello) = taskEvent(for: row), !hello { emit(.delivery(taskID: tid, .refused(reason: "mailbox_full"))) }
                return
            case (404, _):
                failRow(row, "recipient_unknown", report: &report); return
            case (413, _), (400, _):
                failRow(row, code.isEmpty ? "bad_request" : code, report: &report); return
            case (426, _):
                failRow(row, "wire_too_old", report: &report); return
            case (502, "home_unreachable") where !store.failoverHomes(row.to).isEmpty:
                // Connectivity v2 3.3.4 item 3: the next attempt names the recipient's next standby hub (then the home again), as a new
                // version with its own rid, after at least 30 s. The same bytes: the recipient processes the envelope once (SI-10).
                let next = try store.db.transaction { () -> String? in
                    try store.db.exec("UPDATE outbox SET state='retry', attempts=attempts+1, home_rr=home_rr+1, next_at=?, last_error=? WHERE id=?",
                                      [.u(t + max(30_000, Self.backoff(row.attempts + 1))), .text(code), .int(row.id)])
                    let hint = failoverHint(row.id, to: row.to)
                    if let key = (try store.db.query("SELECT ack_key FROM outbox WHERE id=?", [.int(row.id)])).first?.blob(0) {
                        try store.db.exec("INSERT INTO outbox_ver(outbox_id, ack_key) VALUES(?,?)", [.int(row.id), .blob(key)])
                    }
                    return hint
                }
                _ = next
                report.errors.append("send:home_unreachable")
                return
            default:
                // 5xx, 502 home_unreachable and anything unknown: same bytes after a backoff
                try store.db.exec("UPDATE outbox SET state='retry', attempts=attempts+1, next_at=?, last_error=? WHERE id=?",
                                  [.u(t + Self.backoff(row.attempts + 1)), .text(code.isEmpty ? "http_\(resp.status)" : code), .int(row.id)])
                return
            }
        }
    }

    /// The `X-ANet-Home` of the next attempt of an outbox row: round robin over the recipient's home (no header) and the standby hubs
    /// of its newest grant, advanced by each `home_unreachable` (connectivity v2 3.3.4).
    func failoverHint(_ id: Int64, to: String) -> String? {
        let homes = store.failoverHomes(to)
        guard !homes.isEmpty, let rr = (try? store.db.query("SELECT home_rr FROM outbox WHERE id=?", [.int(id)]))?.first?.int(0), rr > 0 else { return nil }
        let k = Int(rr % Int64(homes.count + 1))
        return k == 0 ? nil : homes[k - 1]
    }

    // MARK: delivery confirmation (/relay/status)

    func checkDeliveries(deadline: Date, report: inout DrainSummary) async {
        guard let hub else { return }
        let all = (try? store.db.query("""
            SELECT v.id, v.ack_key, v.rid, o.id, o.ix, o.kind, o.to_aid, o.created_at, v.via_hub FROM outbox_ver v JOIN outbox o ON o.id=v.outbox_id
            WHERE o.state='sent' AND v.rid IS NOT NULL ORDER BY v.id LIMIT 64
            """)) ?? []
        // One request per hub that queued the versions: every item of a request names the same via_hub, or none (DLV-W-16)
        var groups: [String?: [Row]] = [:], order: [String?] = []
        for r in all { let v = r.optText(8); if groups[v] == nil { order.append(v) }; groups[v, default: []].append(r) }
        for via in order { await checkDeliveries(groups[via] ?? [], via: via, hub: hub, deadline: deadline, report: &report) }
    }

    private func checkDeliveries(_ rows: [Row], via: String?, hub: HubClient, deadline: Date, report: inout DrainSummary) async {
        guard !rows.isEmpty, deadline.timeIntervalSinceNow > 4 else { return }
        let items: [[String: Any]] = rows.compactMap { r in
            guard let key = AckKey(r.blob(1)) else { return nil }
            var m: [String: Any] = ["rid": B64URL.encode(r.blob(2)), "handle": B64URL.encode(key.handle)]
            if let via { m["via_hub"] = via }
            return m
        }
        guard items.count == rows.count else { return }
        do {
            let resp = try await hub.anonymous(method: "POST", path: "/relay/status", json: JSONBody(["items": items]), timeout: min(10, deadline.timeIntervalSinceNow - 3)).ok()
            guard let out = resp.json?["items"] as? [[String: Any]], out.count == rows.count else { return }
            for (r, o) in zip(rows, out) {
                guard (o["state"] as? String) == "done", let ds = o["dack"] as? String, let dack = B64URL.decodeStrict(ds) else { continue }
                try applyDack(outboxID: r.int(3), ackKey: r.blob(1), dack: dack)
            }
        } catch {
            report.errors.append("status:\(error)")
        }
    }

    /// A dack for one version of an outbox row (from `/relay/status` or a watch `status` frame): verified under that version's ack key,
    /// then the row and its interaction are settled. Returns false when the dack does not verify (it is then ignored). Idempotent.
    @discardableResult
    func applyDack(outboxID obId: Int64, ackKey: [UInt8], dack: [UInt8]) throws -> Bool {
        guard let key = AckKey(ackKey), let verdict = DAck.verify(keys: [key], dack: dack) else { return false }
        guard let o = (try store.db.query("SELECT ix, kind, to_aid, state FROM outbox WHERE id=?", [.int(obId)])).first, o.text(3) == "sent" else { return true }
        let ix = o.text(0), type = o.text(1), to = o.text(2)
        do {
                let reason = verdict.noteOK ? verdict.note.reason : ""
                try store.db.exec("UPDATE outbox SET state=?, last_error=? WHERE id=?", [.text(verdict.outcome == .processed ? "delivered" : "refused"), .opt(reason.isEmpty ? nil : reason), .int(obId)])
                guard type == MessageType.delegate, let i = store.interaction(ix), i.role == "requester" else { return true }
                if i.kind == "hello" {
                    let p: NodePairing = verdict.outcome == .processed ? .active : (reason == NoteReason.denied ? .refused : .awaitingTrust)
                    _ = try? store.db.exec("UPDATE peer SET pairing=? WHERE aid=?", [.text(p.rawValue), .text(to)])
                    emit(.pairing(aid: to, p))
                } else if i.kind == CapabilityCall.kind {
                    // A call the provider's node did not admit ends here; `callOutcome` reads the reason from the outbox row.
                    if verdict.outcome != .processed { _ = try? store.db.exec("UPDATE interaction SET state='refused' WHERE ix=? AND state='submitted'", [.text(ix)]) }
                } else if let tid = i.taskID {
                    if verdict.outcome == .processed { emit(.delivery(taskID: tid, .delivered)) }
                    else {
                        _ = try? store.db.exec("UPDATE interaction SET state='refused' WHERE ix=? AND state='submitted'", [.text(ix)])
                        emit(.delivery(taskID: tid, .refused(reason: reason.isEmpty ? "refused" : reason)))
                    }
                }
        }
        return true
    }
}
