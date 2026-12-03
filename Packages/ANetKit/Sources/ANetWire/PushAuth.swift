// The signature scheme of the push relay (server/push/internal/auth, docs/design/harness/18-push-and-continuation.md section 6.2).
// Same four headers as relayauth v2, a different preimage prefix and an audience that is the relay's service id, not a hub AID.
import Foundation

public enum PushAction {
    public static let register = "push-register", unregister = "push-unregister", liveActivity = "push-live-activity"
    public static let all: Set<String> = [register, unregister, liveActivity]
}

public enum PushAuth {
    public static let prefix = "anet-push/v1/"
    /// Path prefix of the relay's phone-facing API; the signed target is `apiPath + action word`, e.g. `/push/v1/register`.
    public static let apiPath = "/push/v1/"

    /// "anet-push/v1/" action "/" aid "/" service "/" decimal(ts) "/" base64url-nopad(SHA-256(METHOD 00 target 00 body)).
    /// `target` is the origin-form request target exactly as sent; `/` and `%` in the three text fields are percent-escaped.
    public static func preimage(action: String, aid: String, service: String, ts: UInt64, method: String, target: String, body: [UInt8]) -> [UInt8] {
        let digest = B64URL.encode(sha256(Array(method.utf8) + [0] + Array(target.utf8) + [0] + body))
        return Array("\(prefix)\(RelayAuth.escape(action))/\(RelayAuth.escape(aid))/\(RelayAuth.escape(service))/\(ts)/\(digest)".utf8)
    }

    /// The four headers for one request. Never persisted: sign at send time (a signed time is accepted once by the relay).
    public static func sign(action: String, service: String, ts: UInt64, method: String, target: String, body: [UInt8], signer: Signer) throws -> RelayAuth.Headers {
        guard PushAction.all.contains(action) else { throw WireError.invalid("unknown push action \(action)") }
        let pre = preimage(action: action, aid: signer.aid, service: service, ts: ts, method: method, target: target, body: body)
        let (sig, seq) = try signer.sign(pre)
        return RelayAuth.Headers(aid: signer.aid, ts: ts, seq: seq, sig: RelayAuth.encodeSig(sig))
    }

    /// The audience the relay binds into every signature: public host (and non-default port) plus `/push`.
    /// `https://hub.agentnetwork.org.cn` -> `hub.agentnetwork.org.cn/push`; `http://127.0.0.1:18288` -> `127.0.0.1:18288/push`.
    public static func defaultService(origin: URL) -> String? {
        guard let c = URLComponents(url: origin, resolvingAgainstBaseURL: false), let host = c.host?.lowercased(), !host.isEmpty else { return nil }
        let hostPart = host.contains(":") ? "[\(host)]" : host
        let defaultPort = c.scheme?.lowercased() == "https" ? 443 : 80
        let port = c.port.flatMap { $0 == defaultPort ? nil : $0 }
        return hostPart + (port.map { ":\($0)" } ?? "") + "/push"
    }
}
