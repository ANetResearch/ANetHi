import Foundation
import ANetWire

// Credential v2 on the receiving side (connectivity v2 sections 4.2.1-4.2.4, 7.3 phase K1). The phone writes no grants (it sends
// kind 0 only), so the learned-capability gate has no outbound effect yet; it is kept per peer so that the first grant the phone
// writes follows the rules. What a valid grant from a peer changes:
// - the gate moves to `yes` when the grant carries key 7 or key 8 (never back);
// - the newest PeerCred by inner message time, ties by `exp`, replaces the one held (unused until K2);
// - the home hub (key 3) and the standby hubs (key 8 entries, contact class only) of the newest grant are the failover targets of
//   sends to that peer after `home_unreachable` (3.3.4).
// An invalid grant never refuses the message (CORE-K4): it is ignored and counted (`grant-invalid`).

struct PeerGrantRow: Equatable {
    var gate: GrantGate
    var home: String?
    var mbox: [String]
    var grantTS: UInt64
    var peerCred: [UInt8]?
    var peerCredTS: UInt64?
    var peerCredExp: UInt64?
}

extension NodeStore {
    func peerGrant(_ aid: String) -> PeerGrantRow? {
        guard let r = (try? db.query("SELECT gate, probe_confirmed_at, no_since, home, mbox, grant_ts, peercred, peercred_ts, peercred_exp FROM peer_grant WHERE aid=?",
                                     [.text(aid)]))?.first else { return nil }
        let gate = GrantGate(state: GrantGate.State(rawValue: r.text(0)) ?? .unknown, probeConfirmedAt: r.uint(1), noSince: r.uint(2))
        let mbox = (r.optText(4) ?? "").split(separator: " ").map(String.init).filter(AID.isValid)
        return PeerGrantRow(gate: gate, home: r.optText(3), mbox: mbox, grantTS: r.uint(5), peerCred: r.optBlob(6), peerCredTS: r.optUInt(7), peerCredExp: r.optUInt(8))
    }

    func savePeerGrant(_ aid: String, _ g: PeerGrantRow, now: UInt64) throws {
        try db.exec("""
            INSERT INTO peer_grant(aid, gate, probe_confirmed_at, no_since, home, mbox, grant_ts, peercred, peercred_ts, peercred_exp, updated_at)
            VALUES(?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(aid) DO UPDATE SET gate=excluded.gate, probe_confirmed_at=excluded.probe_confirmed_at,
            no_since=excluded.no_since, home=excluded.home, mbox=excluded.mbox, grant_ts=excluded.grant_ts, peercred=excluded.peercred,
            peercred_ts=excluded.peercred_ts, peercred_exp=excluded.peercred_exp, updated_at=excluded.updated_at
            """, [.text(aid), .text(g.gate.state.rawValue), .u(g.gate.probeConfirmedAt), .u(g.gate.noSince), .opt(g.home),
                  .text(g.mbox.joined(separator: " ")), .u(g.grantTS), .opt(g.peerCred), .opt(g.peerCredTS), .opt(g.peerCredExp), .u(now)])
    }

    /// Applies one verified grant from `aid` carried by a message with inner time `ts` (section 4.2.3 gate, 4.2.4 newest PeerCred).
    func applyGrant(from aid: String, grant g: Grant, body: CapBody, ts: UInt64, now: UInt64) throws {
        var row = peerGrant(aid) ?? PeerGrantRow(gate: GrantGate(), home: nil, mbox: [], grantTS: 0)
        row.gate.grantReceived(carriesV2Keys: g.carriesV2Keys, innerTS: ts, now: now)
        if ts >= row.grantTS {
            row.grantTS = ts
            row.home = g.home
            // key 8 entries are placement-checked (contact class only); a grant without key 8 states no standby
            row.mbox = body.cls == CapBody.classContact ? (g.mbox ?? []) : []
        }
        if let p = g.peer, PeerCredOrder.replaces(ts: ts, exp: p.exp, heldTS: row.peerCredTS, heldExp: row.peerCredExp) {
            row.peerCred = try p.marshal(); row.peerCredTS = ts; row.peerCredExp = p.exp
        }
        try savePeerGrant(aid, row, now: now)
    }

    /// The hubs a send to `aid` may name in `X-ANet-Home` after `home_unreachable`: the standby hubs of its newest grant (3.3.4).
    func failoverHomes(_ aid: String) -> [String] { peerGrant(aid)?.mbox ?? [] }

    // MARK: counters (connectivity v2 section 4.1.9 names)

    func bump(_ counter: String, by n: UInt64 = 1) { _ = try? kvSet("ctr." + counter, (kvInt("ctr." + counter) ?? 0) &+ n) }
    func counter(_ name: String) -> UInt64 { kvInt("ctr." + name) ?? 0 }
}

extension ANetNode {
    /// The grant effect of an accepted message, or nil. Pure: decides now, writes in `apply`.
    func grantEffect(_ inner: SealedInner, kel: [SignedEvent], verifiedKeys: EncKeySet?, listed: Bool, now nowMS: UInt64) -> (@Sendable (NodeStore) throws -> Void)? {
        guard inner.grant != nil else { return nil }
        let from = inner.from, ts = inner.ts
        // the sender's key set: the one attached and verified in step 8, else the one stored for the peer, verified against the KEL
        // merged for this message
        var keys = verifiedKeys
        if keys == nil, let p = store.peer(from), let stored = p.keyset, let signed = try? SignedEncKeySet.unmarshal(stored) {
            keys = try? KeySets.verify(signed, expectAID: from, kel: kel, now: nowMS)
        }
        do {
            let (g, body) = try Grant.check(inner, keys: keys, now: nowMS)
            guard listed else { return nil }                // grants are held from listed peers only (rule-5 holders)
            return { st in try st.applyGrant(from: from, grant: g, body: body, ts: ts, now: nowMS) }
        } catch {
            return { st in st.bump("grant-invalid") }
        }
    }

    /// Node counters for diagnostics (`push-hello-mismatch`, `push-clock-skew`, `grant-invalid`, ...).
    public func counters() -> [String: UInt64] {
        let rows = (try? store.db.query("SELECT k, v FROM kv WHERE k LIKE 'ctr.%'")) ?? []
        var out: [String: UInt64] = [:]
        for r in rows { out[String(r.text(0).dropFirst(4))] = UInt64(String(decoding: r.blob(1), as: UTF8.self)) ?? 0 }
        return out
    }

    /// The learned-capability gate state held for a peer (diagnostics and tests).
    public func grantGate(of aid: String) -> GrantGate? { store.peerGrant(aid)?.gate }
}
