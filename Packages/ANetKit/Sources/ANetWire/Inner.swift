// Port of ANetCore seal/envelope.go (inner), seal/fields.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public enum MessageType {
    public static let delegate = "anet.delegate/1", message = "anet.message/1", status = "anet.status/1", result = "anet.result/1"
    public static let cardGet = "anet.card.get/1", card = "anet.card/1"
    /// The grant-only message of a peer key rotation (connectivity v2 section 4.2.3, SR-18): an empty body; the receiver processes
    /// the grant, acknowledges the message and ignores the body.
    public static let peerCred = "anet.peercred/1"
}

/// The sender's interaction key announcement (inner key 15). This node never announces one.
public struct RK: Equatable, Sendable {
    public var suite: UInt8
    public var pub: [UInt8]
    public init(suite: UInt8, pub: [UInt8]) { self.suite = suite; self.pub = pub }
    func cborValue() -> CBOR { .map([1: .uint(UInt64(suite)), 2: .bstr(pub)]) }
}

public struct SealedInner: Equatable, Sendable {
    public var from = ""
    public var keyStateSeq: UInt64 = 0
    public var to = ""
    public var type = ""
    public var ix = ""
    public var mid: [UInt8] = []
    public var ts: UInt64 = 0
    public var exp: UInt64 = 0
    public var body: [UInt8] = []
    public var kel: [UInt8]? = nil
    public var notices: [[UInt8]] = []
    public var keys: [UInt8]? = nil
    /// Inner key 14, kept as received (one CBOR map); never issued, ignored when received.
    public var grant: [UInt8]? = nil
    public var rk: RK? = nil
    public var sig: [UInt8] = []
    /// Extension keys >= 64: raw items, covered by the signature, ignored.
    public var ext: [UInt64: [UInt8]] = [:]
    public init() {}

    static let known: Set<UInt64> = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 15, 20]
    static let noticesPerMessage = 1
}

enum Fields {
    typealias Map = [UInt64: [UInt8]]

    /// Decode the top-level map of `b` into raw values. Strict and canonical.
    static func decode(_ b: [UInt8]) throws -> Map {
        // A null inside a value of an unknown or ignored key is well-formed CBOR (Go keeps field values as raw messages);
        // typed accessors below refuse null where a known key needs a value.
        let item = try CoreDet.decodeStrict(b, allowNull: true)
        guard case .map = item.value else { throw WireError.cbor("not a CBOR map") }
        return Dictionary(uniqueKeysWithValues: item.entries.map { ($0.key.n, $0.value.raw) })
    }
    static func firstUnknownCritical(_ m: Map, _ known: Set<UInt64>) -> UInt64? { m.keys.filter { $0 < Limits.firstIgnorableKey && !known.contains($0) }.min() }

    static func uint(_ m: Map, _ k: UInt64) throws -> UInt64 {
        guard let raw = m[k] else { throw WireError.cbor("field \(k) missing") }
        guard let v = try? CoreDet.decodeStrict(raw), let u = try? v.uint() else { throw WireError.cbor("field \(k) is not an unsigned integer") }
        return u
    }
    static func text(_ m: Map, _ k: UInt64) throws -> String {
        guard let raw = m[k] else { throw WireError.cbor("field \(k) missing") }
        guard let v = try? CoreDet.decodeStrict(raw), let s = try? v.text() else { throw WireError.cbor("field \(k) is not a text string") }
        return s
    }
    static func bytes(_ m: Map, _ k: UInt64) throws -> [UInt8] {
        guard let raw = m[k] else { throw WireError.cbor("field \(k) missing") }
        guard let v = try? CoreDet.decodeStrict(raw), let b = try? v.bytes() else { throw WireError.cbor("field \(k) is not a byte string") }
        return b
    }
}

extension SealedInner {
    /// The encoded field map (without the signature unless set), values as they go on the wire.
    func fieldMap() throws -> Fields.Map {
        var m: Fields.Map = [
            1: CoreDet.text(from), 2: CoreDet.uint(keyStateSeq), 3: CoreDet.text(to), 4: CoreDet.text(type), 5: CoreDet.text(ix),
            6: CoreDet.bstr(mid), 7: CoreDet.uint(ts), 8: CoreDet.uint(exp), 9: CoreDet.bstr(body),
        ]
        if let k = kel { m[10] = CoreDet.bstr(k) }
        if !notices.isEmpty {
            var a = [UInt8](); CoreDet.head(4, UInt64(notices.count), &a)
            for n in notices { a += CoreDet.bstr(n) }
            m[11] = a
        }
        if let k = keys { m[12] = CoreDet.bstr(k) }
        if let g = grant { m[14] = g }
        if let r = rk { m[15] = try CoreDet.encodeBytes(r.cborValue()) }
        for (k, v) in ext { m[k] = v }
        if !sig.isEmpty { m[20] = CoreDet.bstr(sig) }
        return m
    }

    func checkForSeal(outerExp: UInt64) throws {
        func bad(_ s: String) -> WireError { WireError.invalid(s) }
        if from.isEmpty || to.isEmpty || type.isEmpty { throw bad("from, to and type are required") }
        if from.utf8.contains(0) || to.utf8.contains(0) || ix.utf8.contains(0) { throw bad("from, to and ix may not contain U+0000") }
        if mid.count != Limits.midLen { throw bad("mid is \(mid.count) bytes, want 16") }
        if ts == 0 { throw bad("ts is 0") }
        if exp < ts || exp - ts > Limits.maxMessageLifetimeMS { throw bad("exp - ts outside [0, 15 days]") }
        if outerExp != 0 && outerExp != exp { throw bad("outer exp \(outerExp) is not the inner exp \(exp)") }
        if (kel != nil) != !notices.isEmpty { throw bad("kel and notices go together (C-53)") }
        if let k = kel {
            guard notices.count == SealedInner.noticesPerMessage else { throw bad("\(notices.count) notices, want 1") }
            do { _ = try Envelope.parseKEL(k) } catch let w as WireError { throw bad("kel: \(w)") }
        }
        for n in notices where n.count > Limits.maxNoticeBytes { throw bad("a notice is \(n.count) bytes, cap \(Limits.maxNoticeBytes)") }
        if let g = grant {
            guard let it = try? CoreDet.decodeStrict(g, allowNull: true), case .map = it.value else { throw bad("grant is not one CBOR map") }
        }
        if let r = rk { guard r.suite == Suite.x25519, r.pub.count == 32 else { throw bad("rk") } }
        for (k, v) in ext {
            if k < Limits.firstIgnorableKey { throw bad("extension key \(k) is below 64") }
            guard (try? CoreDet.decodeStrict(v, allowNull: true)) != nil else { throw bad("extension \(k) is not one CBOR item") }
        }
    }

    /// Go `decodeInner`: returns the raw field map (for the signature preimage) and the typed inner.
    static func decode(_ pt: [UInt8]) throws -> (fields: Fields.Map, inner: SealedInner) {
        let f: Fields.Map
        do { f = try Fields.decode(pt) } catch { throw WireError.badInner("decode: \(error)") }
        if let k = Fields.firstUnknownCritical(f, SealedInner.known) { throw WireError("unknown-critical-field", "inner key \(k)") }
        var i = SealedInner()
        do {
            i.from = try Fields.text(f, 1); i.keyStateSeq = try Fields.uint(f, 2); i.to = try Fields.text(f, 3)
            i.type = try Fields.text(f, 4); i.ix = try Fields.text(f, 5); i.mid = try Fields.bytes(f, 6)
            i.ts = try Fields.uint(f, 7); i.exp = try Fields.uint(f, 8); i.body = try Fields.bytes(f, 9)
            if f[10] != nil { i.kel = try Fields.bytes(f, 10) }
            if f[12] != nil { i.keys = try Fields.bytes(f, 12) }
            i.sig = try Fields.bytes(f, 20)
        } catch { throw WireError.badInner("\(error)") }
        if let raw = f[11] {
            do { i.notices = try decodeNotices(raw) } catch { throw WireError.badInner("\(error)") }
        }
        if i.mid.count != Limits.midLen { throw WireError.badInner("mid is \(i.mid.count) bytes, want 16") }
        if i.sig.count != Limits.sigLen { throw WireError.badInner("sig is \(i.sig.count) bytes, want 64") }
        if (i.kel != nil) != (f[11] != nil) { throw WireError.badInner("key 11 (notice) goes exactly with key 10 (kel)") }
        if i.from.utf8.contains(0) { throw WireError.badInner("from contains U+0000") }
        if i.to.utf8.contains(0) { throw WireError.badInner("to contains U+0000") }
        if i.ix.utf8.contains(0) { throw WireError.badInner("ix contains U+0000") }
        if let raw = f[15] {
            do { i.rk = try decodeRK(raw) } catch let w as WireError { throw WireError("bad-rk", w.detail) }
        }
        if let g = f[14] { i.grant = g }
        for (k, v) in f where k >= Limits.firstIgnorableKey { i.ext[k] = v }
        return (f, i)
    }

    static func decodeNotices(_ raw: [UInt8]) throws -> [[UInt8]] {
        let it = try CoreDet.decodeStrict(raw)
        guard case .array = it.value else { throw WireError.cbor("field 11 is not an array") }
        guard it.elements.count == noticesPerMessage else { throw WireError.cbor("field 11 has \(it.elements.count) notices, want 1") }
        return try it.elements.map { e in
            let n = try e.bytes()
            guard n.count <= Limits.maxNoticeBytes else { throw WireError.cbor("a notice is \(n.count) bytes, cap \(Limits.maxNoticeBytes)") }
            return n
        }
    }

    static func decodeRK(_ raw: [UInt8]) throws -> RK {
        let it = try CoreDet.decodeStrict(raw)
        let o = try CBORObject(it)
        for k in o.entries.keys where k.n < 1 || k.n > 2 { throw WireError.cbor("rk has key \(k.n)") }
        let suite = try o[1]?.uint() ?? 0
        guard suite <= 255 else { throw WireError.cbor("rk suite \(suite)") }
        let pub = try o[2]?.bytes() ?? []
        guard suite == UInt64(Suite.x25519) else { throw WireError.cbor("rk suite \(suite), want 1") }
        guard pub.count == 32 else { throw WireError.cbor("rk pub is \(pub.count) bytes, want 32") }
        return RK(suite: UInt8(suite), pub: pub)
    }
}
