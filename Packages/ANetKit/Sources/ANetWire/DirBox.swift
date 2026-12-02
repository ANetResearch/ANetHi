// Port of ANetCore dirbox/dirbox.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation
import CryptoKit

/// The hub's anonymous directory: entries are boxed under a key only the AID's owner (or anyone who knows the AID) can derive.
public struct DirEntry: Equatable, Sendable {
    public var aid: String
    public var home: String
    public var kel: [UInt8]
    public var keys: [UInt8]
    public var card: [UInt8]? = nil
    public var notice: [UInt8]? = nil
    public init(aid: String, home: String, kel: [UInt8], keys: [UInt8], card: [UInt8]? = nil, notice: [UInt8]? = nil) {
        self.aid = aid; self.home = home; self.kel = kel; self.keys = keys; self.card = card; self.notice = notice
    }
    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .text(aid), 2: .text(home), 3: .bstr(kel), 4: .bstr(keys)]
        if let c = card, !c.isEmpty { m[5] = .bstr(c) }
        if let n = notice, !n.isEmpty { m[6] = .bstr(n) }
        return .map(m)
    }
}

public enum DirBox {
    public static let hashLen = 32, keyLen = 32, nonceLen = 12, overhead = 12 + 16, maxBoxLen = 192 << 10, hashBits = 256
    static let hashLabel = "anet-dir-hash/v1", boxLabel = "anet-dir-box/v1"

    static func checkAID(_ a: String) throws {
        if a.isEmpty { throw WireError("aid", "dirbox: not a usable AID: empty") }
        if a.utf8.contains(0) { throw WireError("aid", "dirbox: not a usable AID: it holds U+0000") }
    }

    /// h = SHA-256("anet-dir-hash/v1" 00 UTF8(aid))
    public static func hash(aid: String) throws -> [UInt8] { try checkAID(aid); return sha256(Array(hashLabel.utf8) + [0] + Array(aid.utf8)) }
    /// K = HKDF-SHA256(ikm = UTF8(aid), salt = empty, info = "anet-dir-box/v1", L = 32)
    public static func key(aid: String) throws -> [UInt8] { try checkAID(aid); return try HKDF256.derive(ikm: Array(aid.utf8), salt: [], info: Array(boxLabel.utf8), length: keyLen) }

    static func checkEntry(_ e: DirEntry) throws {
        func bad(_ s: String) -> WireError { WireError("entry", "dirbox: not a valid directory entry: \(s)") }
        if e.aid.isEmpty { throw bad("key 1 (aid) is missing") }
        if e.home.isEmpty { throw bad("key 2 (home) is missing") }
        if e.kel.isEmpty { throw bad("key 3 (kel) is missing") }
        if e.keys.isEmpty { throw bad("key 4 (keys) is missing") }
        do { try checkAID(e.aid) } catch { throw bad("key 1 (aid)") }
        do { try checkAID(e.home) } catch { throw bad("key 2 (home)") }
    }

    public static func marshal(_ e: DirEntry) throws -> [UInt8] { try checkEntry(e); return try CoreDet.encodeBytes(e.cborValue()) }

    public static func unmarshalEntry(_ b: [UInt8]) throws -> DirEntry {
        func bad(_ s: String) -> WireError { WireError("entry", "dirbox: not a valid directory entry: \(s)") }
        guard let first = b.first, first >> 5 == 5 else { throw bad("not a CBOR map") }
        let o: CBORObject
        do { o = try CBORObject(CoreDet.decodeStrict(b)) } catch { throw bad("\(error)") }
        do { try o.requireClosed([1, 2, 3, 4, 5, 6]) { WireError.cbor("key \($0)") } } catch { throw bad("unknown key") }
        var e = DirEntry(aid: "", home: "", kel: [], keys: [])
        do {
            e.aid = try o[1]?.text() ?? ""; e.home = try o[2]?.text() ?? ""; e.kel = try o[3]?.bytes() ?? []; e.keys = try o[4]?.bytes() ?? []
            if let c = o[5] { e.card = try c.bytes() }
            if let n = o[6] { e.notice = try n.bytes() }
        } catch { throw bad("\(error)") }
        try checkEntry(e)
        guard (try? CoreDet.encodeBytes(e.cborValue())) == b else { throw bad("not the canonical encoding") }
        return e
    }

    /// box = nonce(12) || ChaCha20-Poly1305(K, nonce, aad = h, pt = coredet(entry)). `nonce` is injected.
    public static func seal(aid: String, entry: DirEntry, nonce: [UInt8]) throws -> [UInt8] {
        try checkAID(aid)
        let pt = try marshal(entry)
        guard entry.aid == aid else { throw WireError("entry", "dirbox: the entry names another AID than it is sealed under") }
        guard pt.count + overhead <= maxBoxLen else { throw WireError("too-large", "dirbox: the entry is larger than a directory carries") }
        guard nonce.count == nonceLen else { throw WireError.invalid("nonce must be 12 bytes") }
        let h = try hash(aid: aid)
        let box = try ChaChaPoly.seal(pt, using: SymmetricKey(data: try key(aid: aid)), nonce: ChaChaPoly.Nonce(data: nonce), authenticating: h)
        return nonce + Array(box.ciphertext) + Array(box.tag)
    }

    /// Open a box found under hash `h`. Reasons: `hash` (filed under another hash), `open`, `entry`, `too-large`, `aid`.
    public static func open(aid: String, h: [UInt8], box: [UInt8]) throws -> DirEntry {
        guard box.count <= maxBoxLen else { throw WireError("too-large", "dirbox: the entry is larger than a directory carries") }
        let want = try hash(aid: aid)
        guard h == want else { throw WireError("hash", "dirbox: the entry is filed under another hash") }
        guard box.count >= overhead else { throw WireError("open", "dirbox: the box does not open under this AID: shorter than a box") }
        guard let sb = try? ChaChaPoly.SealedBox(nonce: ChaChaPoly.Nonce(data: box.prefix(12)), ciphertext: box[12..<(box.count - 16)], tag: box.suffix(16)),
              let pt = try? ChaChaPoly.open(sb, using: SymmetricKey(data: try key(aid: aid)), authenticating: h) else {
            throw WireError("open", "dirbox: the box does not open under this AID")
        }
        let e = try unmarshalEntry(Array(pt))
        guard e.aid == aid else { throw WireError("entry", "dirbox: the entry names another AID than it opened under") }
        return e
    }

    /// First ceil(bits/8) bytes of h with the bits past `bits` zeroed.
    public static func prefix(h: [UInt8], bits: Int) throws -> [UInt8] {
        guard h.count == hashLen else { throw WireError("prefix", "dirbox: malformed bucket prefix: h is \(h.count) bytes") }
        guard bits >= 0, bits <= hashBits else { throw WireError("prefix", "dirbox: malformed bucket prefix: \(bits) bits is outside 0..256") }
        let n = (bits + 7) / 8
        var p = Array(h.prefix(n))
        let r = bits % 8
        if r != 0 { p[n - 1] &= UInt8(truncatingIfNeeded: 0xff << (8 - r)) }
        return p
    }

    public static func inBucket(h: [UInt8], prefix p: [UInt8], bits: Int) -> Bool {
        guard let want = try? prefix(h: h, bits: bits) else { return false }
        return want == p
    }
}
