// Port of ANetCore fedroster (roster.go, record.go) at v0.17.1: the federation roster, its key state, and hub records
// (connectivity v2 3.4.2, 3.4.3). ANet Open Source License, (c) 2026 Agent Network Research.
//
// Not ported: the token-key log's second-source rule (`Confirmed`, 4.3.2) and the ristretto255 check of token keys. A K1 node
// requests no tokens; it keeps the immutability rule (a changed `pub` for a stored hub and week is refused, `record-equivocation`).
import Foundation
import CryptoKit

/// The federation roster (3.4.2). `raw` holds the exact bytes the signature covers.
public struct Roster: Sendable, Equatable {
    public static let format = "anet-roster/1"
    public static let maxHubs = 64
    public static let maxLifetimeMS: UInt64 = 30 * Limits.dayMS
    /// A party keeps using its held roster up to 7 days past `expires`.
    public static let expiryGraceMS: UInt64 = 7 * Limits.dayMS
    public static let maxChain = 8
    public static let maxBytes = 64 << 10
    public static let maxRegionLen = 32
    public static let roleMailbox = "mailbox", roleRelay = "relay", roleSeed = "seed"

    public struct Hub: Sendable, Equatable {
        public var aid: String
        /// `https://` + DNS name, no port or path.
        public var api: String
        /// `https://` + DNS name + optional `:port` + `/`, or "" when the hub runs no relay.
        public var relay: String
        public var qadPort: UInt16
        public var region: String
        public var roles: [String]
        public func has(_ role: String) -> Bool { roles.contains { StrictJSON.same($0, role) } }
    }

    public var seq: UInt64
    public var issued: UInt64
    public var expires: UInt64
    public var hubs: [Hub]
    /// nil when `next_key` is "".
    public var nextKey: [UInt8]?
    public var raw: [UInt8]

    public func hub(_ aid: String) -> Hub? { hubs.first { StrictJSON.same($0.aid, aid) } }
    public func isMailboxHub(_ aid: String) -> Bool { hub(aid)?.has(Self.roleMailbox) ?? false }
    public func expired(_ now: UInt64) -> Bool { now > expires }
    public func usable(_ now: UInt64) -> Bool { now <= expires &+ Self.expiryGraceMS }

    /// `"anet-roster/1" || 0x00 || SHA-256(b)`: what the federation key signs.
    public static func message(_ b: [UInt8]) -> [UInt8] { Array(format.utf8) + [0] + Array(SHA256.hash(data: b)) }

    public static func verifySig(pub: [UInt8], bytes: [UInt8], sig: [UInt8]) -> Bool {
        pub.count == 32 && sig.count == 64 && Ed25519.verify(pub: pub, message: message(bytes), sig: sig)
    }

    /// Format and member rules of 3.4.2. Unknown members, at the top level and in hub entries, are ignored; known members keep
    /// strict types and a duplicate member is refused.
    public static func parse(_ b: [UInt8]) throws -> Roster {
        func bad(_ d: String) -> WireError { WireError("roster-format", "fedroster: not a valid roster: \(d)") }
        guard b.count <= maxBytes else { throw bad("\(b.count) bytes, over \(maxBytes)") }
        let v: StrictJSON
        do { v = try StrictJSON.parse(b) } catch { throw bad("\(error)") }
        try DirectoryJSON.members(v, required: ["format", "seq", "issued", "expires", "hubs", "next_key"], allowed: nil, bad: bad)
        guard let f = v.member("format")?.text, StrictJSON.same(f, format) else { throw bad("format is not \"\(format)\"") }
        guard let seq = v.member("seq")?.uint else { throw bad("seq is not a uint") }
        guard let issued = v.member("issued")?.uint else { throw bad("issued is not a uint") }
        guard let expires = v.member("expires")?.uint else { throw bad("expires is not a uint") }
        guard issued <= expires else { throw bad("issued is after expires") }
        guard expires - issued <= maxLifetimeMS else { throw bad("expires is more than 30 days after issued") }
        guard let nk = v.member("next_key")?.text else { throw bad("next_key is not a string") }
        var next: [UInt8]?
        if !nk.isEmpty {
            guard let k = B64URL.decodeStrict(nk, count: 32) else { throw bad("next_key is not 32 bytes of unpadded base64url") }
            guard !SmallOrder.isSmallOrder(k) else { throw bad("next_key is a key of small order") }
            next = k
        }
        guard let arr = v.member("hubs")?.items, (1...maxHubs).contains(arr.count) else { throw bad("hubs is not an array of 1-\(maxHubs) entries") }
        var hubs: [Hub] = []
        var seen = Set<String>()
        for (i, hv) in arr.enumerated() {
            let h: Hub
            do { h = try parseHub(hv) } catch let w as WireError { throw bad("hubs[\(i)]: \(w.detail)") }
            // relay is compared without an explicit :443, so that one relay cannot appear as two under two spellings
            var relay = ""
            if !h.relay.isEmpty {
                relay = String(h.relay.dropLast())
                if relay.hasSuffix(":443") { relay = String(relay.dropLast(4)) }
            }
            for k in ["aid " + h.aid, "api " + h.api, "relay " + relay] where k != "relay " {
                guard seen.insert(k).inserted else { throw bad("hubs[\(i)]: \(k) repeats an earlier entry") }
            }
            hubs.append(h)
        }
        return Roster(seq: seq, issued: issued, expires: expires, hubs: hubs, nextKey: next, raw: b)
    }

    static func parseHub(_ v: StrictJSON) throws -> Hub {
        func bad(_ d: String) -> WireError { WireError("roster-format", d) }
        try DirectoryJSON.members(v, required: ["aid", "api", "region", "roles"], allowed: nil, bad: bad)
        guard let aid = v.member("aid")?.text, AID.isValid(aid) else { throw bad("aid is not an AID") }
        guard let api = v.member("api")?.text else { throw bad("api is not a string") }
        guard api.hasPrefix("https://"), HostRules.validDNSName(String(api.dropFirst(8))) else {
            throw bad("api \"\(api)\" is not https:// and a lowercase DNS name without port or path")
        }
        var relay = ""
        if let rv = v.member("relay") {
            guard let r = rv.text else { throw bad("relay is not a string") }
            do { try PeerCred.validRelayURL(r, pinned: false) } catch let w as WireError { throw bad("relay: \(w.detail)") }
            relay = r
        }
        var qad: UInt16 = 0
        if let qv = v.member("qad_port") {
            guard let p = qv.uint, (1...65535).contains(p) else { throw bad("qad_port is not a port from 1 to 65535") }
            guard !relay.isEmpty else { throw bad("qad_port without relay") }
            qad = UInt16(p)
        }
        guard let region = v.member("region")?.text, region.utf8.count <= maxRegionLen else { throw bad("region is not a string of at most \(maxRegionLen) bytes") }
        guard let rolesV = v.member("roles")?.items else { throw bad("roles is not an array") }
        var roles: [String] = []
        for rv in rolesV {
            guard let role = rv.text else { throw bad("roles holds a non-string") }
            guard [roleMailbox, roleRelay, roleSeed].contains(where: { StrictJSON.same($0, role) }) else { throw bad("role \"\(role)\" is not one of mailbox, relay, seed") }
            guard !roles.contains(where: { StrictJSON.same($0, role) }) else { throw bad("role \"\(role)\" twice") }
            roles.append(role)
        }
        if roles.contains(where: { StrictJSON.same($0, roleRelay) }) && relay.isEmpty { throw bad("role relay without relay") }
        return Hub(aid: aid, api: api, relay: relay, qadPort: qad, region: region, roles: roles)
    }
}

/// A document with its signature, as `GET /v4/hubs` carries them.
public struct SignedDoc: Sendable, Equatable {
    public var bytes: [UInt8]
    public var sig: [UInt8]
    public init(bytes: [UInt8], sig: [UInt8]) { self.bytes = bytes; self.sig = sig }
}

/// A party's federation key state (3.4.2): the current federation key, the roster it holds, and the key epoch of the build that
/// started it (rule 7). Without state, `current` is nil and the first roster verifies under one of the configured (compiled) keys.
public struct RosterKeyState: Sendable, Equatable {
    public var current: [UInt8]?
    public var held: Roster?
    public var heldSig: [UInt8]
    public var epoch: UInt64
    public init(current: [UInt8]? = nil, held: Roster? = nil, heldSig: [UInt8] = [], epoch: UInt64 = 0) {
        self.current = current; self.held = held; self.heldSig = heldSig; self.epoch = epoch
    }

    /// `StartKeyState` (rule 7): a build whose key epoch is higher than the persisted state's discards the key state and the held
    /// roster and proceeds as a party without state at its own epoch; an equal or lower build epoch keeps the state as it is.
    public static func start(_ persisted: RosterKeyState, binaryEpoch: UInt64) -> RosterKeyState {
        binaryEpoch > persisted.epoch ? RosterKeyState(epoch: binaryEpoch) : persisted
    }

    /// The held roster's `next_key` while it is pending at `now` (until the held roster's `expires` plus 7 days), else nil.
    public func pending(_ now: UInt64) -> [UInt8]? {
        guard let h = held, let k = h.nextKey, now <= h.expires &+ Roster.expiryGraceMS else { return nil }
        return k
    }

    /// `KeyState.Accept`: applies `chain` (oldest first, at most 8) and then `roster`; returns the new state, `self` unchanged.
    public func accept(_ roster: SignedDoc, chain: [SignedDoc] = [], compiled: [[UInt8]], now: UInt64) throws -> RosterKeyState {
        guard chain.count <= Roster.maxChain else { throw WireError("roster-chain", "fedroster: invalid roster chain: \(chain.count) rosters, at most \(Roster.maxChain)") }
        guard compiled.count <= 2 else { throw WireError("roster-keys", "fedroster: \(compiled.count) compiled federation keys, at most 2") }
        var cur = self
        for (i, c) in chain.enumerated() {
            let next: RosterKeyState
            do { next = try cur.step(c, compiled: compiled, now: now) }
            catch let w as WireError { throw WireError("roster-chain", "fedroster: invalid roster chain: element \(i): \(w.detail)") }
            let following = i + 1 < chain.count ? chain[i + 1] : roster
            guard let nk = next.held?.nextKey, Roster.verifySig(pub: nk, bytes: following.bytes, sig: following.sig) else {
                throw WireError("roster-chain", "fedroster: invalid roster chain: element \(i) does not name the key that signs the roster after it")
            }
            cur = next
        }
        let next = try cur.step(roster, compiled: compiled, now: now)
        if let h = next.held, h.expired(now) { throw WireError("roster-expired", "fedroster: the roster has expired: expires \(h.expires), now \(now)") }
        return next
    }

    func step(_ d: SignedDoc, compiled: [[UInt8]], now: UInt64) throws -> RosterKeyState {
        let r = try Roster.parse(d.bytes)
        if let h = held {
            if r.seq < h.seq || (r.seq == h.seq && r.raw != h.raw) {
                throw WireError("roster-rollback", "fedroster: roster rollback: seq \(r.seq), held \(h.seq)")
            }
            if r.seq == h.seq {
                guard let c = current, Roster.verifySig(pub: c, bytes: d.bytes, sig: d.sig) else { throw Self.sigError }
                return self
            }
        }
        var key: [UInt8]?
        if let c = current, Roster.verifySig(pub: c, bytes: d.bytes, sig: d.sig) {
            key = c
        } else if current != nil, let h = held, let nk = h.nextKey, Roster.verifySig(pub: nk, bytes: d.bytes, sig: d.sig) {
            guard pending(now) != nil else {
                throw WireError("roster_key_void", "fedroster: the roster is signed by a void next_key (roster_key_void): the held roster (seq \(h.seq)) named it until \(h.expires &+ Roster.expiryGraceMS), now \(now)")
            }
            key = nk
        } else if current == nil {
            key = compiled.first { Roster.verifySig(pub: $0, bytes: d.bytes, sig: d.sig) }
        }
        guard let key else { throw Self.sigError }
        return RosterKeyState(current: key, held: r, heldSig: d.sig, epoch: epoch)
    }

    static let sigError = WireError("roster-signature", "fedroster: the roster signature does not verify under the federation key state")
}

/// A hub record (3.4.3).
public struct HubRecord: Sendable, Equatable {
    public static let format = "anet-hub-record/1"
    public static let maxBytes = 16 << 10
    public static let maxLifetimeMS: UInt64 = 6 * Limits.hourMS
    public static let maxPushURLs = 4
    public static let maxTokenKeys = 2
    public static let maxWireVersions = 8
    public static let tokenWeekMS: UInt64 = 7 * Limits.dayMS
    public static let maxSkewMS: UInt64 = UInt64(RelayAuth.maxSkewMillis)
    public static let open = "open", closed = "closed", up = "up", down = "down"

    public struct Relay: Sendable, Equatable { public var url: String; public var qadPort: UInt16; public var state: String }
    public struct TokenKey: Sendable, Equatable { public var kid: UInt64; public var pub: [UInt8] }

    public var aid: String
    public var seq: UInt64
    public var ts: UInt64
    public var exp: UInt64
    public var wire: [UInt64]
    public var api: String
    public var push: [String]
    public var relay: Relay?
    public var register: String
    public var standby: String
    public var tokens: [TokenKey]
    public var raw: [UInt8]

    /// `"anet-hub-record/1" || 0x00 || SHA-256(b)`: what the hub's current KEL key signs.
    public static func message(_ b: [UInt8]) -> [UInt8] { Array(format.utf8) + [0] + Array(SHA256.hash(data: b)) }

    /// Format and member rules of 3.4.3. Unknown members are refused (the record is the hub's own document).
    public static func parse(_ b: [UInt8]) throws -> HubRecord {
        func bad(_ d: String) -> WireError { WireError("record-refused", "fedroster: hub record refused: \(d)") }
        guard b.count <= maxBytes else { throw bad("\(b.count) bytes, over \(maxBytes)") }
        let v: StrictJSON
        do { v = try StrictJSON.parse(b) } catch { throw bad("\(error)") }
        let all = ["format", "aid", "seq", "ts", "exp", "wire", "api", "push", "mailbox", "tokens"]
        try DirectoryJSON.members(v, required: all, allowed: all + ["relay"], bad: bad)
        guard let f = v.member("format")?.text, StrictJSON.same(f, format) else { throw bad("format is not \"\(format)\"") }
        guard let aid = v.member("aid")?.text, AID.isValid(aid) else { throw bad("aid is not an AID") }
        guard let seq = v.member("seq")?.uint, let ts = v.member("ts")?.uint, let exp = v.member("exp")?.uint else { throw bad("seq, ts or exp is not a uint") }
        guard exp >= ts, exp - ts <= maxLifetimeMS else { throw bad("exp is not within 6 h after ts") }
        guard let wv = v.member("wire")?.items, (1...maxWireVersions).contains(wv.count) else { throw bad("wire is not an array of 1-\(maxWireVersions) versions") }
        var wire: [UInt64] = []
        for w in wv {
            guard let n = w.uint else { throw bad("wire holds a non-uint") }
            guard !wire.contains(n) else { throw bad("wire \(n) twice") }
            wire.append(n)
        }
        guard let api = v.member("api")?.text else { throw bad("api is not a string") }
        guard let pv = v.member("push")?.items, (1...maxPushURLs).contains(pv.count) else { throw bad("push is not an array of 1-\(maxPushURLs) URLs") }
        var push: [String] = []
        for p in pv {
            guard let u = p.text else { throw bad("push holds a non-string") }
            guard !push.contains(where: { StrictJSON.same($0, u) }) else { throw bad("push URL \"\(u)\" twice") }
            push.append(u)
        }
        var relay: Relay?
        if let rv = v.member("relay") {
            try DirectoryJSON.members(rv, required: ["url", "state"], allowed: ["url", "qad_port", "state"], bad: bad)
            guard let url = rv.member("url")?.text else { throw bad("relay.url is not a string") }
            var qad: UInt16 = 0
            if let q = rv.member("qad_port") {
                guard let p = q.uint, (1...65535).contains(p) else { throw bad("relay.qad_port is not a port from 1 to 65535") }
                qad = UInt16(p)
            }
            guard let st = rv.member("state")?.text, StrictJSON.same(st, up) || StrictJSON.same(st, down) else { throw bad("relay.state is not up or down") }
            relay = Relay(url: url, qadPort: qad, state: st)
        }
        guard let mb = v.member("mailbox") else { throw bad("mailbox is missing") }
        try DirectoryJSON.members(mb, required: ["register", "standby"], allowed: ["register", "standby"], bad: bad)
        guard let reg = mb.member("register")?.text, StrictJSON.same(reg, open) || StrictJSON.same(reg, closed) else { throw bad("mailbox.register is not open or closed") }
        guard let sb = mb.member("standby")?.text, StrictJSON.same(sb, open) || StrictJSON.same(sb, closed) else { throw bad("mailbox.standby is not open or closed") }
        guard let tv = v.member("tokens")?.items, (1...maxTokenKeys).contains(tv.count) else { throw bad("tokens is not an array of 1-\(maxTokenKeys) keys") }
        let week = ts / tokenWeekMS
        var tokens: [TokenKey] = []
        for t in tv {
            try DirectoryJSON.members(t, required: ["kid", "pub"], allowed: ["kid", "pub"], bad: bad)
            guard let kid = t.member("kid")?.uint else { throw bad("tokens.kid is not a uint") }
            guard kid == week || kid == week + 1 else { throw bad("tokens.kid \(kid) is neither the week of ts (\(week)) nor the next") }
            guard !tokens.contains(where: { $0.kid == kid }) else { throw bad("tokens.kid \(kid) twice") }
            guard let ps = t.member("pub")?.text, let pub = B64URL.decodeStrict(ps, count: 32) else { throw bad("tokens.pub is not 32 bytes of unpadded base64url") }
            guard pub.contains(where: { $0 != 0 }) else { throw bad("tokens.pub of kid \(kid) is the identity element") }
            tokens.append(TokenKey(kid: kid, pub: pub))
        }
        return HubRecord(aid: aid, seq: seq, ts: ts, exp: exp, wire: wire, api: api, push: push, relay: relay, register: reg, standby: sb, tokens: tokens, raw: b)
    }

    /// `VerifyRecord` without the second-source log: the record parses; the roster lists its hub; the served and the held KEL each
    /// replay as an active hub KEL of that AID and one extends the other (otherwise `record-kel-fork`); the signature verifies under
    /// the current key of the longer KEL; no token key differs from a stored one (`record-equivocation`, checked right after the
    /// signature); api, relay and every push URL agree with the roster (SR-1); `seq` is not below the held record's (equal only
    /// with identical bytes); `ts` at most 5 minutes ahead; not expired. Returns the record and the KEL to hold from now on.
    public static func verify(_ doc: SignedDoc, roster: Roster, kel served: [SignedEvent], heldKEL: [SignedEvent], heldRecord: HubRecord?,
                              tokenKey: (String, UInt64) -> [UInt8]?, now: UInt64) throws -> (record: HubRecord, kel: [SignedEvent]) {
        let r = try parse(doc.bytes)
        func bad(_ d: String) -> WireError { WireError("record-refused", "fedroster: hub record refused: \(r.aid): \(d)") }
        guard let h = roster.hub(r.aid) else { throw bad("not a roster hub") }
        for (name, k) in [("served", served), ("held", heldKEL)] where !k.isEmpty {
            do { _ = try hubKELKey(k, aid: r.aid) } catch let w as WireError { throw bad("the \(name) KEL: \(w.detail)") }
        }
        let use = try chooseKEL(held: heldKEL, served: served)
        let key: [UInt8]
        do { key = try hubKELKey(use, aid: r.aid) } catch let w as WireError { throw bad(w.detail) }
        guard doc.sig.count == 64, Ed25519.verify(pub: key, message: message(doc.bytes), sig: doc.sig) else {
            throw bad("the signature does not verify under the hub's current KEL key")
        }
        for t in r.tokens {
            if let old = tokenKey(r.aid, t.kid), old != t.pub {
                throw WireError("record-equivocation", "fedroster: hub record equivocation: a token key changed for a stored kid: hub \(r.aid), kid \(t.kid) (record seq \(r.seq))")
            }
        }
        guard StrictJSON.same(r.api, h.api) else { throw bad("api \"\(r.api)\", the roster has \"\(h.api)\"") }
        if let rl = r.relay, h.relay.isEmpty || !StrictJSON.same(rl.url, h.relay) || rl.qadPort != h.qadPort { throw bad("relay disagrees with the roster") }
        for u in r.push where !allowedPushURLs(h).contains(where: { StrictJSON.same($0, u) }) {
            throw bad("push URL \"\(u)\" is not on the roster api host or the roster relay authority")
        }
        if let p = heldRecord, StrictJSON.same(p.aid, r.aid), r.seq < p.seq || (r.seq == p.seq && r.raw != p.raw) {
            throw bad("seq \(r.seq) after held seq \(p.seq)")
        }
        if r.ts > now && r.ts - now > maxSkewMS { throw bad("ts \(r.ts) is ahead of the clock (\(now))") }
        guard now <= r.exp else { throw bad("expired at \(r.exp)") }
        return (r, use)
    }

    /// The push URLs a roster entry allows (SR-1): `wss://` + the api host + `/v4/push`, and `wss://` + the relay authority +
    /// `/v4/push` when the hub runs a relay.
    public static func allowedPushURLs(_ h: Roster.Hub) -> [String] {
        var api = h.api
        if api.hasSuffix(":443") { api = String(api.dropLast(4)) }
        var out = ["wss://" + String(api.dropFirst("https://".count)) + PushSub.path]
        if !h.relay.isEmpty {
            var a = String(h.relay.dropFirst("https://".count))
            if a.hasSuffix("/") { a = String(a.dropLast()) }
            out.append("wss://" + a + PushSub.path)
        }
        return out
    }

    /// The current key of `kel` when it is the KEL of the hub `aid` with one active Ed25519 key.
    public static func hubKELKey(_ kel: [SignedEvent], aid: String) throws -> [UInt8] {
        let states: [KeyState]
        do { states = try KEL.replay(kel) } catch { throw WireError("record-refused", "does not replay: \(error)") }
        guard let tip = states.last else { throw WireError("record-refused", "no events") }
        guard StrictJSON.same(tip.aid, aid) else { throw WireError("record-refused", "is \(tip.aid)'s, not \(aid)'s") }
        guard tip.toad == 0 else { throw WireError("record-refused", "is not a hub's") }
        guard tip.status == .active, let k = tip.currentKey, k.count == 32 else { throw WireError("record-refused", "has no active key") }
        return k
    }

    /// The longer of `held` and `served` when one is a prefix of the other, `served` when nothing is held; a fork throws.
    static func chooseKEL(held: [SignedEvent], served: [SignedEvent]) throws -> [SignedEvent] {
        if held.isEmpty { return served }
        if served.isEmpty { return held }
        do { try KEL.extends(old: held, next: served); return served }
        catch let w as WireError where w.reason == "kel-rollback" { return held }
        catch let w as WireError where w.reason == "kel-fork" { throw WireError("record-kel-fork", "fedroster: the hub's KELs fork: \(w.detail)") }
        catch { throw WireError("record-refused", "fedroster: hub record refused: the served KEL: \(error)") }
    }
}

enum DirectoryJSON {
    /// Go `strictjson.Value.Members`: an object holding every `required` member; with `allowed` nil, unknown members are ignored,
    /// otherwise a member outside `allowed` is refused.
    static func members(_ v: StrictJSON, required: [String], allowed: [String]?, bad: (String) -> WireError) throws {
        guard v.isObject else { throw bad("not an object") }
        for r in required where v.member(r) == nil { throw bad("member \"\(r)\" is missing") }
        if let allowed {
            for n in v.memberNames where !allowed.contains(where: { StrictJSON.same($0, n) }) { throw bad("unknown member \"\(n)\"") }
        }
    }
}
