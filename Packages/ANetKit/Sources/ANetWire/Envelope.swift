// Port of ANetCore seal/envelope.go (v0.16.2), layer 1 only. ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public struct SealedOuter: Equatable, Sendable {
    public var to: String
    public var suite: UInt8
    public var kid: [UInt8]
    public var enc: [UInt8]
    public var ct: [UInt8]
    public var access: Access
    public var exp: UInt64?
}

/// What `Envelope.open` returns on success.
public struct OpenedEnvelope: Sendable {
    public let outer: SealedOuter
    public let inner: SealedInner
    public let kel: [SignedEvent]
    /// The signature preimage M (spec 7.3), ready for `Envelope.verifyInnerSig`.
    public let preimage: [UInt8]
    public let ackKey: AckKey
    public let layers: Int
}

/// An open failure. After layer 1 opened, `ackKey` is set: every later failure can still be answered with a refusal token.
public struct OpenFailure: Error, CustomStringConvertible, Sendable {
    public let error: WireError
    public let ackKey: AckKey?
    public var description: String { error.description }
}

/// A private epoch key found by KID.
public typealias EpochKeyLookup = @Sendable (_ kid: [UInt8]) -> EncKeyPair?

public enum Envelope {
    public static let version: UInt64 = 2
    public static let hpkeLabel = "anet-seal/v2"
    public static let sigLabel = "anet-relay-sig/v2"
    static let outerKnown: Set<UInt64> = [1, 2, 3, 4, 5, 6, 7, 8]
    static let wrapKnown: Set<UInt64> = [1, 2, 3, 21]

    /// info = coredet({1:"anet-seal/v2", 2:to, 3:suite, 4:kid})
    public static func hpkeInfo(to: String, suite: UInt8, kid: [UInt8]) throws -> [UInt8] {
        try CoreDet.encodeBytes(.map([1: .text(hpkeLabel), 2: .text(to), 3: .uint(UInt64(suite)), 4: .bstr(kid)]))
    }

    // MARK: KEL
    public static func parseKEL(_ b: [UInt8]) throws -> [SignedEvent] {
        guard b.count <= Limits.maxKELBytes else { throw WireError("kel-too-large", "\(b.count) bytes, cap \(Limits.maxKELBytes)") }
        let kel: [SignedEvent]
        do { kel = try KELCodec.unmarshal(b) } catch let w as WireError { throw WireError.badKEL("decode: \(w.detail)") }
        guard !kel.isEmpty else { throw WireError.badKEL("empty KEL") }
        guard kel.count <= Limits.maxKELEvents else { throw WireError("kel-too-large", "\(kel.count) events, cap \(Limits.maxKELEvents)") }
        return kel
    }

    // MARK: outer
    public static func parseOuter(_ envelope: [UInt8]) throws -> SealedOuter {
        let f: Fields.Map
        do { f = try Fields.decode(envelope) } catch { throw WireError.badOuter("decode: \(error)") }
        let v: UInt64
        do { v = try Fields.uint(f, 1) } catch { throw WireError.badOuter("\(error)") }
        guard v == version else { throw WireError("bad-version", "v=\(v), want \(version)") }
        if let k = Fields.firstUnknownCritical(f, outerKnown) { throw WireError("unknown-critical-field", "outer key \(k)") }
        guard let rawAccess = f[7] else { throw WireError("access-invalid", "parse: outer key 7 (access) is missing") }
        let access: Access
        do { access = try Access.decode(try CoreDet.decodeStrict(rawAccess)) }
        catch let w as WireError { throw w.reason == "access-invalid" ? w : WireError("access-invalid", "parse: \(w)") }
        var exp: UInt64?
        do {
            if f[8] != nil { exp = try Fields.uint(f, 8) }
            let to = try Fields.text(f, 2)
            let suite = try Fields.uint(f, 3)
            guard suite <= 0xff, UInt8(suite) == Suite.x25519 else { throw WireError("unknown-suite", "suite \(suite)") }
            let kid = try Fields.bytes(f, 4), enc = try Fields.bytes(f, 5), ct = try Fields.bytes(f, 6)
            if to.isEmpty { throw WireError.badOuter("empty to") }
            if kid.count != Suite.kidLen { throw WireError.badOuter("kid is \(kid.count) bytes, want 16") }
            if enc.count != 32 { throw WireError.badOuter("enc is \(enc.count) bytes, want 32") }
            if ct.isEmpty { throw WireError.badOuter("empty ct") }
            return SealedOuter(to: to, suite: UInt8(suite), kid: kid, enc: enc, ct: ct, access: access, exp: exp)
        } catch let w as WireError { throw w.reason == "unknown-suite" || w.reason == "bad-outer" ? w : WireError.badOuter(w.detail) }
    }

    /// env_digest = SHA-256("anet-env/v2" 00 || coredet(outer map without key 7)), fields as received.
    public static func envDigest(_ env: [UInt8]) throws -> [UInt8] {
        var f: Fields.Map
        do { f = try Fields.decode(env) } catch { throw WireError.badOuter("decode: \(error)") }
        f[7] = nil
        return sha256(Array("anet-env/v2".utf8) + [0] + CoreDet.encodeRawMap(f))
    }

    /// Replace outer key 7 and leave every other byte alone (the credential is outside the HPKE info, the signature and env_digest).
    public static func setAccess(_ env: [UInt8], _ access: Access) throws -> [UInt8] {
        let raw = try access.encode()
        var f: Fields.Map
        do { f = try Fields.decode(env) } catch { throw WireError.badOuter("decode: \(error)") }
        f[7] = raw
        let out = CoreDet.encodeRawMap(f)
        _ = try parseOuter(out)
        return out
    }

    // MARK: signature preimage
    static func sigPreimage(_ fields: Fields.Map, enc: [UInt8], kid: [UInt8], suite: UInt8, ikid: [UInt8]?, enc2: [UInt8]?) throws -> [UInt8] {
        guard (ikid == nil) == (enc2 == nil) else { throw WireError.invalid("ikid and enc2 go together: both for two layers, neither for one") }
        var m = Fields.Map()
        for (k, v) in fields {
            switch k {
            case 20: continue
            case 0, 30, 31, 32, 33, 34: throw WireError.invalid("field \(k) is reserved for the signature preimage")
            default: m[k] = v
            }
        }
        let body = try Fields.bytes(fields, 9)
        m[9] = CoreDet.bstr(sha256(body))
        m[0] = CoreDet.text(sigLabel)
        m[30] = CoreDet.bstr(enc); m[31] = CoreDet.bstr(kid); m[32] = CoreDet.uint(UInt64(suite))
        m[33] = ikid.map(CoreDet.bstr) ?? CoreDet.null
        m[34] = enc2.map(CoreDet.bstr) ?? CoreDet.null
        return CoreDet.encodeRawMap(m)
    }

    // MARK: seal
    public struct Sealed: Sendable {
        public let envelope: [UInt8]
        public let ackKey: AckKey
        /// The signature preimage that was signed (kept for tests and cross vectors).
        public let preimage: [UInt8]
    }

    /// Seal `inner` (everything but `sig`) to `recipient`. Layer 1 only. The caller supplies randomness through `random`
    /// (32 bytes: the HPKE ephemeral private key) and the signer. Access is not set here: call `setAccess` per send attempt.
    public static func seal(inner: SealedInner, to recipient: EncKey, signer: (_ preimage: [UInt8]) throws -> (sig: [UInt8], keyStateSeq: UInt64),
                            random: RandomSource, outerExp: UInt64 = 0, provider: HPKEProvider = RFC9180Suite1()) throws -> Sealed {
        try inner.checkForSeal(outerExp: outerExp)
        guard recipient.suite == Suite.x25519 else { throw WireError("unknown-suite", "recipient key suite \(recipient.suite)") }
        do { try recipient.check() } catch let w as WireError { throw WireError.invalid("recipient key: \(w.detail)") }
        let info = try hpkeInfo(to: inner.to, suite: recipient.suite, kid: recipient.kid)
        let sender = try provider.newSender(recipientPub: recipient.pub, info: info, ephemeral: random.bytes(32))
        guard let ack = AckKey(try sender.export(context: AckKey.exporterContext, length: AckKey.length)) else { throw WireError("internal", "ack_key") }
        var fields = try inner.fieldMap()
        fields[20] = nil
        let pre = try sigPreimage(fields, enc: sender.enc, kid: recipient.kid, suite: recipient.suite, ikid: nil, enc2: nil)
        let (sig, seq) = try signer(pre)
        guard seq == inner.keyStateSeq else { throw WireError.invalid("signer used key_state_seq \(seq), inner declares \(inner.keyStateSeq)") }
        guard sig.count == Limits.sigLen else { throw WireError.invalid("signer returned \(sig.count) signature bytes, want 64") }
        fields[20] = CoreDet.bstr(sig)
        let innerBytes = CoreDet.encodeRawMap(fields)
        // Wrap {3: body, 21: pad} on a Padme length
        var wrap: Fields.Map = [3: CoreDet.bstr(innerBytes), 21: [0x40]]
        let (padBytes, want) = Padme.applyPad(baseLen: CoreDet.encodedRawMapLength(wrap))
        wrap[21] = CoreDet.bstr([UInt8](repeating: 0, count: padBytes))
        let pt = CoreDet.encodeRawMap(wrap)
        guard pt.count == want else { throw WireError("internal", "padded wrap is \(pt.count) bytes, computed \(want)") }
        let ct = try sender.seal(aad: [], plaintext: pt)
        var outer: Fields.Map = [1: CoreDet.uint(version), 2: CoreDet.text(inner.to), 3: CoreDet.uint(UInt64(recipient.suite)),
                                 4: CoreDet.bstr(recipient.kid), 5: CoreDet.bstr(sender.enc), 6: CoreDet.bstr(ct)]
        if outerExp != 0 { outer[8] = CoreDet.uint(outerExp) }
        return Sealed(envelope: CoreDet.encodeRawMap(outer), ackKey: ack, preimage: pre)
    }

    // MARK: open
    /// Receive steps 1-4 and 6-7 of Doc10 7.7: parse, find the key, HPKE open, decode Wrap and inner, cross-check `to` and `exp`,
    /// parse the carried KEL and build the signature preimage. Two-layer envelopes are refused (this node never announces an
    /// interaction key): `sealed-to-closed-interaction`, with the ack key.
    public static func open(_ envelope: [UInt8], selfAID: String, ring: EpochKeyLookup, provider: HPKEProvider = RFC9180Suite1()) throws -> OpenedEnvelope {
        let outer = try parseOuter(envelope)
        guard outer.to == selfAID else { throw WireError("wrong-recipient", "to \(outer.to)") }
        guard let kp = ring(outer.kid), kp.pub.suite == outer.suite, kp.pub.kid == outer.kid else { throw WireError("sealed-to-unknown-key", "kid \(Hex.encode(outer.kid))") }
        let info = try hpkeInfo(to: outer.to, suite: outer.suite, kid: outer.kid)
        let recipient: HPKERecipient, pt: [UInt8]
        do {
            recipient = try provider.newRecipient(skR: kp.sk, enc: outer.enc, info: info)
            pt = try recipient.open(aad: [], ciphertext: outer.ct)
        } catch { throw WireError.decrypt("hpke open") }
        guard let ack = AckKey(try recipient.export(context: AckKey.exporterContext, length: AckKey.length)) else { throw WireError("internal", "export ack_key") }
        func fail(_ e: WireError) -> OpenFailure { OpenFailure(error: e, ackKey: ack) }

        // Wrap
        let wrap: Fields.Map
        do { wrap = try Fields.decode(pt) } catch { throw fail(WireError.badWrap("decode: \(error)")) }
        if let k = Fields.firstUnknownCritical(wrap, wrapKnown) { throw fail(WireError.badWrap("wrap key \(k)")) }
        let body: [UInt8], pad: [UInt8]
        do { body = try Fields.bytes(wrap, 3); pad = try Fields.bytes(wrap, 21) } catch { throw fail(WireError.badWrap("\(error)")) }
        if pad.contains(where: { $0 != 0 }) { throw fail(WireError.badWrap("pad has a non-zero byte")) }
        if (wrap[1] != nil) != (wrap[2] != nil) { throw fail(WireError.badWrap("ikid and enc2 go together")) }
        if wrap[1] != nil {
            let ikid: [UInt8], enc2: [UInt8]
            do { ikid = try Fields.bytes(wrap, 1); enc2 = try Fields.bytes(wrap, 2) } catch { throw fail(WireError.badWrap("\(error)")) }
            if ikid.count != Suite.kidLen { throw fail(WireError.badWrap("ikid is \(ikid.count) bytes, want 16")) }
            if enc2.count != 32 { throw fail(WireError.badWrap("enc2 is \(enc2.count) bytes, want 32")) }
            throw fail(WireError("sealed-to-closed-interaction", "ikid \(Hex.encode(ikid))"))
        }

        // inner
        let fields: Fields.Map, inner: SealedInner
        do { (fields, inner) = try SealedInner.decode(body) } catch let w as WireError { throw fail(w) }
        if inner.to != outer.to { throw fail(WireError("to-mismatch", "inner to \(inner.to), outer to \(outer.to)")) }
        if let e = outer.exp, e != inner.exp { throw fail(WireError("exp-mismatch", "outer exp \(e), inner exp \(inner.exp)")) }
        var kel: [SignedEvent] = []
        if let k = inner.kel { do { kel = try parseKEL(k) } catch let w as WireError { throw fail(w) } }
        let pre: [UInt8]
        do { pre = try sigPreimage(fields, enc: outer.enc, kid: outer.kid, suite: outer.suite, ikid: nil, enc2: nil) }
        catch { throw fail(WireError.badInner("signature preimage: \(error)")) }
        return OpenedEnvelope(outer: outer, inner: inner, kel: kel, preimage: pre, ackKey: ack, layers: 1)
    }

    // MARK: checks after open
    /// Go `CheckTime`: lifetime, expiry, clock skew.
    public static func checkTime(_ inner: SealedInner, now: UInt64) throws {
        if inner.exp < inner.ts || inner.exp - inner.ts > Limits.maxMessageLifetimeMS { throw WireError("bad-lifetime", "exp - ts outside [0, 15 days]") }
        if now > inner.exp { throw WireError("expired", "now \(now) > exp \(inner.exp)") }
        let lim = now > UInt64.max - Limits.clockSkewMS ? UInt64.max : now + Limits.clockSkewMS
        if inner.ts > lim { throw WireError("from-future", "ts \(inner.ts) > now \(now) + 5 min") }
    }

    /// Go `CheckNotice`: the carried notice confirms the carried KEL's tip.
    public static func checkNotice(_ inner: SealedInner, kel: [SignedEvent], hubKELs: (String) -> [SignedEvent]?, arrival: UInt64) throws {
        guard inner.kel != nil, !inner.notices.isEmpty else { throw WireError("witness-missing", "the message carries no KEL and witness notice") }
        guard inner.notices.count == SealedInner.noticesPerMessage else { throw WireError("witness-invalid", "\(inner.notices.count) notices, want 1") }
        let carried = try parseKEL(inner.kel!)
        guard carried.map(\.eventID) == kel.map(\.eventID) else { throw WireError.invalid("the KEL given is not the KEL the message carries; the notice confirms the carried one") }
        do { try Notice.verify(inner.notices[0], subjectKEL: kel, hubKELs: hubKELs, arrival: arrival) }
        catch let w as WireError { throw w }
    }

    /// Go `VerifyInnerSig`.
    public static func verifyInnerSig(_ inner: SealedInner, preimage: [UInt8], kel: [SignedEvent], arrival: UInt64) throws {
        if inner.ts == 0 { throw WireError.badInner("ts is 0") }
        if inner.sig.count != Limits.sigLen { throw WireError.badInner("sig is \(inner.sig.count) bytes, want 64") }
        if arrival == 0 { throw WireError.invalid("arrival is 0") }
        let states: [KeyState]
        do { states = try KEL.replay(kel) } catch let w as WireError { throw WireError.badKEL("replay: \(w.detail)") }
        let aid = states[states.count - 1].aid
        if aid != inner.from { throw WireError("from-mismatch", "KEL replays to \(aid), inner from \(inner.from)") }
        let seq = inner.keyStateSeq
        if seq >= UInt64(states.count) { throw WireError("bad-key-state", "key_state_seq \(seq) beyond KEL of \(states.count) events") }
        do { try KEL.verifyObject(kel, signerAID: inner.from, keyStateSeq: seq, msgTime: inner.ts, preimage: preimage, sig: inner.sig) }
        catch let w as WireError { throw KeySets.mapVErr(w) }
        let ks = states[Int(seq)]
        if KEL.senderKeyUsable(ks, arrival: arrival) { return }
        if ks.retiredUrgently { throw WireError("revoked-key", "key_state_seq \(seq) was retired at \(ks.supersededAt) by an emergency rotation or a deactivation") }
        throw WireError("rotation-grace-expired", "arrival \(arrival) is more than the rotation grace after key_state_seq \(seq) was retired at \(ks.supersededAt)")
    }

    /// Go `VerifyInnerKeys` (advisory): the sender's carried key set against the merged KEL.
    public static func verifyInnerKeys(_ inner: SealedInner, kel: [SignedEvent], now: UInt64) throws -> (SignedEncKeySet, EncKeySet) {
        guard let k = inner.keys else { throw WireError.badKeySet("the message carries no key set") }
        let signed = try SignedEncKeySet.unmarshal(k)
        return (signed, try KeySets.verify(signed, expectAID: inner.from, kel: kel, now: now))
    }
}
