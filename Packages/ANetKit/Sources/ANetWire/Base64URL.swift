import Foundation

/// base64url without padding, strict (alphabet only, no CR/LF, spare bits zero, canonical length).
public enum B64URL {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".utf8)
    private static let reverse: [Int8] = {
        var t = [Int8](repeating: -1, count: 256)
        for (i, c) in alphabet.enumerated() { t[Int(c)] = Int8(i) }
        return t
    }()

    public static func encode(_ b: [UInt8]) -> String {
        var out = [UInt8](); out.reserveCapacity((b.count * 4 + 2) / 3)
        var i = 0
        while i + 3 <= b.count {
            let v = UInt32(b[i]) << 16 | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2])
            out.append(alphabet[Int(v >> 18)]); out.append(alphabet[Int((v >> 12) & 63)])
            out.append(alphabet[Int((v >> 6) & 63)]); out.append(alphabet[Int(v & 63)])
            i += 3
        }
        let r = b.count - i
        if r == 1 {
            let v = UInt32(b[i]) << 16
            out.append(alphabet[Int(v >> 18)]); out.append(alphabet[Int((v >> 12) & 63)])
        } else if r == 2 {
            let v = UInt32(b[i]) << 16 | UInt32(b[i + 1]) << 8
            out.append(alphabet[Int(v >> 18)]); out.append(alphabet[Int((v >> 12) & 63)]); out.append(alphabet[Int((v >> 6) & 63)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    public static func encode(_ d: Data) -> String { encode(Array(d)) }

    public static func decodeStrict(_ s: String) -> [UInt8]? {
        let u = Array(s.utf8)
        if u.count % 4 == 1 { return nil }
        var out = [UInt8](); out.reserveCapacity(u.count * 3 / 4)
        var acc: UInt32 = 0, bits = 0
        for c in u {
            let v = reverse[Int(c)]
            if v < 0 { return nil }
            acc = (acc << 6) | UInt32(v); bits += 6
            if bits >= 8 { bits -= 8; out.append(UInt8((acc >> UInt32(bits)) & 0xff)) }
            acc &= (1 << UInt32(bits)) - 1
        }
        if acc != 0 { return nil }
        return out
    }

    /// Strict decode of an exact byte length (86 chars for 64 bytes, 43 for 32, 22 for 16).
    public static func decodeStrict(_ s: String, count: Int) -> [UInt8]? {
        guard let b = decodeStrict(s), b.count == count else { return nil }
        return b
    }
}
