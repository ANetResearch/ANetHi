// Port of ANetCore seal/enckeys.go, seal/suite.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public enum Suite { public static let x25519: UInt8 = 1; public static let kidLen = 16 }

public struct EncKey: Equatable, Sendable {
    public var kid: [UInt8]
    public var suite: UInt8
    public var pub: [UInt8]
    public var notBefore: UInt64
    public var notAfter: UInt64

    /// kid = SHA-256("anet-enc-kid/v1" || u8(suite) || pub)[0:16]  (no 0x00)
    public static func kid(suite: UInt8, pub: [UInt8]) -> [UInt8] { Array(sha256(Array("anet-enc-kid/v1".utf8) + [suite] + pub).prefix(16)) }

    public init(suite: UInt8, pub: [UInt8], notBefore: UInt64, notAfter: UInt64) {
        self.kid = EncKey.kid(suite: suite, pub: pub); self.suite = suite; self.pub = pub; self.notBefore = notBefore; self.notAfter = notAfter
    }
    init(kid: [UInt8], suite: UInt8, pub: [UInt8], notBefore: UInt64, notAfter: UInt64) {
        self.kid = kid; self.suite = suite; self.pub = pub; self.notBefore = notBefore; self.notAfter = notAfter
    }
    public func validAt(_ now: UInt64) -> Bool { notBefore <= now && now < notAfter }

    func cborValue() -> CBOR { .map([1: .bstr(kid), 2: .uint(UInt64(suite)), 3: .bstr(pub), 4: .uint(notBefore), 5: .uint(notAfter)]) }

    func check() throws {
        if suite == 0 { throw WireError("bad-keyset", "suite 0 is not assigned") }
        if kid.count != Suite.kidLen { throw WireError("bad-keyset", "kid is not 16 bytes") }
        if suite == Suite.x25519 { if pub.count != 32 { throw WireError("bad-keyset", "public key has the wrong length for its suite") } }
        else if pub.isEmpty { throw WireError("bad-keyset", "public key is empty") }
        if kid != EncKey.kid(suite: suite, pub: pub) { throw WireError("bad-keyset", "kid does not match suite and public key") }
        if notAfter <= notBefore { throw WireError("bad-keyset", "not_after is not after not_before") }
        if notAfter - notBefore > Limits.maxKeyValidityMS { throw WireError("bad-keyset", "validity of \(notAfter - notBefore) ms exceeds 2 days") }
    }
}

public struct Mbox: Equatable, Sendable {
    public var epoch: UInt64
    public var pub: [UInt8]
    public init(epoch: UInt64, pub: [UInt8]) { self.epoch = epoch; self.pub = pub }
}

public struct EncKeySet: Equatable, Sendable {
    public static let type = "anet.enckeys/2"
    public var type = EncKeySet.type
    public var aid: String
    public var seq: UInt64
    public var keys: [EncKey]
    public var issuedAt: UInt64
    public var mbox: Mbox
    public init(aid: String, seq: UInt64, keys: [EncKey], issuedAt: UInt64, mbox: Mbox) { self.aid = aid; self.seq = seq; self.keys = keys; self.issuedAt = issuedAt; self.mbox = mbox }

    func cborValue() -> CBOR {
        .map([0: .text(type), 1: .text(aid), 2: .uint(seq), 3: .array(keys.map { $0.cborValue() }), 4: .uint(issuedAt),
              5: .map([1: .uint(mbox.epoch), 2: .bstr(mbox.pub)])])
    }
    public func marshal() throws -> [UInt8] { try CoreDet.encodeBytes(cborValue()) }

    func checkStructure() throws {
        func bad(_ s: String) -> WireError { WireError.badKeySet(s) }
        guard type == EncKeySet.type else { throw bad("type \"\(type)\", want \"\(EncKeySet.type)\"") }
        guard !aid.isEmpty else { throw bad("empty aid") }
        guard !keys.isEmpty, keys.count <= Limits.maxKeysPerSet else { throw bad("\(keys.count) keys, want 1..\(Limits.maxKeysPerSet)") }
        var seen = Set<[UInt8]>()
        for (i, k) in keys.enumerated() {
            do { try k.check() } catch let w as WireError { throw bad("key \(i): \(w.detail)") }
            guard seen.insert(k.kid).inserted else { throw bad("key \(i) repeats a kid") }
            if i > 0 && k.notBefore < keys[i - 1].notBefore { throw bad("keys not in ascending not_before order at \(i)") }
        }
        guard mbox.epoch != 0 else { throw bad("mbox epoch is 0, want 1 or more") }
        guard mbox.pub.count == 32 else { throw bad("mbox pub is \(mbox.pub.count) bytes, want 32") }
        guard !SmallOrder.isSmallOrder(mbox.pub) else { throw bad("mbox pub is a point of small order, under which anyone could sign capabilities") }
    }

    func checkValidAt(_ now: UInt64) throws {
        let t = now > UInt64.max - Limits.clockSkewMS ? UInt64.max : now + Limits.clockSkewMS
        for k in keys where k.notBefore <= t && t < k.notAfter { return }
        throw WireError.badKeySet("no key valid at now + clock skew")
    }

    static func decode(_ b: [UInt8]) throws -> EncKeySet {
        func bad(_ s: String) -> WireError { WireError.badKeySet(s) }
        let item: CBORItem
        do { item = try CoreDet.decodeStrict(b) } catch { throw bad("decode") }
        guard let o = try? CBORObject(item) else { throw bad("decode: not a CBOR map") }
        if let t = o[0], let typ = try? t.text(), typ != type { throw bad("type \"\(typ)\", want \"\(type)\"") }
        if let k = o.entries.keys.map(\.n).filter({ $0 >= 6 }).min() { throw bad("key \(k) is not a key of \(type)") }
        let names = ["t", "aid", "seq", "keys", "issued_at", "mbox"]
        for n in 0..<6 where o[UInt64(n)] == nil { throw bad("key \(n) (\(names[n])) is missing") }
        do {
            let keysItems = try o[3]!.array()
            let keys: [EncKey] = try keysItems.map { ki in
                let ko = try CBORObject(ki)
                try ko.requireClosed([1, 2, 3, 4, 5]) { WireError.cbor("enc key \($0)") }
                let suite = try ko[2]?.uint() ?? 0
                guard suite <= 255 else { throw WireError.cbor("suite") }
                return EncKey(kid: try ko[1]?.bytes() ?? [], suite: UInt8(suite), pub: try ko[3]?.bytes() ?? [], notBefore: try ko[4]?.uint() ?? 0, notAfter: try ko[5]?.uint() ?? 0)
            }
            let mo = try CBORObject(o[5]!)
            try mo.requireClosed([1, 2]) { WireError.cbor("mbox key \($0)") }
            let set = EncKeySet(aid: try o[1]!.text(), seq: try o[2]!.uint(), keys: keys, issuedAt: try o[4]!.uint(),
                                mbox: Mbox(epoch: try mo[1]?.uint() ?? 0, pub: try mo[2]?.bytes() ?? []))
            var s = set; s.type = try o[0]!.text()
            guard (try? s.marshal()) == b else {
                throw bad("not the canonical encoding of an \(type) (a key of an EncKey or the mbox is missing, or an encoding is not deterministic)")
            }
            return s
        } catch let w as WireError where w.reason == "bad-keyset" { throw w }
        catch { throw bad("decode: \(error)") }
    }
}

public struct SignedEncKeySet: Equatable, Sendable {
    public var set: [UInt8]
    public var keyStateSeq: UInt64
    public var sig: [UInt8]
    public init(set: [UInt8], keyStateSeq: UInt64, sig: [UInt8]) { self.set = set; self.keyStateSeq = keyStateSeq; self.sig = sig }
    public func marshal() throws -> [UInt8] { try CoreDet.encodeBytes(.map([1: .bstr(set), 2: .uint(keyStateSeq), 3: .bstr(sig)])) }

    public static func unmarshal(_ b: [UInt8]) throws -> SignedEncKeySet {
        func bad(_ s: String) -> WireError { WireError.badKeySet(s) }
        let o: CBORObject
        do { o = try CBORObject(CoreDet.decodeStrict(b)) } catch { throw bad("decode signed key set") }
        do { try o.requireClosed([1, 2, 3]) { WireError.cbor("key \($0)") } } catch { throw bad("decode signed key set: unknown key") }
        let names = [1: "set", 2: "key_state_seq", 3: "sig"]
        for n in 1...3 where o[UInt64(n)] == nil { throw bad("signed key set: key \(n) (\(names[n]!)) is missing") }
        do { return SignedEncKeySet(set: try o[1]!.bytes(), keyStateSeq: try o[2]!.uint(), sig: try o[3]!.bytes()) }
        catch { throw bad("decode signed key set") }
    }
}

public enum KeySets {
    public typealias SignFn = ([UInt8]) throws -> (sig: [UInt8], keyStateSeq: UInt64)

    public static func nextSeq(now: UInt64, last: UInt64) -> UInt64 { last == UInt64.max ? last : max(now, last + 1) }

    public static func sign(_ set: EncKeySet, sign: SignFn) throws -> SignedEncKeySet {
        try set.checkStructure()
        try set.checkValidAt(set.issuedAt)
        let b = try set.marshal()
        let (sig, seq) = try sign(b)
        guard sig.count == 64 else { throw WireError.invalid("signer returned \(sig.count) signature bytes, want 64") }
        return SignedEncKeySet(set: b, keyStateSeq: seq, sig: sig)
    }

    /// Content rules of `VerifyEncKeySet` after the caller has checked the signature (used directly by the stand-in-KEL vector).
    public static func verifyContent(_ signed: SignedEncKeySet, expectAID: String, now: UInt64) throws -> EncKeySet {
        let set = try EncKeySet.decode(signed.set)
        guard set.aid == expectAID else { throw WireError("aid-mismatch", "key set names \(set.aid), expected \(expectAID)") }
        try set.checkStructure()
        try set.checkValidAt(now)
        return set
    }

    /// Full verification: the KEL replays to `expectAID`, the signature is by the KEL tip key, then the content rules.
    public static func verify(_ signed: SignedEncKeySet, expectAID: String, kel: [SignedEvent], now: UInt64) throws -> EncKeySet {
        let set = try EncKeySet.decode(signed.set)
        let states: [KeyState]
        do { states = try KEL.replay(kel) } catch let w as WireError { throw WireError.badKEL("replay: \(w.detail)") }
        let tip = states[states.count - 1]
        guard tip.aid == expectAID else { throw WireError("aid-mismatch", "KEL replays to \(tip.aid), expected \(expectAID)") }
        guard set.aid == expectAID else { throw WireError("aid-mismatch", "key set names \(set.aid), expected \(expectAID)") }
        guard signed.sig.count == 64 else { throw WireError.badSig("signature is \(signed.sig.count) bytes, want 64") }
        guard signed.keyStateSeq < UInt64(states.count) else { throw WireError("bad-key-state", "key_state_seq \(signed.keyStateSeq) beyond KEL of \(states.count) events") }
        guard tip.status != .deactivated else { throw WireError("revoked-key", "AID is deactivated") }
        let ks = states[Int(signed.keyStateSeq)]
        guard ks.status == .active else { throw WireError("bad-key-state", "signed at key_state_seq \(signed.keyStateSeq), whose key was retired at \(ks.supersededAt); a key set needs the current key") }
        do { try KEL.verifyObject(kel, signerAID: expectAID, keyStateSeq: signed.keyStateSeq, msgTime: now, preimage: signed.set, sig: signed.sig) }
        catch let w as WireError { throw mapVErr(w) }
        try set.checkStructure()
        try set.checkValidAt(now)
        return set
    }

    /// Go `fromVErr`: identity.VErr reason -> seal reason.
    public static func mapVErr(_ w: WireError) -> WireError {
        switch w.reason {
        case "INVALID_SIGNATURE": return WireError("bad-sig", w.description)
        case "KEY_STATE_DOWNGRADE": return WireError("bad-key-state", w.description)
        case "REVOKED_KEY": return WireError("revoked-key", w.description)
        default: return WireError("bad-kel", w.description)
        }
    }

    /// The key to seal to: valid now, the latest started; failing that one valid within the clock skew, the earliest.
    public static func select(_ set: EncKeySet, now: UInt64) throws -> EncKey {
        var best: EncKey?
        for k in set.keys where k.suite == Suite.x25519 && k.validAt(now) {
            if best == nil || k.notBefore >= best!.notBefore { best = k }
        }
        if best == nil {
            let t = now > UInt64.max - Limits.clockSkewMS ? UInt64.max : now + Limits.clockSkewMS
            for k in set.keys where k.suite == Suite.x25519 && k.notBefore <= t && t < k.notAfter {
                if best == nil || k.notBefore < best!.notBefore { best = k }
            }
        }
        guard let b = best else { throw WireError("no-usable-key", "no key of a supported suite is valid at \(now)") }
        return EncKey(suite: b.suite, pub: b.pub, notBefore: b.notBefore, notAfter: b.notAfter)
    }
}

/// A private epoch key and its public descriptor.
public struct EncKeyPair: Equatable, Sendable {
    public var pub: EncKey
    public var sk: [UInt8]
    public init(pub: EncKey, sk: [UInt8]) { self.pub = pub; self.sk = sk }

    public static func derive(ikm: [UInt8], notBefore: UInt64, notAfter: UInt64) throws -> EncKeyPair {
        let kp = try RFC9180Suite1.deriveKeyPair(ikm: ikm)
        let k = EncKey(suite: Suite.x25519, pub: kp.pk, notBefore: notBefore, notAfter: notAfter)
        do { try k.check() } catch let w as WireError { throw WireError.invalid("key validity: \(w.detail)") }
        return EncKeyPair(pub: k, sk: kp.sk)
    }

    /// A fresh epoch key from the caller's randomness.
    public static func generate(random: RandomSource, notBefore: UInt64, notAfter: UInt64) throws -> EncKeyPair {
        let sk = random.bytes(32)
        let k = EncKey(suite: Suite.x25519, pub: try RFC9180Suite1.publicKey(sk: sk), notBefore: notBefore, notAfter: notAfter)
        try k.check()
        return EncKeyPair(pub: k, sk: sk)
    }
}
