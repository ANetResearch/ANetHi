// Port of ANetCore seal/limits.go, identity/identity.go and Doc10 Appendix A (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

/// Frozen constants (Doc10 Appendix A). Time values are unix milliseconds.
public enum Limits {
    public static let minuteMS: UInt64 = 60_000
    public static let hourMS: UInt64 = 60 * minuteMS
    public static let dayMS: UInt64 = 24 * hourMS
    public static let clockSkewMS: UInt64 = 5 * minuteMS
    public static let epochMS: UInt64 = dayMS
    public static let publishAheadMS: UInt64 = 14 * dayMS
    public static let deliveryDeadlineMS: UInt64 = hourMS
    public static let maxKeyValidityMS: UInt64 = 2 * dayMS
    public static let maxMessageLifetimeMS: UInt64 = 15 * dayMS
    public static let nodeMessageLifetimeMS: UInt64 = 14 * dayMS
    public static let maxKeysPerSet = 32
    public static let maxKELEvents = 256
    public static let maxKELBytes = 64 << 10
    public static let midLen = 16
    public static let sigLen = 64
    public static let firstIgnorableKey: UInt64 = 64
    public static let maxNoticeBytes = 1024
    public static let noticeMaxAgeMS: UInt64 = 6 * hourMS
    public static let rotationGraceMS: UInt64 = hourMS
    public static let kelEventWindowMS: UInt64 = 5 * minuteMS
    public static let regPowBits = 22
    public static let dackLength = 80
    public static let ackBatch = 1000
    public static let pollLimit = 100
    /// Hub wire of this node (`X-ANet-Wire`): 4 since connectivity v2 (hub 0.4.0); the hub still answers wire 3 to light nodes.
    public static let wireVersion = 4
}
