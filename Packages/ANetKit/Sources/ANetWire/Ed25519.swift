import Foundation
import CryptoKit

/// Ed25519 over CryptoKit with the gates spike S1 found necessary (spec 1.7 item 3): exact lengths, S < L, canonical R,
/// no small-order public key. CryptoKit signatures are randomized (spike S1.1); never rely on "same content, same signature".
public enum Ed25519 {
    // group order L, little endian
    private static let L: [UInt8] = [0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
                                     0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10]

    public static func publicKey(seed: [UInt8]) throws -> [UInt8] {
        guard seed.count == 32 else { throw WireError.invalid("ed25519 seed must be 32 bytes") }
        do { return Array(try Curve25519.Signing.PrivateKey(rawRepresentation: seed).publicKey.rawRepresentation) }
        catch { throw WireError.invalid("ed25519 seed rejected") }
    }

    public static func sign(seed: [UInt8], message: [UInt8]) throws -> [UInt8] {
        guard seed.count == 32 else { throw WireError.invalid("ed25519 seed must be 32 bytes") }
        do { return Array(try Curve25519.Signing.PrivateKey(rawRepresentation: seed).signature(for: message)) }
        catch { throw WireError.invalid("ed25519 signing failed") }
    }

    public static func verify(pub: [UInt8], message: [UInt8], sig: [UInt8]) -> Bool {
        guard pub.count == 32, sig.count == 64 else { return false }
        if SmallOrder.isSmallOrder(pub) { return false }
        // S < L (little endian compare from the top)
        var lessThanL = false
        for i in stride(from: 31, through: 0, by: -1) {
            let s = sig[32 + i], l = L[i]
            if s != l { lessThanL = s < l; break }
        }
        guard lessThanL else { return false }
        // R must be the canonical encoding of a point: y < p = 2^255 - 19
        if (sig[31] & 0x7f) == 0x7f {
            var allFF = true
            for i in 1..<31 where sig[i] != 0xff { allFF = false; break }
            if allFF && sig[0] >= 0xed { return false }
        }
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pub) else { return false }
        return key.isValidSignature(sig, for: message)
    }
}

/// Signs on behalf of one identity at its current key state (Go identity.Signer).
public protocol Signer: Sendable {
    var aid: String { get }
    /// Returns the signature and the key_state_seq it was made under.
    func sign(_ preimage: [UInt8]) throws -> (sig: [UInt8], keyStateSeq: UInt64)
}

/// A signer over a raw Ed25519 seed (production: seeds come from the Keystore).
public struct SeedSigner: Signer {
    public let aid: String
    public let keyStateSeq: UInt64
    private let seed: [UInt8]
    public init(aid: String, keyStateSeq: UInt64, seed: [UInt8]) { self.aid = aid; self.keyStateSeq = keyStateSeq; self.seed = seed }
    public func sign(_ preimage: [UInt8]) throws -> (sig: [UInt8], keyStateSeq: UInt64) {
        (try Ed25519.sign(seed: seed, message: preimage), keyStateSeq)
    }
}
