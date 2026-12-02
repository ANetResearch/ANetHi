// Port of ANetCore relayauth/session.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation
import CryptoKit

/// First-contact session (kind 0): the hub seals a session key to our one-time X25519 key; we MAC each /relay/send with it.
public enum SessionKey {
    public static let idLen = 16, keyLen = 32, encLen = 32, ctLen = 48
    public static let keyLabel = "anet-sess-key/v1"

    static func info(hubAID: String, sid: [UInt8]) throws -> [UInt8] {
        guard !hubAID.isEmpty else { throw WireError("input", "relayauth: malformed session input: empty hub AID") }
        guard !hubAID.utf8.contains(0) else { throw WireError("nul", "relayauth: a field holds U+0000: hub AID") }
        guard sid.count == idLen else { throw WireError("input", "relayauth: malformed session input: session id is \(sid.count) bytes, want 16") }
        return Array(keyLabel.utf8) + [0] + Array(hubAID.utf8) + [0] + sid
    }

    /// A one-time key pair from the caller's randomness: (esk, epk).
    public static func newOneTimeKey(random: RandomSource) throws -> (esk: [UInt8], epk: [UInt8]) {
        let sk = random.bytes(32)
        return (sk, try RFC9180Suite1.publicKey(sk: sk))
    }

    /// Open the hub's answer. Reasons: `session-key` (does not open under this esk, hub AID and sid), `nul`, `input`.
    public static func open(esk: [UInt8], hubAID: String, sid: [UInt8], enc: [UInt8], ct: [UInt8], provider: HPKEProvider = RFC9180Suite1()) throws -> [UInt8] {
        let inf = try info(hubAID: hubAID, sid: sid)
        guard enc.count == encLen, ct.count == ctLen else { throw WireError("session-key", "relayauth: the session key does not open: enc is \(enc.count) bytes and ct \(ct.count)") }
        do {
            let r = try provider.newRecipient(skR: esk, enc: enc, info: inf)
            let k = try r.open(aad: [], ciphertext: ct)
            guard k.count == keyLen else { throw WireError("session-key", "the key is \(k.count) bytes") }
            return k
        } catch let w as WireError where w.reason == "session-key" { throw w }
        catch { throw WireError("session-key", "relayauth: the session key does not open") }
    }

    /// The hub side (tests and the rig only): seal `k` to `epk`.
    public static func seal(epk: [UInt8], hubAID: String, sid: [UInt8], k: [UInt8], ephemeral: [UInt8], provider: HPKEProvider = RFC9180Suite1()) throws -> (enc: [UInt8], ct: [UInt8]) {
        guard epk.count == 32 else { throw WireError("input", "epk is \(epk.count) bytes, want 32") }
        guard k.count == keyLen else { throw WireError("input", "session key is \(k.count) bytes, want 32") }
        let s = try provider.newSender(recipientPub: epk, info: try info(hubAID: hubAID, sid: sid), ephemeral: ephemeral)
        return (s.enc, try s.seal(aad: [], plaintext: k))
    }
}

public enum SessionMAC {
    public static let label = "anet-sess-mac/v1"

    static func input(sid: [UInt8], ts: UInt64, method: String, pathAndQuery: String, home: String, body: [UInt8]) throws -> [UInt8] {
        guard sid.count == SessionKey.idLen else { throw WireError("input", "relayauth: malformed session input: session id is \(sid.count) bytes, want 16") }
        for (n, v) in [("method", method), ("request target", pathAndQuery), ("X-ANet-Home", home)] where v.utf8.contains(0) {
            throw WireError("nul", "relayauth: a field holds U+0000: \(n)")
        }
        var m = Array(label.utf8); m.append(0)
        m += sid; m.append(0)
        m += Array(String(ts).utf8); m.append(0)
        m += Array(method.utf8); m.append(0)
        m += Array(pathAndQuery.utf8); m.append(0)
        m += Array(home.utf8); m.append(0)
        m += sha256(body)
        return m
    }

    /// mac = HMAC-SHA256(k_sess, label 00 sid 00 decimal(ts) 00 METHOD 00 pathAndQuery 00 home 00 SHA256(body)). `home` is "" when the header is absent.
    public static func compute(k: [UInt8], sid: [UInt8], ts: UInt64, method: String, pathAndQuery: String, home: String, body: [UInt8]) throws -> [UInt8] {
        guard k.count == SessionKey.keyLen else { throw WireError("input", "session key is \(k.count) bytes, want 32") }
        return HKDF256.hmac(key: k, try input(sid: sid, ts: ts, method: method, pathAndQuery: pathAndQuery, home: home, body: body))
    }

    public static func verify(k: [UInt8], sid: [UInt8], ts: UInt64, method: String, pathAndQuery: String, home: String, body: [UInt8], mac: [UInt8]) throws {
        let want = try compute(k: k, sid: sid, ts: ts, method: method, pathAndQuery: pathAndQuery, home: home, body: body)
        var diff: UInt8 = want.count == mac.count ? 0 : 1
        if want.count == mac.count { for i in 0..<want.count { diff |= want[i] ^ mac[i] } }
        guard diff == 0 else { throw WireError("mac", "relayauth: the session MAC does not match the request") }
    }

    public static func encodeSessionID(_ sid: [UInt8]) -> String { B64URL.encode(sid) }
    public static func decodeSessionID(_ s: String) -> [UInt8]? { s.utf8.count == 22 ? B64URL.decodeStrict(s, count: 16) : nil }
    public static func encodeMAC(_ m: [UInt8]) -> String { B64URL.encode(m) }
    public static func decodeMAC(_ s: String) -> [UInt8]? { s.utf8.count == 43 ? B64URL.decodeStrict(s, count: 32) : nil }
}
