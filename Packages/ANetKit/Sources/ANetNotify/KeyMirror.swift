import ANetWire
import Foundation

/// Read access to the node's own secrets (the app's `KeychainKeystore` behind two closures, so this module does not import ANetNode).
public struct SecretSource: Sendable {
    public var get: @Sendable (String) throws -> Data?
    public var names: @Sendable (String) throws -> [String]
    public init(get: @escaping @Sendable (String) throws -> Data?, names: @escaping @Sendable (String) throws -> [String]) { self.get = get; self.names = names }
}

public enum KeyMirror {
    public static let signName = "sign.current"
    public static let epochPrefix = "epoch."

    public struct Result: Equatable, Sendable { public var copied = 0, removed = 0, unchanged = 0 }

    /// Makes the shared store hold exactly `sign.current` and the `epoch.*` keys of `source`. Idempotent; an unreadable source (phone locked
    /// before first unlock) throws and leaves the shared store as it was.
    @discardableResult
    public static func sync(from source: SecretSource, to target: SharedKeyStore) throws -> Result {
        var want: [String: Data] = [:]
        if let s = try source.get(signName), s.count == 32 { want[signName] = s }
        for n in try source.names(epochPrefix) { if let v = try source.get(n), v.count == 32 { want[n] = v } }
        var r = Result()
        for (n, v) in want.sorted(by: { $0.key < $1.key }) {
            if try target.get(n) == v { r.unchanged += 1 } else { try target.put(n, v); r.copied += 1 }
        }
        for n in try target.names() where want[n] == nil { try target.delete(n); r.removed += 1 }
        return r
    }

    // MARK: epoch ring for Envelope.open

    /// `epoch.<yyyymmdd>` -> days since the Unix epoch (UTC), nil for anything else.
    static func day(name: String) -> UInt64? {
        guard name.hasPrefix(epochPrefix) else { return nil }
        let s = String(name.dropFirst(epochPrefix.count))
        guard s.count == 8, let v = Int64(s) else { return nil }
        var y = v / 10_000; let m = (v / 100) % 100; let d = v % 100
        guard (1...12).contains(m), (1...31).contains(d) else { return nil }
        y -= m <= 2 ? 1 : 0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        return days >= 0 ? UInt64(days) : nil
    }

    /// Every private epoch key in `store`, by key id (what `Envelope.open` looks up).
    public static func ring(from store: SharedKeyStore) throws -> [[UInt8]: EncKeyPair] {
        var out: [[UInt8]: EncKeyPair] = [:]
        for n in try store.names(prefix: epochPrefix) {
            guard let d = day(name: n), let sk = try store.get(n), sk.count == 32 else { continue }
            let nb = d * Limits.dayMS
            guard let pub = try? RFC9180Suite1.publicKey(sk: Array(sk)) else { continue }
            let k = EncKey(suite: Suite.x25519, pub: pub, notBefore: nb, notAfter: nb + Limits.dayMS)
            out[k.kid] = EncKeyPair(pub: k, sk: Array(sk))
        }
        return out
    }
}
