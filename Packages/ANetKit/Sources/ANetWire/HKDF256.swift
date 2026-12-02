import Foundation
import CryptoKit

/// RFC 5869 HKDF-SHA256 over HMAC, on byte arrays (the PRK of LabeledExtract is needed as bytes, spec 1.7 item 2).
public enum HKDF256 {
    public static func hmac(key: [UInt8], _ data: [UInt8]) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }
    /// Extract: an empty salt means 32 zero bytes (RFC 5869 section 2.2).
    public static func extract(salt: [UInt8], ikm: [UInt8]) -> [UInt8] {
        hmac(key: salt.isEmpty ? [UInt8](repeating: 0, count: 32) : salt, ikm)
    }
    public static func expand(prk: [UInt8], info: [UInt8], length: Int) throws -> [UInt8] {
        guard length >= 0, length <= 255 * 32 else { throw WireError.invalid("hkdf length") }
        var out = [UInt8](); var t = [UInt8](); var i: UInt8 = 1
        while out.count < length {
            t = hmac(key: prk, t + info + [i])
            out += t; i &+= 1
        }
        return Array(out.prefix(length))
    }
    public static func derive(ikm: [UInt8], salt: [UInt8], info: [UInt8], length: Int) throws -> [UInt8] {
        try expand(prk: extract(salt: salt, ikm: ikm), info: info, length: length)
    }
}
