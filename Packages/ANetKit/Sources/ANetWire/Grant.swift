// Port of ANetCore seal/grant.go and the capability decoders of seal/access.go (v0.17.1): inner key 14 with the wire-4 keys of
// connectivity v2 section 4.2.1. ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// A capability as outer key 7 and a grant carry it: the CoreDet `CapBody` and the owner's mailbox-key signature over it.
public struct Cap: Equatable, Sendable {
    public var body: [UInt8]
    public var sig: [UInt8]

    static func decode(_ raw: [UInt8]) throws -> Cap {
        func bad(_ s: String) -> WireError { WireError("access-invalid", "cap: \(s)") }
        guard raw.first.map({ $0 >> 5 == 5 }) == true, let m = try? Fields.decode(raw) else { throw bad("not a canonical CBOR map") }
        if let k = m.keys.filter({ $0 < 1 || $0 > 2 }).min() { throw bad("key \(k)") }
        guard let body = try? Fields.bytes(m, 1) else { throw bad("body is not a byte string") }
        guard let sig = try? Fields.bytes(m, 2) else { throw bad("sig is not a byte string") }
        guard sig.count == Limits.sigLen else { throw bad("sig is \(sig.count) bytes, want 64") }
        return Cap(body: body, sig: sig)
    }
}

/// What a capability says (core section 2.1). Every key 0-6 is required; nothing else is allowed.
public struct CapBody: Equatable, Sendable {
    public static let type = "anet.cap/1"
    public static let classContact: UInt64 = 1, classStranger: UInt64 = 2
    public static let capIDLen = 16
    public static let expGraceMS: UInt64 = 5 * Limits.minuteMS
    public static let expMaxAheadMS: UInt64 = 31 * Limits.dayMS

    public var t: String
    public var owner: String
    public var epoch: UInt64
    public var capID: [UInt8]
    public var cls: UInt64
    public var capExp: UInt64
    public var holder: [UInt8]

    func cborValue() -> CBOR {
        .map([0: .text(t), 1: .text(owner), 2: .uint(epoch), 3: .bstr(capID), 4: .uint(cls), 5: .uint(capExp), 6: .bstr(holder)])
    }

    /// Go `decodeCapBody`: exactly keys 0-6 with their types, a 16-byte cap_id, a 32-byte holder key not of small order, and the
    /// bytes are the CoreDet encoding of what they decode to.
    static func decode(_ b: [UInt8]) throws -> CapBody {
        func bad(_ s: String) -> WireError { WireError("access-invalid", "cap body: \(s)") }
        guard b.first.map({ $0 >> 5 == 5 }) == true, let m = try? Fields.decode(b) else { throw bad("not a canonical CBOR map") }
        if let k = m.keys.filter({ $0 > 6 }).min() { throw bad("key \(k), which anet.cap/1 does not name") }
        let c: CapBody
        do {
            c = CapBody(t: try Fields.text(m, 0), owner: try Fields.text(m, 1), epoch: try Fields.uint(m, 2), capID: try Fields.bytes(m, 3),
                        cls: try Fields.uint(m, 4), capExp: try Fields.uint(m, 5), holder: try Fields.bytes(m, 6))
        } catch { throw bad("\(error)") }
        guard c.capID.count == capIDLen else { throw bad("cap_id is \(c.capID.count) bytes, want 16") }
        guard c.holder.count == 32 else { throw bad("holder is \(c.holder.count) bytes, want 32") }
        guard !SmallOrder.isSmallOrder(c.holder) else { throw bad("holder is a point of small order (CORE-K8a)") }
        guard (try? CoreDet.encodeBytes(c.cborValue())) == b else { throw bad("not the CoreDet encoding of its content (CORE-E2)") }
        return c
    }

    static func expInWindow(_ capExp: UInt64, now: UInt64) -> Bool {
        let lo = now > expGraceMS ? now - expGraceMS : 0
        let hi = now > UInt64.max - expMaxAheadMS ? UInt64.max : now + expMaxAheadMS
        return lo <= capExp && capExp <= hi
    }
}

/// Inner key 14 (core section 2.3, connectivity v2 section 4.2.1). Key 5 (`p2p`, retired) is type-checked, its placement judged
/// and its value ignored; key 7 is the issuer's PeerCred; key 8 its 0-2 standby hubs (the empty array states that the issuer parses
/// keys 7 and 8).
public struct Grant: Equatable, Sendable {
    public static let maxMboxEntries = 2
    public static let maxP2PAddrLen = 262

    public var cap: Cap
    public var holderSeed: [UInt8]
    public var home: String
    public var ix: String?
    public var pay: Bool?
    public var peer: PeerCred?
    /// Key 8: nil when absent, `[]` for the empty array.
    public var mbox: [String]?
    /// Key 5 was present (its value is ignored).
    public var hadP2P = false

    /// True when the grant carries key 7 or key 8 (the empty array included): the sender parses the wire-4 keys (section 4.2.3).
    public var carriesV2Keys: Bool { peer != nil || mbox != nil }

    /// Go `decodeGrant`, step 1 of SSR-W7.
    public static func decode(_ raw: [UInt8]) throws -> Grant {
        func bad(_ s: String) -> WireError { WireError("access-invalid", "decode: grant \(s)") }
        guard raw.first.map({ $0 >> 5 == 5 }) == true else { throw bad("is not a CBOR map") }
        let m: Fields.Map
        do { m = try Fields.decode(raw) } catch { throw bad("\(error)") }
        if let k = m.keys.filter({ $0 < 1 || $0 > 8 }).min() { throw bad("has key \(k)") }
        guard let capRaw = m[1] else { throw bad("field 1 (cap) missing") }
        let cap: Cap
        do { cap = try Cap.decode(capRaw) } catch let w as WireError { throw bad(w.detail) }
        let seed: [UInt8], home: String
        do { seed = try Fields.bytes(m, 2) } catch { throw bad("holder_seed: \(error)") }
        guard seed.count == 32 else { throw bad("holder_seed is \(seed.count) bytes, want 32") }
        do { home = try Fields.text(m, 3) } catch { throw bad("home: \(error)") }
        guard AID.isValid(home) else { throw bad("home is not an AID") }
        var g = Grant(cap: cap, holderSeed: seed, home: home)
        if m[4] != nil { do { g.ix = try Fields.text(m, 4) } catch { throw bad("ix: \(error)") } }
        if m[5] != nil {
            let a: String
            do { a = try Fields.text(m, 5) } catch { throw bad("p2p: \(error)") }
            try checkP2PAddr(a)
            g.hadP2P = true
        }
        if let raw6 = m[6] {
            switch raw6 { case [0xf5]: g.pay = true; case [0xf4]: g.pay = false; default: throw bad("pay: field 6 is not a boolean") }
        }
        if let raw7 = m[7] {
            do { g.peer = try PeerCred.decode(raw7) } catch let w as WireError { throw bad("peer: \(w.detail)") }
        }
        if let raw8 = m[8] { g.mbox = try decodeMbox(raw8, home: home) }
        return g
    }

    /// Key 8: a canonical array of 0-2 text strings, each an AID, distinct, none equal to key 3.
    static func decodeMbox(_ raw: [UInt8], home: String) throws -> [String] {
        func bad(_ s: String) -> WireError { WireError("access-invalid", "decode: grant mbox \(s)") }
        guard raw.first.map({ $0 >> 5 == 4 }) == true, let it = try? CoreDet.decodeStrict(raw), case .array = it.value else { throw bad("(key 8) is not an array") }
        guard it.elements.count <= maxMboxEntries else { throw bad("has \(it.elements.count) entries, at most 2") }
        var out: [String] = []
        for (i, e) in it.elements.enumerated() {
            guard let v = try? e.text() else { throw bad("entry \(i) is not a text string") }
            guard AID.isValid(v) else { throw bad("entry \(i) is not an AID") }
            guard v != home else { throw bad("entry \(i) is the home hub (key 3)") }
            guard !out.contains(v) else { throw bad("entry \(i) repeats an earlier one") }
            out.append(v)
        }
        return out
    }

    /// The rule of the retired key 5: at most 262 bytes, `host:port` as Go's net.SplitHostPort splits it, host not empty, port 1-65535.
    static func checkP2PAddr(_ a: String) throws {
        func bad(_ s: String) -> WireError { WireError("access-invalid", "decode: grant p2p: \(s)") }
        guard a.utf8.count <= maxP2PAddrLen else { throw bad("\(a.utf8.count) bytes, over 262") }
        guard let (host, port) = splitHostPort(a) else { throw bad("not host:port") }
        guard !host.isEmpty else { throw bad("no host") }
        let u = Array(port.utf8)
        var n = 0
        for c in u {
            guard c >= 0x30 && c <= 0x39, n <= 65535 else { n = -1; break }
            n = n * 10 + Int(c - 0x30)
        }
        guard !u.isEmpty, n >= 1, n <= 65535 else { throw bad("port is not a number from 1 to 65535") }
    }

    /// Go `net.SplitHostPort`: `host:port` or `[host]:port`; the host may not contain `[`, `]`, and only a bracketed host may contain `:`.
    static func splitHostPort(_ s: String) -> (String, String)? {
        let u = Array(s.utf8)
        guard let colon = u.lastIndex(of: 0x3a) else { return nil }
        let host: ArraySlice<UInt8>
        var j = 0, k = 0
        if u.first == UInt8(ascii: "[") {
            guard let end = u.firstIndex(of: UInt8(ascii: "]")) else { return nil }
            if end + 1 == u.count || end + 1 != colon { return nil }
            host = u[1..<end]
            j = 1; k = end + 1
        } else {
            host = u[0..<colon]
            if host.contains(0x3a) { return nil }
        }
        if u[j...].contains(UInt8(ascii: "[")) || u[k...].contains(UInt8(ascii: "]")) { return nil }
        return (String(decoding: host, as: UTF8.self), String(decoding: u[(colon + 1)...], as: UTF8.self))
    }

    /// Rule 8 of SSR-W7 as wire 4 has it: keys 5 and 7 only in a contact peer capability (class contact, no key 4); key 6 only
    /// without key 4; key 8 entries only in a capability of class contact (the empty array anywhere).
    static func placement(_ g: Grant, _ body: CapBody) -> (step: String, detail: String)? {
        let contactPeer = body.cls == CapBody.classContact && g.ix == nil
        if g.hadP2P && !contactPeer { return ("p2p", "p2p is only for a contact peer capability (class contact, no ix)") }
        if g.pay != nil && g.ix != nil { return ("pay", "pay is only for a peer capability (no ix)") }
        if g.peer != nil && !contactPeer { return ("peer", "peer is only for a contact peer capability (class contact, no ix)") }
        if let mb = g.mbox, !mb.isEmpty, body.cls != CapBody.classContact {
            return ("mbox", "mbox entries are only for a capability of class contact; any other grant carries the empty array")
        }
        return nil
    }

    /// Go `CheckGrant`: inner key 14 of a message whose signature and attached key set the receiver verified. `keys` is the
    /// sender's verified key set; `now` the arrival time. The steps run in the order of SSR-W7 and the first that fails is reported
    /// as `access-invalid` with the step's name first in the detail. A failure never refuses the message (CORE-K4): the caller
    /// ignores the grant.
    public static func check(_ inner: SealedInner, keys: EncKeySet?, now: UInt64) throws -> (grant: Grant, body: CapBody) {
        func bad(_ step: String, _ d: String) -> WireError { WireError("access-invalid", step + ": " + d) }
        guard let raw = inner.grant else { throw bad("decode", "no grant") }
        let g: Grant
        do { g = try decode(raw) } catch let w as WireError { throw bad("decode", w.detail) }
        let body: CapBody
        do { body = try CapBody.decode(g.cap.body) } catch let w as WireError { throw bad("body", w.detail) }
        guard body.t == CapBody.type else { throw bad("type", "type \(body.t), want anet.cap/1") }
        guard body.owner == inner.from else { throw bad("owner", "issued by another AID than the sender") }
        guard let keys, keys.aid == inner.from else { throw bad("keys", "no verified key set of the sender") }
        guard keys.mbox.epoch != 0, body.epoch == keys.mbox.epoch else { throw bad("epoch", "signed at epoch \(body.epoch), the key set has \(keys.mbox.epoch)") }
        guard keys.mbox.pub.count == 32, !SmallOrder.isSmallOrder(keys.mbox.pub), Ed25519.verify(pub: keys.mbox.pub, message: g.cap.body, sig: g.cap.sig) else {
            throw bad("sig", "the signature is not by the sender's mailbox key")
        }
        guard (try? Ed25519.publicKey(seed: g.holderSeed)) == body.holder else { throw bad("holder", "the holder seed is not the key of the capability's holder") }
        guard body.cls == CapBody.classContact || body.cls == CapBody.classStranger else { throw bad("class", "class \(body.cls)") }
        guard CapBody.expInWindow(body.capExp, now: now) else { throw bad("exp", "cap_exp \(body.capExp) outside the window at \(now)") }
        if let ix = g.ix, ix != inner.ix { throw bad("ix", "one-shot for another interaction") }
        if let p = placement(g, body) { throw bad(p.step, p.detail) }
        if let peer = g.peer {
            do { try peer.checkTime(capExp: body.capExp, msgTS: inner.ts) } catch let w as WireError { throw bad("peer", w.detail) }
        }
        return (g, body)
    }
}
