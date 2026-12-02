// Port of ANetCore seal/envelope.go (access section), seal/access.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// The access credential in outer key 7. This node sends kind 0 (first contact) only; kind 1 (capability) is parsed so that a
/// well-formed envelope from a peer that holds one is accepted, and is otherwise ignored (spec 2.2).
public struct Access: Equatable, Sendable {
    public static let kindSession: UInt64 = 0, kindCap: UInt64 = 1
    public var kind: UInt64
    public var capBody: [UInt8]? = nil
    public var capSig: [UInt8]? = nil
    public var proof: [UInt8]? = nil
    public init(kind: UInt64) { self.kind = kind }
    public static let kind0 = Access(kind: 0)

    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .uint(kind)]
        if kind == Access.kindCap, let b = capBody, let s = capSig, let p = proof { m[2] = .map([1: .bstr(b), 2: .bstr(s)]); m[3] = .bstr(p) }
        return .map(m)
    }
    public func encode() throws -> [UInt8] {
        let b = try CoreDet.encodeBytes(cborValue())
        _ = try Access.decode(CoreDet.decodeStrict(b))
        return b
    }

    static func decode(_ item: CBORItem) throws -> Access {
        func bad(_ s: String) -> WireError { WireError("access-invalid", "parse: \(s)") }
        guard let o = try? CBORObject(item) else { throw bad("access: not a map") }
        for k in o.entries.keys where k.n < 1 || k.n > 3 { throw bad("access has key \(k.n)") }
        guard let ki = o[1], let kind = try? ki.uint() else { throw bad("access kind") }
        var a = Access(kind: kind)
        switch kind {
        case 0:
            if o[2] != nil || o[3] != nil { throw bad("access kind 0 carries a capability or a proof") }
            return a
        case 1:
            guard let capItem = o[2], let proofItem = o[3] else { throw bad("access kind 1 needs both a capability and a proof") }
            guard let co = try? CBORObject(capItem) else { throw bad("cap") }
            for k in co.entries.keys where k.n < 1 || k.n > 2 { throw bad("cap has key \(k.n)") }
            guard let body = try? co[1]?.bytes(), let sig = try? co[2]?.bytes() else { throw bad("cap body or sig") }
            guard sig.count == 64 else { throw bad("cap sig is \(sig.count) bytes, want 64") }
            guard let proof = try? proofItem.bytes(), proof.count == 64 else { throw bad("access proof is not 64 bytes") }
            a.capBody = body; a.capSig = sig; a.proof = proof
            return a
        default: throw bad("access kind \(kind) is not 0 or 1")
        }
    }
}
