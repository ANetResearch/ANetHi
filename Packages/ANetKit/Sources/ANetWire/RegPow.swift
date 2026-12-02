// Port of ANetCore regpow/regpow.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation
import CryptoKit

/// Registration proof of work (22 bits). Foreground only: `solve` checks `Task.isCancelled`; in a debug build it is 10-50x slower.
public enum RegPow {
    public static let bits = 22
    public static let maxNonce = 32
    public static let label = "anet-regpow/v1"

    static func prefix(hubAID: String, aid: String, seed: [UInt8]) throws -> [UInt8] {
        guard !hubAID.utf8.contains(0), !aid.utf8.contains(0) else { throw WireError("nul", "regpow: an AID holds U+0000") }
        guard seed.count == 32 else { throw WireError.invalid("regpow seed must be 32 bytes") }
        return Array(label.utf8) + [0] + Array(hubAID.utf8) + [0] + Array(aid.utf8) + [0] + seed
    }

    public static func hash(hubAID: String, aid: String, seed: [UInt8], nonce: [UInt8]) throws -> [UInt8] {
        guard nonce.count >= 1, nonce.count <= maxNonce else { throw WireError("nonce", "regpow: the nonce is not 1 to 32 bytes") }
        return sha256(try prefix(hubAID: hubAID, aid: aid, seed: seed) + nonce)
    }

    public static func zeroBits(_ h: [UInt8]) -> Int {
        var n = 0
        for b in h { if b == 0 { n += 8 } else { return n + b.leadingZeroBitCount } }
        return n
    }

    public static func check(hubAID: String, aid: String, seed: [UInt8], nonce: [UInt8], want: Int) -> Bool {
        guard want >= 1, want <= 256, let h = try? hash(hubAID: hubAID, aid: aid, seed: seed, nonce: nonce) else { return false }
        return zeroBits(h) >= want
    }

    /// Find an 8-byte big-endian counter nonce with at least `want` leading zero bits, on `workers` detached tasks.
    /// A challenge above 22 bits is refused (a hub never asks for more).
    public static func solve(hubAID: String, aid: String, seed: [UInt8], want: Int = RegPow.bits, workers: Int = 4) async throws -> [UInt8] {
        guard want >= 1, want <= bits else { throw WireError.invalid("regpow: a challenge for \(want) bits; every hub asks for \(bits)") }
        let pre = try prefix(hubAID: hubAID, aid: aid, seed: seed)
        let n = max(1, workers)
        let found: UInt64? = await withTaskGroup(of: UInt64?.self) { group in
            for w in 0..<n {
                group.addTask {
                    var base = SHA256(); base.update(data: pre)
                    var c = UInt64(w)
                    var i = 0
                    var nonce = [UInt8](repeating: 0, count: 8)
                    while true {
                        if i & 0xfff == 0 && Task.isCancelled { return nil }
                        i += 1
                        for k in 0..<8 { nonce[7 - k] = UInt8((c >> UInt64(8 * k)) & 0xff) }
                        var h = base; h.update(data: nonce)
                        let d = h.finalize()
                        if zeroBitsOf(d) >= want { return c }
                        c += UInt64(n)
                    }
                }
            }
            for await r in group { if let r { group.cancelAll(); return r } }
            return nil
        }
        guard let c = found else { throw CancellationError() }
        var nonce = [UInt8](repeating: 0, count: 8)
        for k in 0..<8 { nonce[7 - k] = UInt8((c >> UInt64(8 * k)) & 0xff) }
        guard check(hubAID: hubAID, aid: aid, seed: seed, nonce: nonce, want: want) else { throw WireError("internal", "regpow: the nonce found does not pass check") }
        return nonce
    }
}

private func zeroBitsOf(_ d: SHA256Digest) -> Int {
    var n = 0
    for b in d { if b == 0 { n += 8 } else { return n + b.leadingZeroBitCount } }
    return n
}
