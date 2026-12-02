import Foundation

/// A wire-level refusal. `reason` is a stable code (the `seal` and `identity` reason strings of ANetCore, or the
/// registered hub reason codes of Doc11 s3.4); `detail` is free text for logs and tests, never for branching.
public struct WireError: Error, Equatable, CustomStringConvertible, Sendable {
    public let reason: String
    public let detail: String
    public init(_ reason: String, _ detail: String = "") { self.reason = reason; self.detail = detail }
    public var description: String { detail.isEmpty ? reason : "\(reason): \(detail)" }

    // CBOR / codec
    public static func cbor(_ d: String) -> WireError { WireError("bad-cbor", d) }
    public static func encoding(_ d: String) -> WireError { WireError("bad-encoding", d) }
    public static func invalid(_ d: String) -> WireError { WireError("invalid-input", d) }
    // seal reasons (ANetCore seal/errors.go)
    public static func badOuter(_ d: String = "") -> WireError { WireError("bad-outer", d) }
    public static func badInner(_ d: String = "") -> WireError { WireError("bad-inner", d) }
    public static func badWrap(_ d: String = "") -> WireError { WireError("bad-wrap", d) }
    public static func badKeySet(_ d: String = "") -> WireError { WireError("bad-keyset", d) }
    public static func badKEL(_ d: String = "") -> WireError { WireError("bad-kel", d) }
    public static func badSig(_ d: String = "") -> WireError { WireError("bad-sig", d) }
    public static func decrypt(_ d: String = "") -> WireError { WireError("decrypt-failed", d) }
}
