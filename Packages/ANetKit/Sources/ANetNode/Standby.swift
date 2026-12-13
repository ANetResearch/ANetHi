import Foundation
import CryptoKit
import ANetWire

// Standby mailboxes and the hub directory, node side (connectivity v2 3.3, 3.4.5; 7.3 phase K1: "the phone registers one standby
// like a desktop node").
//
// Rules this file carries:
// - The choice sends nothing to candidate hubs (SR-20): it reads only the roster and the records this node holds, verified under the
//   federation key state (3.4.2) and each hub's KEL (3.4.3). Without a roster (no federation key configured, as in every build
//   before the owner hands the key over) the node registers no standby and derives push URLs from the hub URL.
// - A standby hub is pinned by its roster AID: requests to it are signed for that AID, and its push `hello` must name it.
// - A standby hub is not the witness: its answers carry no notice, and nothing it sends is taken as one. A registration carries the
//   newest witness notice about the current KEL tip.
// - Publications that change what a hub accepts reach every mailbox hub (SR-11): the key set (`POST /agents/{aid}/keys`), and after
//   a key event the KEL (`POST /agents/kel:push`, where `unknown_aid` from a standby counts as done, rev 5), followed by a new
//   registration as soon as the witness supplies a notice about the new tip.
// - Failures at a standby hub never fail a drain of the home mailbox and never touch the home registration.

/// One standby hub of this identity (schema 3, table `standby`).
public struct StandbyRow: Sendable, Equatable {
    public var hubAID: String
    public var api: String
    public var chosenAt: UInt64
    /// Time of the last accepted registration; 0 before the first one and after the hub lost it.
    public var registeredAt: UInt64 = 0
    /// The end of the standby row the hub stated (the notice's day plus 30).
    public var exp: UInt64 = 0
    /// The daily re-post: a uniformly random time of the next UTC day (3.3.4, N-4).
    public var nextRepost: UInt64 = 0
    /// The own KEL tip seq the last registration carried.
    public var kelSeq: UInt64 = 0
    /// The seq of the key set this hub holds from this node.
    public var keysSeq: UInt64 = 0
    /// The own KEL tip seq the last `kel:push` delivered.
    public var kelPushed: UInt64 = 0
    /// Since when every request to this hub failed (0: the last one worked).
    public var downSince: UInt64 = 0
    public var lastError: String?
    public var registered: Bool { registeredAt > 0 }
    public init(hubAID: String, api: String, chosenAt: UInt64) { self.hubAID = hubAID; self.api = api; self.chosenAt = chosenAt }
}

/// `standby_hubs` (3.3.2): `auto` (one standby, chosen as in 3.3.3), none, or up to two roster hubs by API URL.
public enum StandbyMode: Sendable, Equatable {
    case auto, none
    case list([String])
}

/// The time rules of 3.3.3-3.4.5 (tests shorten them).
public struct StandbyTiming: Sendable {
    public var refreshEvery: UInt64 = 6 * Limits.hourMS
    public var provisionalEvery: UInt64 = 10 * Limits.minuteMS
    public var reevaluateEvery: UInt64 = 7 * Limits.dayMS
    public var downFor: UInt64 = Limits.dayMS
    public var refusedFor: UInt64 = 7 * Limits.dayMS
    /// A registration needs a notice at most 6 hours old at the hub; ten minutes are kept for the way there.
    public var noticeMaxAge: UInt64 = 6 * Limits.hourMS - 10 * Limits.minuteMS
    /// A drain does standby work only with at least this much time left.
    public var minBudget: TimeInterval = 8
    public init() {}
}

extension NodeStore {
    static let standbyCols = "hub_aid, api, chosen_at, registered_at, exp, next_repost, kel_seq, keys_seq, kel_pushed, down_since, last_error"

    func standbys() -> [StandbyRow] {
        ((try? db.query("SELECT \(Self.standbyCols) FROM standby ORDER BY chosen_at, hub_aid")) ?? []).map(Self.standbyRow)
    }

    func standby(_ aid: String) -> StandbyRow? {
        ((try? db.query("SELECT \(Self.standbyCols) FROM standby WHERE hub_aid=?", [.text(aid)])) ?? []).first.map(Self.standbyRow)
    }

    static func standbyRow(_ r: Row) -> StandbyRow {
        var s = StandbyRow(hubAID: r.text(0), api: r.text(1), chosenAt: r.uint(2))
        s.registeredAt = r.uint(3); s.exp = r.uint(4); s.nextRepost = r.uint(5); s.kelSeq = r.uint(6); s.keysSeq = r.uint(7)
        s.kelPushed = r.uint(8); s.downSince = r.uint(9); s.lastError = r.optText(10)
        return s
    }

    func saveStandby(_ s: StandbyRow) throws {
        try db.exec("""
            INSERT INTO standby(\(Self.standbyCols)) VALUES(?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(hub_aid) DO UPDATE SET api=excluded.api, chosen_at=excluded.chosen_at, registered_at=excluded.registered_at, exp=excluded.exp,
              next_repost=excluded.next_repost, kel_seq=excluded.kel_seq, keys_seq=excluded.keys_seq, kel_pushed=excluded.kel_pushed,
              down_since=excluded.down_since, last_error=excluded.last_error
            """, [.text(s.hubAID), .text(s.api), .u(s.chosenAt), .u(s.registeredAt), .u(s.exp), .u(s.nextRepost), .u(s.kelSeq), .u(s.keysSeq),
                  .u(s.kelPushed), .u(s.downSince), .opt(s.lastError)])
    }

    func deleteStandby(_ aid: String) throws { try db.exec("DELETE FROM standby WHERE hub_aid=?", [.text(aid)]) }
}

extension ANetNode {
    // MARK: mailbox hubs

    /// The client of a mailbox hub: the home hub for nil, else the standby hub, pinned to its roster AID.
    func mailboxClient(_ standby: String?) -> HubClient? {
        guard let sb = standby else { return hub }
        return standbyClient(sb)
    }

    func standbyClient(_ aid: String) -> HubClient? {
        if let c = standbyClients[aid] { return c }
        guard let row = store.standby(aid), let url = URL(string: row.api) else { return nil }
        let c = Self.makeHub(url: url, transport: transport, clock: clock, random: random, store: store, hubAID: aid)
        standbyClients[aid] = c
        return c
    }

    /// The standby hubs that hold a registration of this identity now (their push channels run in the foreground).
    public func standbyHubs() -> [String] { store.standbys().filter(\.registered).map(\.hubAID) }

    /// Every standby row, for diagnostics.
    public func standbyRows() -> [StandbyRow] { store.standbys() }

    public func standbyMode() -> StandbyMode {
        guard let v = store.kvText("standby_hubs") else { return .auto }
        if v == "auto" { return .auto }
        let urls = v.split(separator: " ").map(String.init)
        return urls.isEmpty || v == "none" ? .none : .list(Array(urls.prefix(2)))
    }

    /// `standby_hubs` (3.3.2). A list names roster hubs with role `mailbox` by their API URL, at most two.
    public func setStandbyMode(_ m: StandbyMode) throws {
        switch m {
        case .auto: try store.kvDelete("standby_hubs")
        case .none: try store.kvSet("standby_hubs", "none")
        case .list(let urls):
            guard (1...2).contains(urls.count), urls.allSatisfy({ $0.hasPrefix("https://") && HostRules.validDNSName(String($0.dropFirst(8))) }) else {
                throw NodeError.invalid("standby hubs are one or two https API URLs")
            }
            try store.kvSet("standby_hubs", urls.joined(separator: " "))
        }
    }

    public func setStandbyTiming(_ t: StandbyTiming) { standbyTiming = t }

    // MARK: hub directory (3.4.5)

    func rosterState() -> RosterKeyState {
        let epoch = store.kvInt("fed_epoch") ?? 0
        guard let b = store.kvGet("roster"), let sig = store.kvGet("roster_sig"), let key = store.kvGet("fed_key"), let r = try? Roster.parse(b) else { return RosterKeyState(epoch: epoch) }
        return RosterKeyState(current: key, held: r, heldSig: sig, epoch: epoch)
    }

    /// The key epoch rule at start (3.4.2 rule 7, `StartKeyState`): when the build's epoch is higher than the persisted one, the key
    /// state, the held roster and the hub records are discarded and the node proceeds as one without state (compiled keys, then a
    /// refresh); an equal or lower epoch keeps them. A build that compiles no federation key holds no directory at all, so state left
    /// by a build with keys (a test build) is never used. Hub KELs and token keys stay: they only grow, and their pins do not depend
    /// on the roster.
    static func startKeyState(_ store: NodeStore, keys: [[UInt8]], epoch: UInt64) {
        let persisted = RosterKeyState(epoch: store.kvInt("fed_epoch") ?? 0)
        let higher = RosterKeyState.start(persisted, binaryEpoch: epoch) != persisted
        guard higher || keys.isEmpty else { return }
        let had = store.kvGet("fed_key") != nil || store.kvGet("roster") != nil
        _ = try? store.db.transaction {
            for k in ["fed_key", "roster", "roster_sig", "roster_at", "roster_next", "roster_sources", "roster_due"] { try store.kvDelete(k) }
            try store.db.exec("DELETE FROM kv WHERE k LIKE 'hubrec.%' OR k LIKE 'hubrec\\_sig.%' ESCAPE '\\'")
            if higher { try store.kvSet("fed_epoch", epoch) }
        }
        if had { store.bump(higher ? "roster-epoch-reset" : "roster-dropped-no-key") }
    }

    /// The roster this node holds, while it may be used (until its `expires` plus 7 days).
    func heldRoster() -> Roster? {
        guard let r = rosterState().held, r.usable(now) else { return nil }
        return r
    }

    func heldRosterSeq() -> UInt64? { rosterState().held?.seq }

    /// The verified record held for a hub that the held roster lists.
    func heldRecord(_ aid: String) -> HubRecord? {
        guard let roster = heldRoster(), roster.hub(aid) != nil else { return nil }
        return storedRecord(aid)
    }

    func storedRecord(_ aid: String) -> HubRecord? { store.kvGet("hubrec." + aid).flatMap { try? HubRecord.parse($0) } }

    /// The KEL this node holds for a hub: the pinned one for the home hub, else the one its verified records carried.
    func heldHubKEL(_ aid: String) -> [SignedEvent] {
        if aid == hubAID { return hubKEL }
        return store.kvGet("hubkel." + aid).flatMap { try? KELCodec.unmarshal($0) } ?? []
    }

    func tokenKey(_ hub: String, _ kid: UInt64) -> [UInt8]? { store.kvGet("hubtok.\(hub).\(kid)") }

    func directoryDue() -> Bool {
        guard !federationKeys.isEmpty else { return false }
        if store.kvGet("roster_due") != nil { return true }
        let at = store.kvInt("roster_at") ?? 0
        if at == 0 { return true }
        if (store.kvInt("roster_sources") ?? 0) < 2 && now >= at + standbyTiming.provisionalEvery { return true }
        return now >= (store.kvInt("roster_next") ?? 0)
    }

    /// One refresh: `GET /v4/hubs` from the configured seeds and every mailbox hub, in random order, until two distinct roster hubs
    /// have answered (SR-9). A single answer is kept provisionally and asked again after 10 minutes; nothing is sent to roster hubs
    /// this node does not use (SR-20).
    func refreshHubDirectory(deadline: Date) async {
        var sources: [(aid: String?, client: HubClient)] = []
        if let hub { sources.append((hubAID, hub)) }
        for row in store.standbys() { if let c = standbyClient(row.hubAID) { sources.append((row.hubAID, c)) } }
        for u in rosterSeeds where !sources.contains(where: { $0.client.base == u }) {
            sources.append((nil, HubClient(base: u, transport: transport, clock: clock, random: random)))
        }
        for i in stride(from: sources.count - 1, to: 0, by: -1) {
            let j = Int(random.bytes(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } % UInt32(i + 1))
            sources.swapAt(i, j)
        }
        var answered = Set<String>()
        for src in sources {
            if answered.count >= 2 || deadline.timeIntervalSinceNow < 5 { break }
            guard let r = try? await src.client.anonymous(method: "GET", path: "/v4/hubs", timeout: min(10, deadline.timeIntervalSinceNow - 3), maxBytes: 1 << 20),
                  r.status == 200 else { continue }
            if acceptHubsAnswer(r.body) {
                let who = src.aid ?? heldRoster()?.hubs.first(where: { URL(string: $0.api) == src.client.base })?.aid ?? src.client.base.absoluteString
                answered.insert(who)
            }
        }
        let jitter = Double(random.bytes(2).reduce(UInt16(0)) { $0 << 8 | UInt16($1) }) / 65535 * 0.2 - 0.1
        try? store.kvSet("roster_at", now)
        try? store.kvSet("roster_sources", UInt64(answered.count))
        try? store.kvSet("roster_next", now + UInt64(Double(standbyTiming.refreshEvery) * (1 + jitter)))
        if !answered.isEmpty { try? store.kvDelete("roster_due") }
    }

    /// Takes one `/v4/hubs` answer: the roster under the federation key state, then every record that verifies under the roster held
    /// afterwards. True when the answer carried a roster this node holds now (newer or the same).
    @discardableResult
    func acceptHubsAnswer(_ body: [UInt8]) -> Bool {
        guard let v = try? StrictJSON.parse(body), let rb = v.member("roster")?.text.flatMap({ B64URL.decodeStrict($0) }),
              let sig = v.member("sig")?.text.flatMap({ B64URL.decodeStrict($0, count: 64) }) else { return false }
        var chain: [SignedDoc] = []
        for c in v.member("chain")?.items ?? [] {
            guard let b = c.member("roster")?.text.flatMap({ B64URL.decodeStrict($0) }), let s = c.member("sig")?.text.flatMap({ B64URL.decodeStrict($0, count: 64) }) else { return false }
            chain.append(SignedDoc(bytes: b, sig: s))
        }
        let state = rosterState()
        var next = state
        do { next = try state.accept(SignedDoc(bytes: rb, sig: sig), chain: chain, compiled: federationKeys, now: now) }
        catch let w as WireError {
            store.bump(w.reason == "roster_key_void" ? "roster-key-transition-missed" : "roster-refused")
            return false
        } catch { return false }
        guard let roster = next.held, let key = next.current else { return false }
        if next != state {
            _ = try? store.db.transaction {
                try store.kvSet("fed_key", key)
                try store.kvSet("roster", roster.raw)
                try store.kvSet("roster_sig", next.heldSig)
                try store.kvSet("fed_epoch", next.epoch)
                for k in ((try? store.db.query("SELECT k FROM kv WHERE k LIKE 'hubrec.%'")) ?? []).map({ $0.text(0) }) {
                    let aid = String(k.dropFirst("hubrec.".count))
                    if roster.hub(aid) == nil { try store.kvDelete(k); try store.kvDelete("hubrec_sig." + aid) }
                }
            }
        }
        for item in v.member("records")?.items ?? [] {
            guard let rec = item.member("record")?.text.flatMap({ B64URL.decodeStrict($0) }), let rsig = item.member("sig")?.text.flatMap({ B64URL.decodeStrict($0, count: 64) }),
                  let kb = item.member("kel")?.text.flatMap({ B64URL.decodeStrict($0) }), kb.count <= 64 << 10, let kel = try? KELCodec.unmarshal(kb),
                  let aid = (try? HubRecord.parse(rec))?.aid else { continue }
            acceptRecord(SignedDoc(bytes: rec, sig: rsig), kel: kel, aid: aid, roster: roster)
        }
        pruneTokenKeys()
        return true
    }

    /// `TokenKeyLog.Prune`: token keys of weeks before the previous one are dropped (no record lists them any more and no hub redeems
    /// tokens of them). The phone requests no tokens; the keys it holds serve only the immutability rule (`record-equivocation`).
    func pruneTokenKeys() {
        let week = now / HubRecord.tokenWeekMS
        for k in ((try? store.db.query("SELECT k FROM kv WHERE k LIKE 'hubtok.%'")) ?? []).map({ $0.text(0) }) {
            guard let kid = k.split(separator: ".").last.flatMap({ UInt64($0) }), kid + 1 < week else { continue }
            try? store.kvDelete(k)
        }
    }

    func acceptRecord(_ doc: SignedDoc, kel: [SignedEvent], aid: String, roster: Roster) {
        let held = heldHubKEL(aid)
        do {
            let (r, use) = try HubRecord.verify(doc, roster: roster, kel: kel, heldKEL: held, heldRecord: storedRecord(aid), tokenKey: tokenKey, now: now)
            if use.count > held.count { try KEL.checkNewEvents(old: held, next: use, now: now) }
            let week = now / HubRecord.tokenWeekMS
            try store.db.transaction {
                try store.kvSet("hubrec." + aid, r.raw)
                try store.kvSet("hubrec_sig." + aid, doc.sig)
                for t in r.tokens where t.kid <= week + 1 { try store.kvSet("hubtok.\(aid).\(t.kid)", t.pub) }
                if use.count > held.count {
                    if aid == hubAID { try store.kvSet("hub_kel", try KELCodec.marshal(use)) } else { try store.kvSet("hubkel." + aid, try KELCodec.marshal(use)) }
                }
            }
            if use.count > held.count, aid == hubAID { hubKEL = use }
        } catch let w as WireError {
            switch w.reason {
            case "record-equivocation": store.bump("record-equivocation")
            case "record-kel-fork": store.bump("record-kel-fork")
            default: store.bump("record-refused")
            }
        } catch {
            store.bump("record-refused")
        }
    }

    // MARK: choice (3.3.3)

    /// `SHA-256(identity AID || 0x00 || hub AID)`: the rendezvous rank of a candidate.
    static func standbyRank(aid: String, hub: String) -> [UInt8] { Array(SHA256.hash(data: Array(aid.utf8) + [0] + Array(hub.utf8))) }

    /// The standby the rules of 3.3.3 choose from the held roster and records: roster hubs with role `mailbox`, other than the home,
    /// whose record says `standby: open`; those in another region than the home first; the smallest rendezvous rank.
    func chooseStandby(excluding: Set<String> = []) -> Roster.Hub? {
        candidates(excluding: excluding).min { Self.standbyRank(aid: ident.aid ?? "", hub: $0.aid).lexicographicallyPrecedes(Self.standbyRank(aid: ident.aid ?? "", hub: $1.aid)) }
    }

    func candidates(excluding: Set<String>) -> [Roster.Hub] {
        guard let roster = heldRoster(), let home = hubAID, roster.isMailboxHub(home) else { return [] }
        let homeRegion = roster.hub(home)?.region ?? ""
        let all = roster.hubs.filter { h in
            !StrictJSON.same(h.aid, home) && h.has(Roster.roleMailbox) && !excluding.contains(h.aid) && !refusedRecently(h.aid)
                && (heldRecord(h.aid).map { StrictJSON.same($0.standby, HubRecord.open) && $0.wire.contains(UInt64(Limits.wireVersion)) } ?? false)
        }
        let other = all.filter { !StrictJSON.same($0.region, homeRegion) }
        return other.isEmpty ? all : other
    }

    func refusedRecently(_ aid: String) -> Bool { (store.kvInt("standby_refused." + aid)).map { now < $0 + standbyTiming.refusedFor } ?? false }

    /// Decides which standby rows to keep, add and leave under the mode and the held directory; sends nothing.
    func reconcileStandbys() -> [StandbyRow] {
        let rows = store.standbys()
        var leave: [StandbyRow] = []
        // a build without a federation key keeps no standby (rows left by a build with keys are left)
        if federationKeys.isEmpty { return rows }
        guard let roster = heldRoster(), let home = hubAID, roster.isMailboxHub(home) else {
            // without a usable roster nothing is chosen and nothing is registered again (keepStandby); rows already held stay until a
            // usable roster decides
            return standbyMode() == .none ? rows : []
        }
        switch standbyMode() {
        case .none:
            leave = rows
        case .list(let urls):
            let want = urls.compactMap { u in roster.hubs.first { StrictJSON.same($0.api, u) && $0.has(Roster.roleMailbox) && !StrictJSON.same($0.aid, home) } }
            leave = rows.filter { r in !want.contains { $0.aid == r.hubAID } }
            for h in want where !rows.contains(where: { $0.hubAID == h.aid }) { try? store.saveStandby(StandbyRow(hubAID: h.aid, api: h.api, chosenAt: now)) }
        case .auto:
            leave = Array(rows.dropFirst())
            if let cur = rows.first {
                // a standby the usable roster no longer lists as a mailbox hub is left at once, replaced when another candidate exists
                if !(roster.hub(cur.hubAID)?.has(Roster.roleMailbox) ?? false) {
                    leave.append(cur)
                    if let h = chooseStandby(excluding: [cur.hubAID]) { try? store.saveStandby(StandbyRow(hubAID: h.aid, api: h.api, chosenAt: now)) }
                    break
                }
                guard now >= cur.chosenAt + standbyTiming.reevaluateEvery else { break }
                // re-evaluated weekly; changed only when the standby closed its standby registrations or has been down for more than
                // 24 hours
                let closed = heldRecord(cur.hubAID).map { StrictJSON.same($0.standby, HubRecord.closed) } ?? false
                let down = cur.downSince > 0 && now > cur.downSince + standbyTiming.downFor
                if closed || down, let h = chooseStandby(excluding: [cur.hubAID]) {
                    leave.append(cur)
                    try? store.saveStandby(StandbyRow(hubAID: h.aid, api: h.api, chosenAt: now))
                } else {
                    var c = cur; c.chosenAt = now; try? store.saveStandby(c)
                }
            } else if let h = chooseStandby() {
                try? store.saveStandby(StandbyRow(hubAID: h.aid, api: h.api, chosenAt: now))
            }
        }
        return leave
    }

    // MARK: maintenance

    /// Directory refresh, choice, registration (first, daily, after a key event or a lost row), KEL and key-set publication: each only
    /// when due, within the drain's deadline. Never throws into the drain.
    func standbyMaintenance(reason: NodeDrainReason, deadline: Date, report: inout DrainSummary) async {
        guard isRegistered, deadline.timeIntervalSinceNow >= standbyTiming.minBudget else { return }
        if directoryDue() { await refreshHubDirectory(deadline: deadline) }
        for row in reconcileStandbys() {
            guard deadline.timeIntervalSinceNow >= 5 else { break }
            await leaveStandby(row, deadline: deadline, report: &report)
        }
        for row in store.standbys() {
            guard deadline.timeIntervalSinceNow >= 5 else { report.finishedCleanly = false; break }
            await keepStandby(row, deadline: deadline)
        }
    }

    func ownKeySetSeq() -> UInt64 { store.kvInt("own_keyset_seq") ?? 0 }

    func keepStandby(_ start: StandbyRow, deadline: Date) async {
        guard let tip = ident.kel.last else { return }
        var row = start
        let tipSeq = tip.event.seq
        if row.registered && row.kelPushed < tipSeq { await pushKELToStandby(&row, tipSeq: tipSeq) }
        // standby registration stops without a usable roster (3.4.2): no first registration and no re-post
        let usable = heldRoster() != nil
        if usable && (!row.registered || now >= row.nextRepost || row.kelSeq < tipSeq) {
            await registerStandby(&row, deadline: deadline)
        } else if row.keysSeq < ownKeySetSeq() {
            await publishKeysToStandby(&row)
        }
        if row != start, store.standby(row.hubAID) != nil { try? store.saveStandby(row) }
    }

    /// The newest witness notice about the current KEL tip, when it is young enough for a registration.
    func freshNotice() -> [UInt8]? {
        guard let wire = store.kvGet("notice"), let hubAID, let tip = ident.kel.last else { return nil }
        let hk = hubKEL
        guard let body = try? Notice.verify(wire, subjectKEL: ident.kel, hubKELs: { $0 == hubAID ? hk : nil }, arrival: now),
              body.seq == tip.event.seq, now <= body.observedAt + standbyTiming.noticeMaxAge else { return nil }
        return wire
    }

    /// The daily re-post: a uniformly random time of the UTC day after `t` (3.3.4, N-4: no fixed phase).
    func nextDailyRepost(after t: UInt64) -> UInt64 {
        let day = (t / Limits.dayMS + 1) * Limits.dayMS
        let r = random.bytes(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return day + r % Limits.dayMS
    }

    func markDown(_ row: inout StandbyRow, _ why: String) {
        if row.downSince == 0 { row.downSince = now }
        row.lastError = why
    }

    /// `POST /v4/mailbox/standby` (3.3.6) with the KEL, the published key set and the newest notice about the tip.
    func registerStandby(_ row: inout StandbyRow, deadline: Date, retried: Bool = false) async {
        guard let client = standbyClient(row.hubAID), let aid = ident.aid, let tip = ident.kel.last, let keys = store.kvGet("own_keyset") else { return }
        guard let notice = freshNotice() else { row.lastError = "notice_not_fresh"; return }
        let resp: HubResponse
        do {
            let body: [String: Any] = ["aid": aid, "kel": B64URL.encode(try KELCodec.marshal(ident.kel)), "keys": B64URL.encode(keys),
                                       "notice": B64URL.encode(notice), "prev_seq": store.kvInt("own_keyset_prev") ?? 0]
            resp = try await client.signedJSON(action: RelayAction.standby, path: "/v4/mailbox/standby", json: JSONBody(body), signer: ident.currentSigner(),
                                               timeout: min(15, max(1, deadline.timeIntervalSinceNow - 3)))
        } catch { markDown(&row, "transport"); return }
        let reason = JSONCodec.reason(resp.body)
        switch resp.status {
        case 200:
            guard let j = resp.json, (j["status"] as? String) == "standby", let w = j["witness"] as? String, w == hubAID else {
                row.lastError = "bad_standby_answer"; return
            }
            row.registeredAt = now
            row.exp = (j["exp"] as? NSNumber)?.uint64Value ?? 0
            row.kelSeq = tip.event.seq; row.kelPushed = max(row.kelPushed, tip.event.seq)
            row.keysSeq = ownKeySetSeq()
            row.nextRepost = nextDailyRepost(after: now)
            row.downSince = 0; row.lastError = nil
            store.bump("standby-registered")
        case 409 where reason == "keys_rollback" && !retried:
            // the standby holds a newer set than this node published: sign above it at every mailbox hub, then once more here
            let stored = (resp.json?["stored_seq"] as? NSNumber)?.uint64Value ?? 0
            do { try await publishKeys(signer: ident.currentSigner(), storedSeq: stored) } catch { row.lastError = reason; return }
            await registerStandby(&row, deadline: deadline, retried: true)
        case 403 where reason == "standby_witness_not_member", 409 where reason == "standby_is_witness", 507, 400:
            // this hub takes no standby for this identity: choose another (auto) after the hold-off
            row.lastError = reason.isEmpty ? "http_\(resp.status)" : reason
            try? store.kvSet("standby_refused." + row.hubAID, now)
            if !row.registered { try? store.deleteStandby(row.hubAID); standbyClients[row.hubAID] = nil }
        case 429:
            row.lastError = "rate_limited"
        case 500...:
            markDown(&row, reason.isEmpty ? "http_\(resp.status)" : reason)
        default:
            row.lastError = reason.isEmpty ? "http_\(resp.status)" : reason
        }
    }

    /// After a key event: `POST /agents/kel:push` at the standby. A standby answers `unknown_aid` whether or not it took the extension
    /// (3.3.6, rev 5), so that answer counts as done; the registration that follows confirms it.
    func pushKELToStandby(_ row: inout StandbyRow, tipSeq: UInt64) async {
        guard let client = standbyClient(row.hubAID), let aid = ident.aid, let kb = try? KELCodec.marshal(ident.kel) else { return }
        guard let r = try? await client.anonymous(method: "POST", path: "/agents/kel:push", json: JSONBody(["aid": aid, "kel": B64URL.encode(kb)])) else {
            markDown(&row, "transport"); return
        }
        if r.status == 200 || (r.status == 404 && JSONCodec.reason(r.body) == "unknown_aid") { row.kelPushed = tipSeq; row.downSince = 0 }
        else if r.status >= 500 { markDown(&row, JSONCodec.reason(r.body)) }
        else { row.lastError = JSONCodec.reason(r.body) }
    }

    /// A key set newer than the one the standby holds: `POST /agents/{aid}/keys` there (the same signed publication, that hub's AID).
    func publishKeysToStandby(_ row: inout StandbyRow) async {
        guard let client = standbyClient(row.hubAID), let aid = ident.aid, let keys = store.kvGet("own_keyset") else { return }
        let body: [String: Any] = ["keys": B64URL.encode(keys), "prev_seq": store.kvInt("own_keyset_prev") ?? 0]
        guard let r = try? await client.signedJSON(action: RelayAction.keys, path: "/agents/\(aid)/keys", json: JSONBody(body), signer: ident.currentSigner()) else {
            markDown(&row, "transport"); return
        }
        switch (r.status, JSONCodec.reason(r.body)) {
        case (200..<300, _): row.keysSeq = ownKeySetSeq(); row.downSince = 0; row.lastError = nil
        case (403, "standby_notice_stale"), (409, "keys_rollback"): row.nextRepost = 0; row.lastError = JSONCodec.reason(r.body)   // the registration carries it
        case (401, _): row.registeredAt = 0; row.lastError = "unauthorized"
        case (500..., let why): markDown(&row, why)
        case (_, let why): row.lastError = why
        }
    }

    /// Drains what the hub still holds, then `POST /v4/mailbox/standby:leave`; the row goes whatever the answer (a standby that is
    /// gone or down for days holds nothing this node can still reach).
    func leaveStandby(_ row: StandbyRow, deadline: Date, report: inout DrainSummary) async {
        if row.registered {
            await drainStandby(row.hubAID, reason: .manual, deadline: deadline, report: &report)
            if let c = standbyClient(row.hubAID),
               let r = try? await c.signedJSON(action: RelayAction.standbyLeave, path: "/v4/mailbox/standby:leave", json: JSONBody([:]), signer: ident.currentSigner()),
               r.status == 200, ((r.json?["pending"] as? NSNumber)?.intValue ?? 0) > 0 {
                store.bump("standby-left-pending")
            }
        }
        _ = try? store.db.transaction {
            try store.deleteStandby(row.hubAID)
            try store.db.exec("DELETE FROM inbox WHERE src=? AND state='handed'", [.text(row.hubAID)])
            try store.kvDelete("push_after." + row.hubAID)
        }
        standbyClients[row.hubAID] = nil
        pushGate.set(false, row.hubAID)
    }

    // MARK: drain

    /// Polls and acks every registered standby mailbox (a foreground drain whose standby push channel is live only acks). Rows of a
    /// hub that is no longer a standby are dropped once decided: nobody can take their acks.
    func drainStandbys(reason: NodeDrainReason, deadline: Date, report: inout DrainSummary) async {
        for row in store.standbys() where row.registered {
            guard deadline.timeIntervalSinceNow >= 5 else { report.finishedCleanly = false; break }
            await drainStandby(row.hubAID, reason: reason, deadline: deadline, report: &report)
        }
        _ = try? store.db.exec("DELETE FROM inbox WHERE src != '' AND state='handed' AND src NOT IN (SELECT hub_aid FROM standby)")
    }

    func drainStandby(_ sb: String, reason: NodeDrainReason, deadline: Date, report: inout DrainSummary) async {
        let limit = [.foreground, .launch, .manual, .continued, .processing].contains(reason) ? 100 : 20
        var seen = Set<Int64>()
        do {
            if pushGate.live(sb) && reason == .foreground {
                // the channel delivers this mailbox: decide what it left stored (also while the home hub is down), poll nothing
                processFetched(seen: &seen, report: &report, deadline: deadline)
                await handoffPending(&report)
                try await ackReady(&report, deadline: deadline, from: sb)
                return
            }
            var after: Int64 = 0
            while deadline.timeIntervalSinceNow >= 4 {
                let page = try await pollPage(after: after, limit: limit, deadline: deadline, from: sb)
                report.fetched += page.msgs.count
                try persist(page, from: sb)
                processFetched(seen: &seen, report: &report, deadline: deadline)
                await handoffPending(&report)
                try await ackReady(&report, deadline: deadline, from: sb)
                if !page.more || page.msgs.isEmpty { break }
                after = page.msgs.last?.id ?? 0
            }
            if var row = store.standby(sb), row.downSince != 0 { row.downSince = 0; try? store.saveStandby(row) }
        } catch let e as HubError {
            report.errors.append("standby:\(e.status):\(e.reason)")
            guard var row = store.standby(sb) else { return }
            if e.status == 401 && e.reason == "unauthorized" { row.registeredAt = 0; row.lastError = "unauthorized" }   // the row is gone there
            else if e.status >= 500 { markDown(&row, e.reason) }
            else { row.lastError = e.reason }
            try? store.saveStandby(row)
        } catch {
            report.errors.append("standby:\(error)")
            if var row = store.standby(sb) { markDown(&row, "transport"); try? store.saveStandby(row) }
        }
    }
}
