// Port of ANetCore identity/smallorder.go (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.
import Foundation

public enum SmallOrder {
    private static func y(_ lead: [UInt8], rest: UInt8 = 0, last: UInt8 = 0) -> [UInt8] {
        var a = [UInt8](repeating: rest, count: 32)
        for (i, v) in lead.enumerated() { a[i] = v }
        a[31] = last
        return a
    }
    private static let list: [[UInt8]] = [
        y([0x01]),
        [0xec] + [UInt8](repeating: 0xff, count: 30) + [0x7f],
        y([0x00]),
        [0x26, 0xe8, 0x95, 0x8f, 0xc2, 0xb2, 0x27, 0xb0, 0x45, 0xc3, 0xf4, 0x89, 0xf2, 0xef, 0x98, 0xf0,
         0xd5, 0xdf, 0xac, 0x05, 0xd3, 0xc6, 0x33, 0x39, 0xb1, 0x38, 0x02, 0x88, 0x6d, 0x53, 0xfc, 0x05],
        [0xc7, 0x17, 0x6a, 0x70, 0x3d, 0x4d, 0xd8, 0x4f, 0xba, 0x3c, 0x0b, 0x76, 0x0d, 0x10, 0x67, 0x0f,
         0x2a, 0x20, 0x53, 0xfa, 0x2c, 0x39, 0xcc, 0xc6, 0x4e, 0xc7, 0xfd, 0x77, 0x92, 0xac, 0x03, 0x7a],
        [0xed] + [UInt8](repeating: 0xff, count: 30) + [0x7f],
        [0xee] + [UInt8](repeating: 0xff, count: 30) + [0x7f],
    ]

    /// True when `pub` encodes an Ed25519 point of small order (canonical or not, sign bit ignored). Wrong lengths return false.
    public static func isSmallOrder(_ pub: [UInt8]) -> Bool {
        guard pub.count == 32 else { return false }
        for y in list {
            var diff = (pub[31] & 0x7f) ^ y[31]
            for j in 0..<31 { diff |= pub[j] ^ y[j] }
            if diff == 0 { return true }
        }
        return false
    }
    public static func isSmallOrder(_ pub: Data) -> Bool { isSmallOrder(Array(pub)) }
}
