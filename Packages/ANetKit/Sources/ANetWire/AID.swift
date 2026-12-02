// Port of ANetCore identity/aid.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// An agent identifier: 59 characters, "b" + base32lower of a CIDv1 dag-cbor sha2-256 identifier, one canonical spelling.
public struct AID: Hashable, Sendable, CustomStringConvertible, Comparable {
    public static let length = 59
    private static let prefix: [UInt8] = [0x01, 0x71, 0x12, 0x20]
    public let string: String

    public init?(_ s: String) {
        guard AID.isValid(s) else { return nil }
        string = s
    }
    public var description: String { string }
    public static func < (a: AID, b: AID) -> Bool { a.string < b.string }

    public static func isValid(_ s: String) -> Bool {
        let u = Array(s.utf8)
        guard u.count == length, u[0] == UInt8(ascii: "b") else { return false }
        guard let raw = Base32Lower.decodeStrict(String(decoding: u[1...], as: UTF8.self)),
              raw.count == 36, Array(raw[0..<4]) == prefix else { return false }
        return true
    }

    /// The 32-byte digest inside the AID.
    public var digest: [UInt8] {
        let raw = Base32Lower.decodeStrict(String(string.dropFirst())) ?? []
        return Array(raw.dropFirst(4))
    }
}
