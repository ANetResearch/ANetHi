// Port of ANetCore identity/notice.go, aobj/aobj.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// aobj envelope: a detached EdDSA signature over a preimage.
public struct SigEnvelope: Equatable, Sendable {
    public var signerAID = ""
    public var keyStateSeq: UInt64 = 0
    public var alg: Int64 = -8
    public var sig: [UInt8] = []
    public var preimageRef = ""
    public init(signerAID: String, keyStateSeq: UInt64, sig: [UInt8]) { self.signerAID = signerAID; self.keyStateSeq = keyStateSeq; self.sig = sig }
    init() {}

    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(signerAID), 2: .uint(keyStateSeq), 3: .int(Int(alg)), 4: .bstr(sig)]
        if !preimageRef.isEmpty { m[5] = .text(preimageRef) }
        return .map(m)
    }

    /// Decode with the closed key space; callers validate alg and sig length separately (`validate`).
    static func decode(_ item: CBORItem) throws -> SigEnvelope {
        let o = try CBORObject(item)
        try o.requireClosed([1, 2, 3, 4, 5]) { WireError.cbor("envelope key \($0)") }
        var e = SigEnvelope()
        e.signerAID = try o[1]?.text() ?? ""
        e.keyStateSeq = try o[2]?.uint() ?? 0
        if let a = o[3] {
            if case .uint(let v) = a.value { e.alg = Int64(clamping: v) } else if case .negint(let v) = a.value { e.alg = -1 - Int64(clamping: v) } else { throw WireError.cbor("alg") }
        } else { e.alg = 0 }
        e.sig = try o[4]?.bytes() ?? []
        e.preimageRef = try o[5]?.text() ?? ""
        return e
    }
    var isValid: Bool { alg == -8 && sig.count == 64 }
}

public struct NoticeBody: Equatable, Sendable {
    public static let type = "anet.ksn/1"
    public var type = NoticeBody.type
    public var aid = ""
    public var seq: UInt64 = 0
    public var head = ""
    public var observedAt: UInt64 = 0
    public var witness = ""
    public init() {}
    func cborValue() -> CBOR { .map([0: .text(type), 1: .text(aid), 2: .uint(seq), 3: .text(head), 4: .uint(observedAt), 5: .text(witness)]) }
}

public enum Notice {
    static func fail(_ reason: String, _ d: String) -> WireError { WireError(reason, d) }

    struct Decoded { let body: NoticeBody; let bodyBytes: [UInt8]; let env: SigEnvelope }

    static func decode(_ b: [UInt8]) throws -> Decoded {
        func invalid(_ s: String) -> WireError { fail("witness-invalid", "identity: the witness notice is not valid: \(s)") }
        let top: CBORItem
        do { top = try CoreDet.decodeStrict(b) } catch { throw invalid("it does not decode") }
        guard let o = try? CBORObject(top), (try? o.requireClosed([1, 2], { _ in WireError.cbor("") })) != nil else { throw invalid("it does not decode") }
        guard let bodyBytes = try? o[1]?.bytes() ?? [] else { throw invalid("it does not decode") }
        var env = SigEnvelope()
        if let e = o[2] { guard let d = try? SigEnvelope.decode(e) else { throw invalid("it does not decode") }; env = d } else { env.alg = 0 }
        // canonical form of the wire: key 2 is always written
        let wire: CBOR = .map([1: .bstr(bodyBytes), 2: env.cborValue()])
        guard (try? CoreDet.encodeBytes(wire)) == b else { throw invalid("it is not in its CoreDet form") }
        guard env.preimageRef.isEmpty else { throw invalid("its signature names a preimage reference; a notice's preimage is its body") }
        guard env.isValid else { throw invalid("its signature is not an EdDSA signature of 64 bytes") }
        guard let bi = try? CoreDet.decodeStrict(bodyBytes), let bo = try? CBORObject(bi),
              (try? bo.requireClosed([0, 1, 2, 3, 4, 5], { _ in WireError.cbor("") })) != nil else { throw invalid("its body does not decode") }
        var body = NoticeBody()
        do {
            body.type = try bo[0]?.text() ?? ""; body.aid = try bo[1]?.text() ?? ""; body.seq = try bo[2]?.uint() ?? 0
            body.head = try bo[3]?.text() ?? ""; body.observedAt = try bo[4]?.uint() ?? 0; body.witness = try bo[5]?.text() ?? ""
        } catch { throw invalid("its body does not decode") }
        guard (try? CoreDet.encodeBytes(body.cborValue())) == bodyBytes else { throw invalid("its body is not in its CoreDet form") }
        guard body.type == NoticeBody.type else { throw invalid("its body is of type \"\(body.type)\", not \"\(NoticeBody.type)\"") }
        return Decoded(body: body, bodyBytes: bodyBytes, env: env)
    }

    /// Decode a notice wire without verifying it.
    public static func decodeBody(_ wire: [UInt8]) throws -> NoticeBody { try decode(wire).body }

    /// The six checks of spec 5.5 / `identity.VerifyNotice`. `hubKELs` returns the KEL held for a hub AID.
    /// Throws WireError with reason witness-invalid / -missing / -mismatch / -unknown / -stale.
    @discardableResult
    public static func verify(_ wire: [UInt8], subjectKEL: [SignedEvent], hubKELs: (String) -> [SignedEvent]?, arrival: UInt64) throws -> NoticeBody {
        let d = try decode(wire)
        let body = d.body, env = d.env
        let states: [KeyState]
        do { states = try KEL.replay(subjectKEL) } catch let w as WireError { throw fail("bad-kel", "identity: the KEL the notice is checked against does not replay: \(w.detail)") }
        let tip = states[states.count - 1]
        if tip.toad != 1 { throw fail("witness-missing", "identity: the KEL names no witness, so no witness notice confirms it: the KEL is a hub's (toad \(tip.toad)), which has no witness") }
        if tip.witness.isEmpty { throw fail("witness-missing", "identity: the KEL names no witness, so no witness notice confirms it: the KEL has not named its witness yet") }
        if body.aid != tip.aid { throw fail("witness-mismatch", "identity: the witness notice is about another key state than the KEL's tip: the notice is about \(body.aid), the KEL is \(tip.aid)'s") }
        if body.seq != tip.keyStateSeq || body.head != tip.lastEventID {
            throw fail("witness-mismatch", "identity: the witness notice is about another key state than the KEL's tip: the notice states seq \(body.seq) (\(body.head)), the KEL's tip is seq \(tip.keyStateSeq) (\(tip.lastEventID))")
        }
        if body.witness != tip.witness { throw fail("witness-invalid", "identity: the witness notice is not valid: the notice is from \(body.witness), the KEL names \(tip.witness) as its witness") }
        if env.signerAID != body.witness { throw fail("witness-invalid", "identity: the witness notice is not valid: the notice is signed as \(env.signerAID), not as its witness \(body.witness)") }
        guard let wkel = hubKELs(body.witness), !wkel.isEmpty else {
            throw fail("witness-unknown", "identity: this node does not hold the witness hub's KEL as far as the notice's key state: no KEL is held for the witness hub \(body.witness)")
        }
        if env.keyStateSeq >= UInt64(wkel.count) {
            throw fail("witness-unknown", "identity: this node does not hold the witness hub's KEL as far as the notice's key state: the KEL held for \(body.witness) ends at seq \(wkel.count - 1); the notice is signed at seq \(env.keyStateSeq)")
        }
        let wstates: [KeyState]
        do { wstates = try KEL.replay(wkel) } catch let w as WireError { throw fail("witness-invalid", "identity: the witness notice is not valid: the KEL held for the witness hub does not replay: \(w.detail)") }
        if wstates[wstates.count - 1].toad != 0 { throw fail("witness-invalid", "identity: the witness notice is not valid: the witness \(body.witness) is not a hub") }
        do { try KEL.verifyObject(wkel, signerAID: body.witness, keyStateSeq: env.keyStateSeq, msgTime: body.observedAt, preimage: d.bodyBytes, sig: env.sig) }
        catch let w as WireError { throw fail("witness-invalid", "identity: the witness notice is not valid: the witness hub's signature: \(w)") }
        let ws = wstates[Int(env.keyStateSeq)]
        if ws.status != .active && !KEL.retiredUsableAt(ws, arrival: arrival) {
            throw fail("witness-invalid", "identity: the witness notice is not valid: the witness hub's key state \(ws.keyStateSeq) was retired at \(ws.supersededAt), before the arrival at \(arrival)")
        }
        if body.observedAt > arrival && body.observedAt - arrival > Limits.kelEventWindowMS {
            throw fail("witness-stale", "identity: the witness notice is not fresh: observed at \(body.observedAt), \(body.observedAt - arrival) ms after the arrival at \(arrival)")
        }
        if arrival > body.observedAt && arrival - body.observedAt > Limits.noticeMaxAgeMS {
            throw fail("witness-stale", "identity: the witness notice is not fresh: observed at \(body.observedAt), \(arrival - body.observedAt) ms before the arrival at \(arrival)")
        }
        return body
    }
}

extension Notice {
    /// A hub signs a witness notice about `body.aid`'s tip (Doc10 5.5). The preimage is the body bytes; the wire is {1: body, 2: envelope}.
    public static func sign(_ body: NoticeBody, signer: Signer) throws -> [UInt8] {
        let bytes = try CoreDet.encodeBytes(body.cborValue())
        let (sig, seq) = try signer.sign(bytes)
        let env = SigEnvelope(signerAID: signer.aid, keyStateSeq: seq, sig: sig)
        return try CoreDet.encodeBytes(.map([1: .bstr(bytes), 2: env.cborValue()]))
    }
}
