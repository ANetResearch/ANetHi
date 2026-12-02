// Port of ANetCore relayauth/relayauth.go, relayauth/monoclock.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public enum RelayAction {
    // the five actions this node signs
    public static let register = "register", keys = "keys", session = "session", poll = "poll", ack = "ack"
    /// Every valid action of the registry (the node never signs the others; the set lets tests prove retired names are refused).
    public static let all: Set<String> = [
        "poll", "ack", "register", "profile", "visibility", "deregister", "balance", "ledger", "redemptions", "keys",
        "session", "revoke", "review", "liab_proof",
        "fed_forward", "fed_bucket", "fed_status", "fed_cards", "fed_settle", "fed_reviews", "fed_clear",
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
