// Port of ANetCore identity/controller.go, identity/recovery.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation
import CryptoKit

/// Builds KEL events. Signing is injected so tests can replay recorded signatures (spike S1.1: CryptoKit signatures are randomized).
public enum KELBuilder {
    public typealias SignFn = ([UInt8]) throws -> [UInt8]

    /// Toad values: a hub identity has no witness, an agent has exactly one.
    public static let toadHub: UInt64 = 0
    public static let toadAgent: UInt64 = 1

    /// The icp: key k0, committing `nextDigest` (SHA-256 of the key the first rot will reveal).
    public static func inception(k0Pub: [UInt8], nextDigest: [UInt8], ts: UInt64, toad: UInt64, sign: SignFn) throws -> SignedEvent {
        var e = KeyEvent()
        e.type = EventType.inception; e.keys = [k0Pub]; e.nextDigest = nextDigest; e.ts = ts; e.toad = toad
        let pre = try e.preimage()
        return SignedEvent(event: e, sig: try sign(pre), eventID: CID.dagCBOR(pre))
    }

    /// A rot after `tip` that reveals `revealedPub` (signed by the matching private key via `sign`) and commits `nextDigest`.
    /// An agent's first rot names the witness hub.
    public static func rotation(after tip: SignedEvent, aid: String, revealedPub: [UInt8], nextDigest: [UInt8], witness: String?, toad: UInt64,
                                emergency: Bool = false, ts: UInt64, sign: SignFn) throws -> SignedEvent {
        var e = KeyEvent()
        e.type = EventType.rotation; e.aid = aid; e.seq = tip.event.seq + 1; e.prev = tip.eventID
        e.keys = [revealedPub]; e.nextDigest = nextDigest; e.ts = ts; e.toad = toad; e.emergency = emergency
        if let w = witness, !w.isEmpty { e.witnesses = [w] }
        let pre = try e.preimage()
        return SignedEvent(event: e, sig: try sign(pre), eventID: CID.dagCBOR(pre))
    }

    public static func deactivation(after tip: SignedEvent, aid: String, revealedPub: [UInt8], ts: UInt64, sign: SignFn) throws -> SignedEvent {
        var e = KeyEvent()
        e.type = EventType.deactivation; e.aid = aid; e.seq = tip.event.seq + 1; e.prev = tip.eventID; e.keys = [revealedPub]; e.ts = ts
        let pre = try e.preimage()
        return SignedEvent(event: e, sig: try sign(pre), eventID: CID.dagCBOR(pre))
    }

    /// Doc10 4.4: the first rot of an agent. `k1Seed` reveals the hot key the icp committed; `next` = SHA-256(pub(RecoverySeed(rs, aid, 2))).
    public static func witnessDesignation(icp: SignedEvent, k1Seed: [UInt8], next: [UInt8], witness: String, ts: UInt64) throws -> SignedEvent {
        guard AID.isValid(witness) else { throw WireError.invalid("a witness designation needs the witness hub's AID") }
        return try rotation(after: icp, aid: icp.eventID, revealedPub: Ed25519.publicKey(seed: k1Seed), nextDigest: next, witness: witness,
                            toad: toadAgent, ts: ts) { try Ed25519.sign(seed: k1Seed, message: $0) }
    }
}

/// Recovery seed derivation (L19): the Ed25519 seed of the key a rot at seq n-1 commits to.
public enum RecoverySeed {
    public static let label = "anet-kel-next/v1"
    public static let errInput = "next-key-input"

    public static func derive(rs: [UInt8], aid: String, seq: UInt64) throws -> [UInt8] {
        guard !aid.isEmpty else { throw WireError(errInput, "the AID is empty") }
        guard !aid.utf8.contains(0) else { throw WireError(errInput, "the AID holds U+0000") }
        guard rs.count == 32 else { throw WireError(errInput, "the recovery seed is not 32 bytes") }
        guard rs.contains(where: { $0 != 0 }) else { throw WireError(errInput, "the recovery seed is all zero") }
        var info = Array(aid.utf8); info.append(0)
        for s in stride(from: 56, through: 0, by: -8) { info.append(UInt8((seq >> UInt64(s)) & 0xff)) }
        let k = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: rs), salt: Array(label.utf8), info: info, outputByteCount: 32)
        return k.withUnsafeBytes { Array($0) }
    }

    /// SHA-256 of the public key of derive(rs, aid, seq): what a rot at seq-1 commits to in key 6.
    public static func nextDigest(rs: [UInt8], aid: String, seq: UInt64) throws -> [UInt8] {
        sha256(try Ed25519.publicKey(seed: derive(rs: rs, aid: aid, seq: seq)))
    }
}
