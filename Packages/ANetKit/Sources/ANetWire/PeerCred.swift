// Port of ANetCore seal/peercred.go (v0.17.1): Grant key 7, connectivity v2 section 4.2.2. ANet Open Source License,
// (c) 2026 Agent Network Research.
import Foundation

/// The issuer's peer locator (Grant key 7). This node decodes, validates and keeps it (the newest per AID, section 4.2.4); it does
/// not dial it before the gomobile framework (phase K2). Closed key space 1-6; at least one of `relay` and `direct`.
public struct PeerCred: Equatable, Sendable {
    public static let profileIroh: UInt64 = 1
    public static let maxLen = 262
    public static let maxRelayLen = 96
    public static let maxDirect = 4
    public static let pinLen = 32
    public static let maxLifetimeMS: UInt64 = 14 * Limits.dayMS

    public var v: UInt64 = PeerCred.profileIroh
    public var id: [UInt8]
    public var relay: String?
    public var direct: [[UInt8]]
    public var exp: UInt64
    public var pin: [UInt8]?

    public init(id: [UInt8], relay: String? = nil, direct: [[UInt8]] = [], exp: UInt64, pin: [UInt8]? = nil) {
        self.id = id; self.relay = relay; self.direct = direct; self.exp = exp; self.pin = pin
    }

    func cborValue() -> CBOR {
        var m: [CBORKey: CBOR] = [1: .uint(v), 2: .bstr(id), 5: .uint(exp)]
        if let r = relay { m[3] = .text(r) }
        if !direct.isEmpty { m[4] = .array(direct.map { .bstr($0) }) }
        if let p = pin { m[6] = .bstr(p) }
        return .map(m)
    }

    /// The CoreDet encoding (the value of Grant key 7); refuses what a recipient's decoder refuses.
    public func marshal() throws -> [UInt8] {
        let b = try CoreDet.encodeBytes(cborValue())
        do { _ = try PeerCred.decode(b) } catch let w as WireError { throw WireError.invalid("peercred: \(w.detail)") }
        return b
    }

    /// Strict decode (Go `decodePeerCred`). Failures are `access-invalid` with the reason in the detail.
    public static func decode(_ raw: [UInt8]) throws -> PeerCred {
        func bad(_ s: String) -> WireError { WireError("access-invalid", "peercred: \(s)") }
        guard raw.count <= maxLen else { throw bad("\(raw.count) bytes, over \(maxLen)") }
        guard raw.first.map({ $0 >> 5 == 5 }) == true else { throw bad("not a CBOR map") }
        let m: Fields.Map
        do { m = try Fields.decode(raw) } catch { throw bad("\(error)") }
        if let k = m.keys.filter({ $0 < 1 || $0 > 6 }).min() { throw bad("key \(k)") }
        let v: UInt64, id: [UInt8], exp: UInt64
        do { v = try Fields.uint(m, 1) } catch { throw bad("v: \(error)") }
        guard v == profileIroh else { throw bad("v is \(v); only 1 (go-iroh) is defined") }
        do { id = try Fields.bytes(m, 2) } catch { throw bad("id: \(error)") }
        guard id.count == 32 else { throw bad("id is \(id.count) bytes, want 32") }
        guard !SmallOrder.isSmallOrder(id) else { throw bad("id is a key of small order") }
        let hasRelay = m[3] != nil, hasDirect = m[4] != nil, hasPin = m[6] != nil
        guard hasRelay || hasDirect else { throw bad("neither relay (key 3) nor direct (key 4)") }
        var p = PeerCred(id: id, exp: 0)
        if hasPin {
            guard hasRelay else { throw bad("pin (key 6) without a relay (key 3)") }
            let pin: [UInt8]
            do { pin = try Fields.bytes(m, 6) } catch { throw bad("pin: \(error)") }
            guard pin.count == pinLen else { throw bad("pin is \(pin.count) bytes, want 32") }
            p.pin = pin
        }
        if hasRelay {
            let r: String
            do { r = try Fields.text(m, 3) } catch { throw bad("relay: \(error)") }
            try validRelayURL(r, pinned: hasPin)
            p.relay = r
        }
        if let rawDirect = m[4] { p.direct = try decodeDirectList(rawDirect) }
        do { exp = try Fields.uint(m, 5) } catch { throw bad("exp: \(error)") }
        p.exp = exp
        return p
    }

    static func decodeDirectList(_ raw: [UInt8]) throws -> [[UInt8]] {
        func bad(_ s: String) -> WireError { WireError("access-invalid", "peercred: \(s)") }
        guard raw.first.map({ $0 >> 5 == 4 }) == true, let it = try? CoreDet.decodeStrict(raw), case .array = it.value else { throw bad("direct (key 4) is not an array") }
        guard !it.elements.isEmpty, it.elements.count <= maxDirect else { throw bad("direct has \(it.elements.count) entries, want 1 to 4") }
        var out: [[UInt8]] = []
        for (i, e) in it.elements.enumerated() {
            guard let b = try? e.bytes() else { throw bad("direct entry \(i) is not a byte string") }
            try checkDirect(b, index: i)
            guard !out.contains(b) else { throw bad("direct entry \(i) repeats an earlier one") }
            out.append(b)
        }
        return out
    }

    /// One key-4 entry: 6 bytes (IPv4 and port) or 18 bytes (IPv6 that is not IPv4-mapped, and port), port not 0.
    static func checkDirect(_ b: [UInt8], index i: Int) throws {
        func bad(_ s: String) -> WireError { WireError("access-invalid", "peercred: direct entry \(i): \(s)") }
        switch b.count {
        case 6: break
        case 18: if HostRules.is4In6(Array(b[0..<16])) { throw bad("an 18-byte entry holds an IPv4-mapped address") }
        default: throw bad("\(b.count) bytes, want 6 or 18")
        }
        if b[b.count - 2] == 0 && b[b.count - 1] == 0 { throw bad("port 0") }
    }

    /// Key 3: at most 96 bytes, `https://` host [`:` port] `/`; the host a lowercase DNS name, or (only when pinned) a canonical
    /// IPv4 or bracketed canonical IPv6 literal. No user info, query, fragment or upper case.
    public static func validRelayURL(_ s: String, pinned: Bool) throws {
        func bad(_ d: String) -> WireError { WireError("access-invalid", "peercred: relay URL \(d)") }
        guard s.utf8.count <= maxRelayLen else { throw bad("is \(s.utf8.count) bytes, over 96") }
        guard s.hasPrefix("https://") else { throw bad("does not start with https://") }
        let rest = String(s.dropFirst(8))
        guard rest.hasSuffix("/"), rest.count > 1 else { throw bad("must be https://host[:port]/") }
        let authority = String(rest.dropLast())
        for c in authority.utf8 {
            let ok = (c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39) || c == UInt8(ascii: "-") || c == UInt8(ascii: ".") || c == UInt8(ascii: ":")
                || c == UInt8(ascii: "[") || c == UInt8(ascii: "]")
            guard ok else { throw bad("holds a byte that is not allowed in its authority") }
        }
        var host = authority, port: String? = nil
        if authority.hasPrefix("[") {
            guard let end = authority.firstIndex(of: "]") else { throw bad("has an unterminated IPv6 literal") }
            host = String(authority[...end])
            let after = String(authority[authority.index(after: end)...])
            if !after.isEmpty {
                guard after.hasPrefix(":") else { throw bad("has bytes after its IPv6 literal") }
                port = String(after.dropFirst())
            }
        } else if let i = authority.lastIndex(of: ":") {
            host = String(authority[..<i]); port = String(authority[authority.index(after: i)...])
        }
        if let p = port, !HostRules.validPort(p) { throw bad("port \"\(p)\" is not a number from 1 to 65535 without leading zeros") }
        let isIP: Bool
        if host.hasPrefix("[") {
            guard host.hasSuffix("]"), HostRules.canonicalIPv6(String(host.dropFirst().dropLast())) else { throw bad("host is not a canonical IPv6 literal") }
            isIP = true
        } else if host.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || $0 == UInt8(ascii: ".") }) && host.contains(".") && HostRules.parseIPv4(host) != nil {
            isIP = true
        } else {
            guard HostRules.validDNSName(host) else { throw bad("host is not a lowercase DNS name") }
            isIP = false
        }
        if isIP && !pinned { throw bad("names an IP literal, which only a pinned relay (key 6) may") }
    }

    /// Key 5 against the capability and the message: at most cap_exp and at most 14 days after the message time.
    func checkTime(capExp: UInt64, msgTS: UInt64) throws {
        if exp > capExp { throw WireError("access-invalid", "peer: peercred exp \(exp) is after cap_exp \(capExp)") }
        let limit = msgTS > UInt64.max - PeerCred.maxLifetimeMS ? UInt64.max : msgTS + PeerCred.maxLifetimeMS
        if exp > limit { throw WireError("access-invalid", "peer: peercred exp \(exp) is more than 14 days after the message time \(msgTS)") }
    }
}
