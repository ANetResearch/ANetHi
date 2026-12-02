// Port of ANetCore anetcid/cid.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation
import CryptoKit

public func sha256(_ b: [UInt8]) -> [UInt8] { Array(SHA256.hash(data: b)) }
public func sha256(_ d: Data) -> [UInt8] { Array(SHA256.hash(data: d)) }

public enum CID {
    /// "b" + base32lower(01 71 12 20 || SHA-256(preimage)): CIDv1, dag-cbor, sha2-256.
    public static func dagCBOR(_ preimage: [UInt8]) -> String { build(codec: 0x71, preimage) }
    /// codec 0x55 (raw), used for attachments.
    public static func raw(_ data: [UInt8]) -> String { build(codec: 0x55, data) }
    public static func dagCBOR(_ preimage: Data) -> String { dagCBOR(Array(preimage)) }
    public static func raw(_ data: Data) -> String { raw(Array(data)) }

    private static func build(codec: UInt8, _ data: [UInt8]) -> String {
        "b" + Base32Lower.encode([0x01, codec, 0x12, 0x20] + sha256(data))
    }
}
