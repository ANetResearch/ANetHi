// Port of the host and address rules of ANetCore seal/peercred.go (ValidDNSName, relayHostIP) and relayauth/push.go
// (ValidAuthority) at v0.17.1. ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// The host forms the wire-4 objects accept: lowercase DNS names, canonical IPv4 and canonical IPv6 literals (the spelling Go's
/// `netip.Addr.String` gives, so that one address has one accepted text).
public enum HostRules {
    /// Lowercase letters, digits and hyphens in dot-separated labels of 1-63 characters that neither start nor end with a hyphen,
    /// at most 253 characters, the last label not all digits.
    public static func validDNSName(_ h: String) -> Bool {
        let u = Array(h.utf8)
        guard !u.isEmpty, u.count <= 253 else { return false }
        let labels = u.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        for l in labels {
            guard !l.isEmpty, l.count <= 63, l.first != UInt8(ascii: "-"), l.last != UInt8(ascii: "-") else { return false }
            for c in l where !((c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39) || c == UInt8(ascii: "-")) { return false }
        }
        guard let last = labels.last else { return false }
        return last.contains { $0 < 0x30 || $0 > 0x39 }
    }

    /// A dotted IPv4 address as Go writes it: four decimal parts 0-255 without leading zeros.
    public static func parseIPv4(_ s: String) -> [UInt8]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out = [UInt8]()
        for p in parts {
            let u = Array(p.utf8)
            guard !u.isEmpty, u.count <= 3, u.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
            if u.count > 1 && u[0] == 0x30 { return nil }
            guard let v = Int(p), v <= 255 else { return nil }
            out.append(UInt8(v))
        }
        return out
    }

    /// Parses an IPv6 literal without brackets and without a zone (hex groups, at most one `::`, an optional dotted IPv4 tail).
    public static func parseIPv6(_ s: String) -> [UInt8]? {
        let u = Array(s.utf8)
        guard u.count >= 2, u.count <= 45, !u.contains(UInt8(ascii: "%")) else { return nil }
        var groups: [UInt16] = []
        var gap: Int? = nil
        var i = 0
        if u.starts(with: [0x3a, 0x3a]) { gap = 0; i = 2; if i == u.count { return [UInt8](repeating: 0, count: 16) } }
        else if u.first == 0x3a { return nil }
        while i < u.count {
            // a dotted IPv4 tail takes the last 32 bits
            if let dot = u[i...].firstIndex(of: UInt8(ascii: ".")), !u[i..<dot].contains(0x3a) {
                guard let v4 = parseIPv4(String(decoding: u[i...], as: UTF8.self)) else { return nil }
                groups.append(UInt16(v4[0]) << 8 | UInt16(v4[1])); groups.append(UInt16(v4[2]) << 8 | UInt16(v4[3]))
                i = u.count
                break
            }
            var j = i, v: UInt32 = 0
            while j < u.count, j - i < 5, let d = hexVal(u[j]) { v = v << 4 | UInt32(d); j += 1 }
            guard j > i, j - i <= 4 else { return nil }
            groups.append(UInt16(v))
            i = j
            if i == u.count { break }
            guard u[i] == 0x3a else { return nil }
            i += 1
            if i < u.count && u[i] == 0x3a {
                guard gap == nil else { return nil }
                gap = groups.count; i += 1
                if i == u.count { break }
            } else if i == u.count { return nil }
        }
        if let g = gap {
            guard groups.count < 8 else { return nil }
            groups.insert(contentsOf: [UInt16](repeating: 0, count: 8 - groups.count), at: g)
        }
        guard groups.count == 8 else { return nil }
        return groups.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
    }

    private static func hexVal(_ c: UInt8) -> UInt8? {
        switch c {
        case 0x30...0x39: return c - 0x30
        case 0x61...0x66: return c - 0x61 + 10
        case 0x41...0x46: return c - 0x41 + 10
        default: return nil
        }
    }

    /// True for an IPv4-mapped IPv6 address (`::ffff:0:0/96`).
    public static func is4In6(_ b: [UInt8]) -> Bool { b.count == 16 && b[0..<10].allSatisfy { $0 == 0 } && b[10] == 0xff && b[11] == 0xff }

    /// Go `netip.Addr.String` of a 16-byte address: RFC 5952 (lowercase, no leading zeros, the first longest run of two or more
    /// zero groups as `::`), and `::ffff:a.b.c.d` for an IPv4-mapped address.
    public static func formatIPv6(_ b: [UInt8]) -> String {
        precondition(b.count == 16)
        if is4In6(b) { return "::ffff:\(b[12]).\(b[13]).\(b[14]).\(b[15])" }
        let g = (0..<8).map { UInt16(b[2 * $0]) << 8 | UInt16(b[2 * $0 + 1]) }
        var zs = -1, ze = -1
        var i = 0
        while i < 8 {
            var j = i
            while j < 8 && g[j] == 0 { j += 1 }
            if j - i >= 2 && j - i > ze - zs { zs = i; ze = j }
            i = j > i ? j : i + 1
        }
        var out = ""
        var k = 0
        while k < 8 {
            if k == zs { out += "::"; k = ze; continue }
            if !out.isEmpty && !out.hasSuffix(":") { out += ":" }
            out += String(g[k], radix: 16)
            k += 1
        }
        return out
    }

    /// The canonical IPv6 text of `s` equals `s` (and `s` is IPv6, not IPv4-mapped, without a zone).
    public static func canonicalIPv6(_ s: String) -> Bool {
        guard let b = parseIPv6(s), !is4In6(b) else { return false }
        return formatIPv6(b) == s
    }

    /// A decimal port 1-65535 without leading zeros.
    public static func validPort(_ p: String) -> Bool {
        let u = Array(p.utf8)
        guard !u.isEmpty, u.count <= 5, u[0] != 0x30, u.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let n = Int(p) else { return false }
        return n >= 1 && n <= 65535
    }
}
