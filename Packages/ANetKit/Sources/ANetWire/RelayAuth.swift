// Port of ANetCore relayauth/relayauth.go, relayauth/monoclock.go (v0.16.2) and relayauth/push.go (v0.17.1). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public enum RelayAction {
    // the actions this node signs
    public static let register = "register", keys = "keys", session = "session", poll = "poll", ack = "ack"
    /// Wire 4 (connectivity v2): the `sub` frame of the push channel, and the standby mailbox routes.
    public static let push = "push", standby = "standby", standbyLeave = "standby_leave"
    /// Every valid action of the registry 0.4.0 (the node never signs the others; the set lets tests prove retired names are refused).
    public static let all: Set<String> = [
        "poll", "ack", "register", "profile", "visibility", "deregister", "balance", "ledger", "redemptions", "keys",
        "session", "revoke", "review", "liab_proof",
        "fed_forward", "fed_bucket", "fed_status", "fed_cards", "fed_settle", "fed_reviews", "fed_clear",
        "push", "peer_token", "standby", "standby_leave",
        "fed_peer_admit", "fed_peer_ban", "fed_standby_bucket", "fed_roster", "fed_events",
    ]
    public static func isValid(_ a: String) -> Bool { all.contains(a) }
}

public enum RelayAuth {
    public static let maxSkewMillis: Int64 = 5 * 60 * 1000
    public static let floorClampMillis: Int64 = 60 * 1000
    public static let sigEncodedLen = 86

    static func escape(_ s: String) -> String { s.contains("/") || s.contains("%") ? s.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "/", with: "%2F") : s }

    /// "anet-relay/v2/" action "/" aid "/" hubAID "/" decimal(ts) "/" base64url-nopad(SHA-256(METHOD 00 pathAndQuery 00 body))
    public static func preimageV2(action: String, aid: String, hubAID: String, ts: UInt64, method: String, pathAndQuery: String, body: [UInt8]) -> [UInt8] {
        let digest = B64URL.encode(sha256(Array(method.utf8) + [0] + Array(pathAndQuery.utf8) + [0] + body))
        return Array("anet-relay/v2/\(escape(action))/\(escape(aid))/\(escape(hubAID))/\(ts)/\(digest)".utf8)
    }

    public static func encodeSig(_ sig: [UInt8]) -> String { B64URL.encode(sig) }
    public static func decodeSig(_ s: String) -> [UInt8]? { s.utf8.count == sigEncodedLen ? B64URL.decodeStrict(s, count: 64) : nil }

    /// The four headers of a signed request.
    public struct Headers: Equatable, Sendable {
        public let aid: String, ts: UInt64, seq: UInt64, sig: String
        public var fields: [(String, String)] { [("X-ANet-AID", aid), ("X-ANet-TS", String(ts)), ("X-ANet-Seq", String(seq)), ("X-ANet-Sig", sig)] }
        public static func == (a: Headers, b: Headers) -> Bool { a.aid == b.aid && a.ts == b.ts && a.seq == b.seq && a.sig == b.sig }
    }

    /// Sign one request at send time (never persist the result, spec 2.5). `ts` comes from the per-hub `MonoClock`.
    public static func sign(action: String, hubAID: String, ts: UInt64, method: String, pathAndQuery: String, body: [UInt8], signer: Signer) throws -> Headers {
        guard RelayAction.isValid(action) else { throw WireError.invalid("unknown relay action \(action)") }
        let pre = preimageV2(action: action, aid: signer.aid, hubAID: hubAID, ts: ts, method: method, pathAndQuery: pathAndQuery, body: body)
        let (sig, seq) = try signer.sign(pre)
        return Headers(aid: signer.aid, ts: ts, seq: seq, sig: encodeSig(sig))
    }
}

/// Strictly increasing request timestamps per target hub (rule RC1): ts = max(now, last + 1).
/// `last` is exposed so the node can persist the floor before a request is sent (spec 1.7 item 6).
public final class MonoClock: @unchecked Sendable {
    private var last: [String: Int64] = [:]
    private let lock = NSLock()
    public init(last: [String: Int64] = [:]) { self.last = last }

    public func next(target: String, now: Int64) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        var ts = now
        if let l = last[target], l >= ts { ts = l; if ts < Int64.max { ts += 1 } }
        last[target] = ts
        return ts
    }

    /// Raise the floor after `401 ts_stale {floor}`; refuses a floor more than 4 minutes ahead of `now`.
    @discardableResult
    public func raise(target: String, floor: Int64, now: Int64) -> Bool {
        let extra = RelayAuth.maxSkewMillis - RelayAuth.floorClampMillis
        let limit = now <= Int64.max - extra ? now + extra : Int64.max
        if floor > limit { return false }
        lock.lock(); defer { lock.unlock() }
        if let l = last[target], floor <= l { return true }
        last[target] = floor
        return true
    }

    public func snapshot() -> [String: Int64] { lock.lock(); defer { lock.unlock() }; return last }
}

/// The push channel's signature (connectivity v2 section 3.1.3, ANetCore relayauth/push.go). An identity signs one `sub` frame per
/// connection over `PreimageV2(push, aid, pinnedHubAID, ts, "GET", "/v4/push", nonce || 0x00 || authority)`. The nonce binds the
/// signature to one connection; the pinned hub AID and the dialled authority bind it to the hub the node meant to reach (SR-1).
public enum PushSub {
    public static let path = "/v4/push"
    public static let nonceLen = 32
    public static let maxAuthorityLen = 255
    public static let subprotocol = "anet.push.v4"

    /// The authority of a dialled URL as the preimage and the `sub` frame carry it: the lowercase host, then `:port` unless the port
    /// is 443. `wss`/`https` imply 443; `ws`/`http` imply 80 (a hub under test or behind a local proxy, as anet-hub's own
    /// `authorityOf` takes them). An IPv6 host keeps its brackets. No user info.
    public static func authority(of url: URL) -> String? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.user == nil, c.password == nil,
              let scheme = c.scheme?.lowercased(), var host = c.host?.lowercased(), !host.isEmpty else { return nil }
        let port: Int
        if let p = c.port { port = p }
        else {
            switch scheme { case "https", "wss": port = 443; case "http", "ws": port = 80; default: return nil }
        }
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.contains(":") { host = "[" + host + "]" }
        let a = port == 443 ? host : host + ":\(port)"
        return validAuthority(a) ? a : nil
    }

    /// Go `relayauth.ValidAuthority`: at most 255 bytes; a lowercase DNS name, a canonical IPv4 address or a bracketed canonical
    /// IPv6 address; then optionally `:` and a port 1-65535 without leading zeros, other than 443.
    public static func validAuthority(_ s: String) -> Bool {
        guard !s.isEmpty, s.utf8.count <= maxAuthorityLen else { return false }
        var host = s, port: String? = nil
        if s.hasPrefix("[") {
            guard let end = s.firstIndex(of: "]") else { return false }
            host = String(s[...end])
            let rest = String(s[s.index(after: end)...])
            if !rest.isEmpty {
                guard rest.hasPrefix(":"), rest.count > 1 else { return false }
                port = String(rest.dropFirst())
            }
            guard HostRules.canonicalIPv6(String(host.dropFirst().dropLast())) else { return false }
        } else {
            if let i = s.firstIndex(of: ":") {
                host = String(s[..<i]); port = String(s[s.index(after: i)...])
                if port?.isEmpty == true { return false }
            }
            if HostRules.parseIPv4(host) == nil && !HostRules.validDNSName(host) { return false }
        }
        guard let p = port else { return true }
        return p != "443" && HostRules.validPort(p)
    }

    /// `nonce || 0x00 || authority`; nil for a nonce that is not 32 bytes or an authority `validAuthority` refuses.
    public static func body(nonce: [UInt8], authority: String) -> [UInt8]? {
        guard nonce.count == nonceLen, validAuthority(authority) else { return nil }
        return nonce + [0] + Array(authority.utf8)
    }

    /// The bytes an identity signs in a `sub` frame.
    public static func preimage(aid: String, pinnedHubAID: String, ts: UInt64, nonce: [UInt8], authority: String) -> [UInt8]? {
        guard let b = body(nonce: nonce, authority: authority) else { return nil }
        return RelayAuth.preimageV2(action: RelayAction.push, aid: aid, hubAID: pinnedHubAID, ts: ts, method: "GET", pathAndQuery: path, body: b)
    }
}
