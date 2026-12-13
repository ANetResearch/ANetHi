import Foundation
import ANetWire

// The mailbox (Doc11 5.4-5.5, spec 2.6): head poll with a cursor that only steps inside one drain, persist-then-ack with the `handed` state,
// batches of at most 1000, a first act that retries a failed ack.

struct PollMsg: Sendable { var id: Int64; var envelope: [UInt8]; var acceptedAt: UInt64 }
struct PollPage: Sendable { var msgs: [PollMsg]; var more: Bool }

extension ANetNode {
    /// `waitMS`: the wire-4 long poll (connectivity v2 3.1.8), only from the push channel's fallback; `timeout` overrides the 15 s
    /// request bound (a large envelope announced on the push channel is fetched with the 15-minute bound of 3.1.5). `standby`: poll
    /// that standby hub's mailbox instead of the home hub's (3.3.6); its answers carry no notice, and none is taken from it.
    func pollPage(after: Int64, limit: Int, deadline: Date, waitMS: Int? = nil, timeout bound: TimeInterval = 15, from standby: String? = nil) async throws -> PollPage {
        guard let hub = mailboxClient(standby) else { throw NodeError.notConfigured }
        let timeout = min(bound, deadline.timeIntervalSinceNow - 3)
        guard timeout >= 1 else { throw NodeError.notReady("deadline") }
        var body: [String: Any] = ["limit": limit]
        if after > 0 { body["after_id"] = after }
        if let waitMS { body["wait_ms"] = waitMS }
        let r = try await hub.signedJSON(action: RelayAction.poll, path: "/relay/poll", json: JSONBody(body), signer: ident.currentSigner(), timeout: timeout, maxBytes: 56 << 20).ok()
        lastPollAt = Date()
        guard let j = r.json, let arr = j["messages"] as? [[String: Any]] else { throw HubError(status: r.status, reason: "bad_poll_answer", body: r.body) }
        var msgs: [PollMsg] = []
        for m in arr {
            guard let id = (m["id"] as? NSNumber)?.int64Value, let es = m["envelope"] as? String, let env = B64URL.decodeStrict(es),
                  let at = (m["accepted_at"] as? NSNumber)?.uint64Value else { continue }
            msgs.append(PollMsg(id: id, envelope: env, acceptedAt: at))
        }
        if standby == nil { storeNotice(j["key_state_notice"] as? String) }
        return PollPage(msgs: msgs, more: (j["more"] as? Bool) ?? false)
    }

    /// Stores fetched rows and returns their local keys (`hub_id`), in the order of the page. A home row keeps the hub's id as its key;
    /// a standby row keeps its hub and id in `src`/`src_id` and takes the next key of a negative counter that never repeats (schema 3).
    @discardableResult
    func persist(_ page: PollPage, from standby: String? = nil) throws -> [Int64] {
        var local: [Int64] = []
        try store.db.transaction {
            for m in page.msgs {
                guard let sb = standby else {
                    try store.db.exec("INSERT OR IGNORE INTO inbox(hub_id, envelope, accepted_at, state) VALUES(?,?,?,'fetched')", [.int(m.id), .blob(m.envelope), .u(m.acceptedAt)])
                    local.append(m.id)
                    continue
                }
                if let have = try store.db.query("SELECT hub_id FROM inbox WHERE src=? AND src_id=?", [.text(sb), .int(m.id)]).first {
                    local.append(have.int(0)); continue
                }
                let key = -Int64(clamping: (store.kvInt("standby_row_seq") ?? 0) + 1)
                try store.kvSet("standby_row_seq", UInt64(-key))
                try store.db.exec("INSERT INTO inbox(hub_id, envelope, accepted_at, state, src, src_id) VALUES(?,?,?,'fetched',?,?)",
                                  [.int(key), .blob(m.envelope), .u(m.acceptedAt), .text(sb), .int(m.id)])
                local.append(key)
            }
        }
        return local
    }

    /// Rows of one mailbox hub ready to be acked, by that hub's id.
    func handedRows(from standby: String?, limit: Int) -> [(id: Int64, handle: [UInt8]?, dack: [UInt8]?)] {
        let rows: [Row]
        if let sb = standby {
            rows = (try? store.db.query("SELECT src_id, ack_handle, dack FROM inbox WHERE state='handed' AND src=? ORDER BY src_id LIMIT ?", [.text(sb), .int(Int64(limit))])) ?? []
        } else {
            rows = (try? store.db.query("SELECT hub_id, ack_handle, dack FROM inbox WHERE state='handed' AND src='' ORDER BY hub_id LIMIT ?", [.int(Int64(limit))])) ?? []
        }
        return rows.map { ($0.int(0), $0.optBlob(1), $0.optBlob(2)) }
    }

    /// Rows of one mailbox hub still waiting for a decision, by that hub's id.
    func fetchedRows(from standby: String?) -> [Int64] {
        if let sb = standby { return ((try? store.db.query("SELECT src_id FROM inbox WHERE state='fetched' AND src=?", [.text(sb)])) ?? []).map { $0.int(0) } }
        return ((try? store.db.query("SELECT hub_id FROM inbox WHERE state='fetched' AND src=''")) ?? []).map { $0.int(0) }
    }

    /// Every row of one mailbox hub stored here, by that hub's id.
    func knownRows(from standby: String?) -> [Int64] {
        if let sb = standby { return ((try? store.db.query("SELECT src_id FROM inbox WHERE src=?", [.text(sb)])) ?? []).map { $0.int(0) } }
        return ((try? store.db.query("SELECT hub_id FROM inbox WHERE src=''")) ?? []).map { $0.int(0) }
    }

    /// The hub took the acks of these rows (its ids): they leave the local inbox.
    func deleteAcked(_ ids: [Int64], from standby: String?) {
        _ = try? store.db.transaction {
            for id in ids {
                if let sb = standby { try store.db.exec("DELETE FROM inbox WHERE src=? AND src_id=? AND state='handed'", [.text(sb), .int(id)]) }
                else { try store.db.exec("DELETE FROM inbox WHERE hub_id=? AND state='handed' AND src=''", [.int(id)]) }
            }
        }
    }

    /// Open and decide every `fetched` row not yet seen in this drain.
    /// `only`: decide just these rows (the push channel's new arrivals); a drain decides every `fetched` row.
    func processFetched(seen: inout Set<Int64>, report: inout DrainSummary, deadline: Date, only: Set<Int64>? = nil) {
        let rows = (try? store.db.query("SELECT hub_id, envelope, accepted_at, t_attempts FROM inbox WHERE state='fetched' ORDER BY hub_id")) ?? []
        let map = ringMap()
        for r in rows {
            let hid = r.int(0)
            if seen.contains(hid) { continue }
            if let only, !only.contains(hid) { continue }
            if deadline.timeIntervalSinceNow < 2 { report.finishedCleanly = false; break }
            seen.insert(hid)
            let v = processRow(hubID: hid, arrival: r.uint(2), envelope: r.blob(1), attempts: Int(r.int(3)), ringMap: map)
            if v.opened { report.opened += 1 }
            do { try apply(hubID: hid, verdict: v, report: &report) }
            catch { report.errors.append("apply:\(error)"); report.finishedCleanly = false }
        }
    }

    func apply(hubID: Int64, verdict v: RxVerdict, report: inout DrainSummary) throws {
        if v.cls == .transient {
            try store.db.exec("UPDATE inbox SET t_attempts=t_attempts+1, outcome=? WHERE hub_id=?", [.text("T:" + v.reason), .int(hubID)])
            return
        }
        var handle: [UInt8]?, dack: [UInt8]?
        switch v.token {
        case .none: break
        case .processed:
            if let a = v.ack { handle = a.handle; dack = try a.makeDAck(.processed, random: random) }
        case .refused(let note):
            if let a = v.ack { handle = a.handle; dack = try a.makeDAck(.refused, note: DAckNote(reason: note), random: random) }
        }
        if case .none = v.token { report.refused += 1 }              // undecryptable or one-shot: acked without a token (spec 2.6 item 6)
        if v.held { report.held += 1 }
        let st = v.needsHandoff ? "decided" : "handed"
        try store.db.transaction {
            for e in v.effects { try e(store) }
            try store.db.exec("UPDATE inbox SET state=?, outcome=?, ack_handle=?, dack=? WHERE hub_id=?",
                              [.text(st), .text((v.cls == .accepted ? "A:" : "P:") + v.reason), .opt(handle), .opt(dack), .int(hubID)])
        }
        for e in v.events { emit(e) }
        if let w = v.wake { report.inboxWakes += 1; inboxWakes[w.aid] = w.n }
        if v.needsHandoff { NodeFaults.crash(at: "afterDecided") }
    }

    /// Hand every task the kernel has not yet taken to the sink; only then is its mailbox row `handed` (spec 2.6 item 1c).
    func handoffPending(_ report: inout DrainSummary) async {
        // A delegate whose interaction was cancelled before the handoff is never offered to the kernel; its mailbox row is done (I10).
        _ = try? store.db.exec("UPDATE inbox SET state='handed' WHERE state='decided' AND hub_id IN (SELECT hub_id FROM interaction WHERE role='provider' AND state='canceled' AND handed_at IS NULL AND hub_id IS NOT NULL)")
        let rows = (try? store.db.query("SELECT ix FROM interaction WHERE role='provider' AND kind='task' AND handed_at IS NULL AND state='received' ORDER BY created_at")) ?? []
        guard let sink else { return }
        for r in rows {
            guard let i = store.interaction(r.text(0)) else { continue }
            let peer = store.peer(i.peer)
            let item = InboundItem(ix: i.ix, fromAID: i.peer, fromName: peer?.name ?? ("Peer " + i.peer.prefix(8)), role: peer?.role ?? .allow, text: i.text,
                                   receivedAt: Date(timeIntervalSince1970: Double(i.createdAt) / 1000))
            do { try await sink.accept(item) }
            catch { report.errors.append("handoff:\(i.ix)"); report.finishedCleanly = false; continue }
            NodeFaults.crash(at: "afterHarnessCommit")
            let t = now
            _ = try? store.db.transaction {
                try store.db.exec("UPDATE interaction SET handed_at=?, updated_at=? WHERE ix=?", [.u(t), .u(t), .text(i.ix)])
                try store.db.exec("UPDATE inbox SET state='handed' WHERE hub_id=? AND state='decided'", [i.hubID.map { V.int($0) } ?? .null])   // a standby row's key is negative
            }
            NodeFaults.crash(at: "afterHandedBeforeAck")
            report.tasksReceived += 1
            emit(.inbound(item))
            enqueueWorking(ix: i.ix, to: i.peer)
        }
    }

    /// Ack every `handed` row of one mailbox hub at that hub, at most 1000 per request (Doc11 5.5). A failure leaves the rows
    /// `handed`; the next drain starts here.
    func ackReady(_ report: inout DrainSummary, deadline: Date, from standby: String? = nil) async throws {
        guard let hub = mailboxClient(standby) else { return }
        if NodeFaults.armed("skipAck") { return }
        while true {
            let rows = handedRows(from: standby, limit: 1000)
            if rows.isEmpty { return }
            let timeout = min(15, deadline.timeIntervalSinceNow - 3)
            guard timeout >= 1 else { report.finishedCleanly = false; return }
            let items: [[String: Any]] = rows.map { r in
                var m: [String: Any] = ["id": r.id]
                if let h = r.handle, let d = r.dack { m["handle"] = B64URL.encode(h); m["dack"] = B64URL.encode(d) }
                return m
            }
            _ = try await hub.signedJSON(action: RelayAction.ack, path: "/relay/ack", json: JSONBody(["items": items]), signer: ident.currentSigner(), timeout: timeout).ok()
            deleteAcked(rows.map(\.id), from: standby)
            report.acked += rows.count
            if rows.count < 1000 { return }
        }
    }

    /// A replay row only matters while `Envelope.checkTime` could still accept the message (now <= exp); one day of margin covers clock skew.
    func pruneReplay() {
        _ = try? store.db.exec("DELETE FROM replay WHERE exp < ?", [.u(now > Limits.dayMS ? now - Limits.dayMS : 0)])
    }

    func mailboxPass(reason: NodeDrainReason, deadline: Date, report: inout DrainSummary) async {
        let limit = [.foreground, .launch, .manual, .continued, .processing].contains(reason) ? 100 : 20
        var homeOK = false
        do {
            try await ackReady(&report, deadline: deadline)
            await republishKeysIfNeeded()
            expireHeld()
            pruneReplay()
            pruneWakes()
            var after: Int64 = 0
            var polls = 0
            var seen = Set<Int64>()
            // The push channel delivers this mailbox (connectivity v2 7.3), and only for a foreground drain: every other drain polls.
            let viaPush = pushLive && reason == .foreground
            if viaPush {
                // decide what is stored locally, poll nothing
                processFetched(seen: &seen, report: &report, deadline: deadline)
                await handoffPending(&report)
                try await ackReady(&report, deadline: deadline)
            }
            while !viaPush {
                if deadline.timeIntervalSinceNow < 4 { report.finishedCleanly = false; break }
                polls += 1
                if polls % 5 == 0 { after = 0 }
                let page = try await pollPage(after: after, limit: limit, deadline: deadline)
                report.fetched += page.msgs.count
                try persist(page)
                processFetched(seen: &seen, report: &report, deadline: deadline)
                await handoffPending(&report)
                try await ackReady(&report, deadline: deadline)
                if !page.more || page.msgs.isEmpty { break }
                after = page.msgs.last?.id ?? 0
            }
            await handoffPending(&report)
            if case .offline = state { setState(.ready) } else if case .joining = state { setState(.ready) }
            homeOK = true
        } catch {
            await homeFailure(error, report: &report)
        }
        // Standby mailboxes (connectivity v2 3.3): directory, choice, registration and publications when due, then each drained;
        // above all while the home hub cannot be reached.
        await standbyMaintenance(reason: reason, deadline: deadline, report: &report)
        await drainStandbys(reason: reason, deadline: deadline, report: &report)
        guard homeOK else { publish(); return }
        do {
            sendPendingHellos()
            await flushOutbox(deadline: deadline, report: &report)
            await checkDeliveries(deadline: deadline, report: &report)
            try await ackReady(&report, deadline: deadline)
            await checkClock()
            publish()
        } catch {
            await homeFailure(error, report: &report)
        }
    }

    /// A failed exchange with the home hub: the drain is unclean, and the answer decides between a clock error, a lost registration
    /// (join again at the next foreground drain) and being offline.
    func homeFailure(_ error: Error, report: inout DrainSummary) async {
        report.finishedCleanly = false
        switch error {
        case let e as HubError:
            report.errors.append("hub:\(e.status):\(e.reason)")
            let skewed = abs((await hub?.dateOffsetMS) ?? 0) > 120_000
            if skewed && (e.reason == "ts_stale" || e.reason == "unauthorized") {
                await checkClock()                                  // the hub's Date says our clock is off: not a lost registration (spec 2.6, I7)
            } else if e.status == 401 && e.reason == "unauthorized" {
                // the hub does not know us (data lost, or never registered): join again at the next foreground drain
                try? store.kvDelete("registered_hub")
                setState(.joining(.register))
            } else if e.reason == "ts_stale" || e.reason == "unauthorized" {
                await checkClock()
            }
        case let e as HubTransportError:
            report.errors.append("transport:\(e)")
            if e != .cancelled { if case .offline = state {} else { setState(.offline(since: Date())) } }
        default:
            report.errors.append("\(error)")
        }
    }
}
