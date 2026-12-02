// Port of ANetCore identity/aid.go, anetcid/cid.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// RFC 4648 base32, lowercase alphabet, no padding. Decoding is strict: only the alphabet, no padding, spare bits zero.
public enum Base32Lower {
    private static let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567".utf8)
    private static let reverse: [Int8] = {
        var t = [Int8](repeating: -1, count: 256)
        for (i, c) in alphabet.enumerated() { t[Int(c)] = Int8(i) }
        return t
    }()

    public static func encode(_ b: [UInt8]) -> String {
        var out = [UInt8](); out.reserveCapacity((b.count * 8 + 4) / 5)
        var acc: UInt32 = 0, bits = 0
        for x in b {
            acc = (acc << 8) | UInt32(x); bits += 8
            while bits >= 5 { bits -= 5; out.append(alphabet[Int((acc >> UInt32(bits)) & 31)]) }
            acc &= (1 << UInt32(bits)) - 1
        }
        if bits > 0 { out.append(alphabet[Int((acc << UInt32(5 - bits)) & 31)]) }
        return String(decoding: out, as: UTF8.self)
    }

    public static func encode(_ d: Data) -> String { encode(Array(d)) }

    /// Strict decode; nil for any character outside the alphabet, a length that no byte string produces, or non-zero spare bits.
    public static func decodeStrict(_ s: String) -> [UInt8]? {
        let u = Array(s.utf8)
        switch u.count % 8 { case 0, 2, 4, 5, 7: break; default: return nil }
        var out = [UInt8](); out.reserveCapacity(u.count * 5 / 8)
        var acc: UInt32 = 0, bits = 0
        for c in u {
            let v = reverse[Int(c)]
            if v < 0 { return nil }
            acc = (acc << 5) | UInt32(v); bits += 5
            if bits >= 8 { bits -= 8; out.append(UInt8((acc >> UInt32(bits)) & 0xff)) }
            acc &= (1 << UInt32(bits)) - 1
        }
        if acc != 0 { return nil }   // spare bits must be zero
        return out
    }
}
